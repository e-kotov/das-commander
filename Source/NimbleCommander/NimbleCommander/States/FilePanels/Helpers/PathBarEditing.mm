// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
// Inspired by dajkim76/nimble-commander-ex commit 79c824f93f63d39cd081a5a8f07b7bafbf29d5f0.
#include "PathBarEditing.h"
#include <Utility/PathManip.h>
#include <Utility/StringExtras.h>
#include <cerrno>
#include <sys/stat.h>

namespace nc::panel {

static bool HasInvalidControlCharacters(std::string_view _s) noexcept
{
    for( const char ch : _s ) {
        if( ch == '\0' || ch == '\r' || ch == '\n' )
            return true;
    }
    return false;
}

static std::string_view StripMatchingQuotes(std::string_view _s) noexcept
{
    if( _s.size() >= 2 ) {
        const char first = _s.front();
        const char second = _s[1];
        if( (first == '\'' || first == '"') && (second == '/' || second == '~') && _s.back() == first )
            return _s.substr(1, _s.size() - 2);
    }
    return _s;
}

PathBarEditResult
ResolvePathBarEditInput(std::string_view _raw_input, std::string_view _home, std::string_view _cwd, bool _is_native_fs)
{
    if( _raw_input.find('\0') != std::string_view::npos )
        return {.valid = false, .resolved_path = {}, .error_message = "Path contains invalid control characters."};

    // Trim leading/trailing ASCII whitespace and newlines (e.g. from pasted paths),
    // while still rejecting embedded control characters below.
    while( !_raw_input.empty() && (_raw_input.front() == ' ' || _raw_input.front() == '\t' ||
                                   _raw_input.front() == '\r' || _raw_input.front() == '\n') ) {
        _raw_input.remove_prefix(1);
    }
    while( !_raw_input.empty() && (_raw_input.back() == ' ' || _raw_input.back() == '\t' || _raw_input.back() == '\r' ||
                                   _raw_input.back() == '\n') ) {
        _raw_input.remove_suffix(1);
    }

    const std::string_view trimmed = _raw_input;
    if( trimmed.empty() )
        return {.valid = false, .resolved_path = {}, .error_message = {}};

    if( HasInvalidControlCharacters(trimmed) )
        return {.valid = false, .resolved_path = {}, .error_message = "Path contains invalid control characters."};

    std::string input_storage{StripMatchingQuotes(trimmed)};
    if( input_storage.empty() )
        return {.valid = false, .resolved_path = {}, .error_message = {}};

    if( _is_native_fs && input_storage.size() >= 2 && input_storage[0] == '~' && input_storage[1] != '/' ) {
        NSString *const ns_input = [NSString stringWithUTF8StdString:input_storage];
        NSString *const expanded = ns_input.stringByExpandingTildeInPath;
        if( !expanded || [expanded hasPrefix:@"~"] )
            return {.valid = false, .resolved_path = {}, .error_message = "Unknown user home directory."};
        input_storage = expanded.UTF8String;
    }

    const std::string_view effective_home = _is_native_fs ? _home : "/";
    const auto expanded_path = utility::PathManip::Expand(input_storage, effective_home, _cwd);
    if( expanded_path.empty() )
        return {.valid = false, .resolved_path = {}, .error_message = "Path could not be resolved."};

    const std::string normalized_str = expanded_path.native();
    const std::string_view without_trailing = utility::PathManip::WithoutTrailingSlashes(normalized_str);
    return {.valid = true, .resolved_path = std::string{without_trailing}, .error_message = {}};
}

bool ShouldNavigateToPathBarTarget(std::string_view _resolved_path, bool _is_native_fs) noexcept
{
    if( !_is_native_fs )
        return !_resolved_path.empty();
    if( _resolved_path.empty() )
        return false;

    const std::string path_str{_resolved_path};
    struct stat st = {};
    if( ::stat(path_str.c_str(), &st) == 0 )
        return S_ISDIR(st.st_mode);

    return errno == EACCES || errno == EPERM;
}

} // namespace nc::panel

@implementation NCPanelPathBarEditView {
    NSTextField *m_TextField;
    NSButton *m_CancelButton;
    bool m_Editing;
}

@synthesize textField = m_TextField;
@synthesize cancelButton = m_CancelButton;
@synthesize editing = m_Editing;
@synthesize onCommit;
@synthesize onCancel;

- (instancetype)initWithFrame:(NSRect)frameRect
{
    self = [super initWithFrame:frameRect];
    if( self ) {
        m_Editing = false;

        m_TextField = [[NSTextField alloc] initWithFrame:NSZeroRect];
        m_TextField.translatesAutoresizingMaskIntoConstraints = NO;
        m_TextField.stringValue = @"";
        m_TextField.bordered = YES;
        m_TextField.bezeled = YES;
        m_TextField.bezelStyle = NSTextFieldSquareBezel;
        m_TextField.editable = YES;
        m_TextField.selectable = YES;
        m_TextField.drawsBackground = YES;
        m_TextField.backgroundColor = NSColor.textBackgroundColor;
        m_TextField.maximumNumberOfLines = 1;
        m_TextField.lineBreakMode = NSLineBreakByClipping;
        m_TextField.alignment = NSTextAlignmentLeft;
        m_TextField.focusRingType = NSFocusRingTypeDefault;
        m_TextField.delegate = self;
        m_TextField.placeholderString = NSLocalizedString(@"Enter path…", @"Inline path bar placeholder");
        [self addSubview:m_TextField];

        m_CancelButton = [NSButton buttonWithTitle:NSLocalizedString(@"Cancel", @"Cancel button title")
                                            target:self
                                            action:@selector(onCancelAction:)];
        m_CancelButton.translatesAutoresizingMaskIntoConstraints = NO;
        m_CancelButton.bordered = NO;
        m_CancelButton.bezelStyle = NSBezelStyleInline;
        m_CancelButton.refusesFirstResponder = YES;
        m_CancelButton.toolTip = NSLocalizedString(@"Cancel path editing (Esc)", @"Inline path bar cancel tooltip");
        [m_CancelButton setContentHuggingPriority:NSLayoutPriorityRequired
                                   forOrientation:NSLayoutConstraintOrientationHorizontal];
        [m_CancelButton setContentCompressionResistancePriority:NSLayoutPriorityRequired
                                                 forOrientation:NSLayoutConstraintOrientationHorizontal];
        [self addSubview:m_CancelButton];

        [NSLayoutConstraint activateConstraints:@[
            [m_TextField.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:2.0],
            [m_TextField.trailingAnchor constraintEqualToAnchor:m_CancelButton.leadingAnchor constant:-6.0],
            [m_TextField.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [m_CancelButton.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-4.0],
            [m_CancelButton.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        ]];

        self.hidden = YES;
    }
    return self;
}

- (void)applyFont:(NSFont *)font
{
    NSFont *const effective_font = font ?: [NSFont systemFontOfSize:13.0];
    m_TextField.font = effective_font;
    m_CancelButton.attributedTitle =
        [[NSAttributedString alloc] initWithString:NSLocalizedString(@"Cancel", @"Cancel button title")
                                        attributes:@{
                                            NSFontAttributeName: effective_font,
                                            NSForegroundColorAttributeName: NSColor.controlAccentColor,
                                        }];
}

- (void)beginEditingWithString:(NSString *)initialPath font:(NSFont *)font
{
    [self applyFont:font];
    m_Editing = true;
    m_TextField.stringValue = initialPath ?: @"";
    self.hidden = NO;
    if( NSWindow *const window = self.window ) {
        [window makeFirstResponder:m_TextField];
        if( NSText *const editor = [window fieldEditor:NO forObject:m_TextField] )
            [editor selectAll:nil];
    }
}

- (void)endEditingAndNotifyCancel:(bool)notify restoreFocus:(bool)restoreFocus
{
    if( !m_Editing )
        return;
    m_Editing = false;
    self.hidden = YES;
    if( notify && self.onCancel )
        self.onCancel(restoreFocus);
}

- (void)onCancelAction:(id) [[maybe_unused]] sender
{
    [self endEditingAndNotifyCancel:true restoreFocus:true];
}

- (BOOL)control:(NSControl *)control
               textView:(NSTextView *) [[maybe_unused]] textView
    doCommandBySelector:(SEL)commandSelector
{
    if( control == m_TextField ) {
        if( commandSelector == @selector(insertNewline:) ) {
            if( self.onCommit )
                self.onCommit([m_TextField.stringValue copy] ?: @"");
            return YES;
        }
        if( commandSelector == @selector(cancelOperation:) ) {
            [self endEditingAndNotifyCancel:true restoreFocus:true];
            return YES;
        }
    }
    return NO;
}

- (void)controlTextDidEndEditing:(NSNotification *)obj
{
    if( obj.object == m_TextField && m_Editing )
        [self endEditingAndNotifyCancel:true restoreFocus:false];
}

@end
