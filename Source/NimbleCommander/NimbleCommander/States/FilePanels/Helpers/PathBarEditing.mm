// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
// Inspired by dajkim76/nimble-commander-ex commit 79c824f93f63d39cd081a5a8f07b7bafbf29d5f0.
#include "PathBarEditing.h"
#include "../MainWindowFilePanelState+TabsSupport.h"
#include "../MainWindowFilePanelState.h"
#include "../PanelController.h"
#include <Utility/StringExtras.h>
#include <VFS/ArcLA.h>
#include <VFS/ArcLARaw.h>
#include <VFS/NetFTP.h>
#include <VFS/NetSFTP.h>
#include <VFS/NetWebDAV.h>
#include <VFS/PS.h>
#include <VFS/RarHelper.h>
#include <VFS/XAttr.h>
#include <algorithm>
#include <cerrno>
#include <cstdlib>
#include <memory>
#include <sys/stat.h>
#include <vector>

namespace nc::panel {

static bool IsASCIIWhitespace(char _ch) noexcept
{
    return _ch == ' ' || _ch == '\t' || _ch == '\r' || _ch == '\n';
}

static bool HasInvalidControlCharacters(std::string_view _s) noexcept
{
    for( const char ch : _s ) {
        if( ch == '\0' || ch == '\r' || ch == '\n' )
            return true;
    }
    return false;
}

static bool IsMatchingQuotedPath(std::string_view _s) noexcept
{
    if( _s.size() < 2 )
        return false;
    const char first = _s.front();
    const char second = _s[1];
    return (first == '\'' || first == '"') && (second == '/' || second == '~') && _s.back() == first;
}

// Collapses duplicate '/' separators and strips trailing '/' except for root "/".
// Deliberately leaves `.` and `..` components untouched so the kernel/VFS resolves them.
static std::string CollapseDuplicateSlashesAndStripTrailing(std::string_view _path)
{
    std::string result;
    result.reserve(_path.size());
    bool prev_slash = false;
    for( const char ch : _path ) {
        if( ch == '/' ) {
            if( !prev_slash )
                result.push_back('/');
            prev_slash = true;
        }
        else {
            result.push_back(ch);
            prev_slash = false;
        }
    }
    while( result.size() > 1 && result.back() == '/' )
        result.pop_back();
    return result;
}

// Lexically resolves POSIX `.` and `..` components for non-native VFS paths without trimming
// whitespace from component names. Always returns an absolute path starting with '/'.
static std::string NormalizeLexicalPOSIXPath(std::string_view _path)
{
    std::vector<std::string_view> components;
    size_t start = 0;
    while( start < _path.size() ) {
        const size_t slash = _path.find('/', start);
        const std::string_view part =
            (slash == std::string_view::npos) ? _path.substr(start) : _path.substr(start, slash - start);
        if( part == ".." ) {
            if( !components.empty() )
                components.pop_back();
        }
        else if( !part.empty() && part != "." ) {
            components.push_back(part);
        }
        if( slash == std::string_view::npos )
            break;
        start = slash + 1;
    }

    if( components.empty() )
        return "/";

    std::string result;
    result.reserve(_path.size());
    for( const auto component : components ) {
        result.push_back('/');
        result.append(component);
    }
    return result;
}

static std::string FinalizePath(std::string_view _path, bool _lexically_normalize)
{
    return _lexically_normalize ? NormalizeLexicalPOSIXPath(_path) : CollapseDuplicateSlashesAndStripTrailing(_path);
}

PathBarDotSegmentPolicy PathBarDotSegmentPolicyForHost(const VFSHost *_Nullable _host) noexcept
{
    if( !_host || _host->IsNativeFS() )
        return PathBarDotSegmentPolicy::PreserveForHost;
    const char *const raw_tag = _host->Tag();
    const std::string_view tag = raw_tag ? raw_tag : "";
    if( tag == vfs::SFTPHost::UniqueTag )
        return PathBarDotSegmentPolicy::PreserveForHost;
    if( _host->IsImmutableFS() || tag == vfs::ArchiveHost::UniqueTag || tag == vfs::ArchiveRawHost::UniqueTag ||
        tag == vfs::rar::RarHelperHostTag() || tag == vfs::FTPHost::UniqueTag || tag == vfs::WebDAVHost::UniqueTag ||
        tag == vfs::PSHost::UniqueTag || tag == vfs::XAttrHost::UniqueTag )
        return PathBarDotSegmentPolicy::NormalizeLexically;
    return PathBarDotSegmentPolicy::PreserveForHost;
}

static bool HasDotOrDotDotComponent(std::string_view _path) noexcept
{
    size_t start = 0;
    while( start < _path.size() ) {
        const size_t slash = _path.find('/', start);
        const std::string_view part =
            (slash == std::string_view::npos) ? _path.substr(start) : _path.substr(start, slash - start);
        if( part == "." || part == ".." )
            return true;
        if( slash == std::string_view::npos )
            break;
        start = slash + 1;
    }
    return false;
}

static PathBarEditResult ExpandUncollapsedPath(std::string_view _input,
                                               std::string_view _home,
                                               std::string_view _cwd,
                                               bool _is_native_fs,
                                               PathBarDotSegmentPolicy _dot_segment_policy)
{
    if( _input.empty() )
        return {.valid = false, .resolved_path = {}, .error_message = "Path could not be resolved."};

    const bool lexically_normalize =
        !_is_native_fs && _dot_segment_policy == PathBarDotSegmentPolicy::NormalizeLexically;

    if( _input.front() == '/' ) {
        return {
            .valid = true,
            .resolved_path = FinalizePath(_input, lexically_normalize),
            .error_message = {},
        };
    }

    if( _input == "~" || _input.starts_with("~/") ) {
        const std::string_view effective_home = (_is_native_fs && !_home.empty()) ? _home : "/";
        if( _input.size() == 1 ) {
            return {
                .valid = true,
                .resolved_path = FinalizePath(effective_home, lexically_normalize),
                .error_message = {},
            };
        }
        std::string combined{effective_home};
        combined.push_back('/');
        combined.append(_input.substr(2));
        return {
            .valid = true,
            .resolved_path = FinalizePath(combined, lexically_normalize),
            .error_message = {},
        };
    }

    if( _is_native_fs && _input.size() >= 2 && _input[0] == '~' && _input[1] != '/' ) {
        // Split at the first '/' before calling stringByExpandingTildeInPath so the trailing
        // path suffix is not standardized or collapsed by Foundation.
        const size_t slash = _input.find('/');
        const std::string_view user_part = (slash == std::string_view::npos) ? _input : _input.substr(0, slash);
        const std::string_view rest_part =
            (slash == std::string_view::npos) ? std::string_view{} : _input.substr(slash);

        NSString *const ns_user = [NSString stringWithUTF8StdStringView:user_part];
        if( !ns_user )
            return {.valid = false, .resolved_path = {}, .error_message = "Unknown user home directory."};
        NSString *const expanded_user = ns_user.stringByExpandingTildeInPath;
        if( !expanded_user || [expanded_user hasPrefix:@"~"] )
            return {.valid = false, .resolved_path = {}, .error_message = "Unknown user home directory."};
        const char *const user_utf8 = expanded_user.UTF8String;
        if( !user_utf8 )
            return {.valid = false, .resolved_path = {}, .error_message = "Unknown user home directory."};

        std::string combined{user_utf8};
        if( !rest_part.empty() )
            combined.append(rest_part);
        return {
            .valid = true,
            .resolved_path = CollapseDuplicateSlashesAndStripTrailing(combined),
            .error_message = {},
        };
    }

    if( _cwd.empty() )
        return {.valid = false, .resolved_path = {}, .error_message = "Path could not be resolved."};

    std::string combined{_cwd};
    combined.push_back('/');
    combined.append(_input);
    return {
        .valid = true,
        .resolved_path = FinalizePath(combined, lexically_normalize),
        .error_message = {},
    };
}

static bool IsExistingNativeDirectory(const std::string &_path) noexcept
{
    struct stat st = {};
    return ::stat(_path.c_str(), &st) == 0 && S_ISDIR(st.st_mode);
}

PathBarEditResult ResolvePathBarEditInput(std::string_view _raw_input,
                                          std::string_view _home,
                                          std::string_view _cwd,
                                          bool _is_native_fs,
                                          PathBarDotSegmentPolicy _dot_segment_policy)
{
    if( _raw_input.contains('\0') )
        return {.valid = false, .resolved_path = {}, .error_message = "Path contains invalid control characters."};

    // Strip only leading/trailing CR/LF; preserve spaces/tabs until we know whether they are
    // part of a real directory name or surrounding paste padding.
    std::string_view stripped = _raw_input;
    while( !stripped.empty() && (stripped.front() == '\r' || stripped.front() == '\n') )
        stripped.remove_prefix(1);
    while( !stripped.empty() && (stripped.back() == '\r' || stripped.back() == '\n') )
        stripped.remove_suffix(1);

    if( std::ranges::all_of(stripped, IsASCIIWhitespace) )
        return {.valid = false, .resolved_path = {}, .error_message = {}};

    if( HasInvalidControlCharacters(stripped) )
        return {.valid = false, .resolved_path = {}, .error_message = "Path contains invalid control characters."};

    std::string_view trimmed_ws = stripped;
    while( !trimmed_ws.empty() && (trimmed_ws.front() == ' ' || trimmed_ws.front() == '\t') )
        trimmed_ws.remove_prefix(1);
    while( !trimmed_ws.empty() && (trimmed_ws.back() == ' ' || trimmed_ws.back() == '\t') )
        trimmed_ws.remove_suffix(1);

    if( IsMatchingQuotedPath(trimmed_ws) ) {
        const std::string_view unquoted = trimmed_ws.substr(1, trimmed_ws.size() - 2);
        return ExpandUncollapsedPath(unquoted, _home, _cwd, _is_native_fs, _dot_segment_policy);
    }

    auto trimmed_result = ExpandUncollapsedPath(trimmed_ws, _home, _cwd, _is_native_fs, _dot_segment_policy);
    if( stripped.size() != trimmed_ws.size() ) {
        auto raw_result = ExpandUncollapsedPath(stripped, _home, _cwd, _is_native_fs, _dot_segment_policy);
        if( raw_result.valid ) {
            const bool lexically_normalize =
                !_is_native_fs && _dot_segment_policy == PathBarDotSegmentPolicy::NormalizeLexically;
            const std::string normalized_cwd = FinalizePath(_cwd, lexically_normalize);
            if( raw_result.resolved_path == normalized_cwd ||
                (_is_native_fs && IsExistingNativeDirectory(raw_result.resolved_path)) ) {
                return raw_result;
            }
        }
    }

    return trimmed_result;
}

std::optional<std::string> ResolveNavigablePathBarTarget(std::string_view _resolved_path, bool _is_native_fs) noexcept
{
    if( _resolved_path.empty() )
        return std::nullopt;
    if( !_is_native_fs )
        return std::string{_resolved_path};

    std::string path_str{_resolved_path};
    struct stat st = {};
    if( ::stat(path_str.c_str(), &st) == 0 ) {
        if( !S_ISDIR(st.st_mode) )
            return std::nullopt;
        if( HasDotOrDotDotComponent(_resolved_path) ) {
            char *const real = ::realpath(path_str.c_str(), nullptr);
            if( real ) {
                std::string resolved{real};
                std::free(real);
                return resolved;
            }
        }
        return path_str;
    }

    if( errno == EACCES || errno == EPERM )
        return path_str;
    return std::nullopt;
}

bool ShouldNavigateToPathBarTarget(std::string_view _resolved_path, bool _is_native_fs) noexcept
{
    return ResolveNavigablePathBarTarget(_resolved_path, _is_native_fs).has_value();
}

static void FinishPathEditorTab(PanelController *_original, PanelController *_tab, bool _activate)
{
    MainWindowFilePanelState *const state = _original.state;
    if( !state || _tab.state != state || (![state isLeftController:_tab] && ![state isRightController:_tab]) )
        return;
    if( _activate ) {
        if( state.activePanelController == _original )
            [state ActivatePanelByController:_tab];
    }
    else if( state.leftPanelController != _tab && state.rightPanelController != _tab ) {
        [state closeTabForController:_tab];
    }
}

PathBarNavigationCancel StartPathBarDirectoryChange(PanelController *_Nullable _panel,
                                                    const std::string &_path,
                                                    PathBarNavigationCompletion _completion)
{
    if( !_panel ) {
        if( _completion )
            _completion(std::unexpected(nc::Error{nc::Error::POSIX, ECANCELED}));
        return {};
    }

    auto req = std::make_shared<DirectoryChangeRequest>();
    auto req_epoch = std::make_shared<uint64_t>(0);
    req->RequestedDirectory = _path;
    req->VFS = _panel.vfs;
    req->PerformAsynchronous = true;
    req->InitiatedByUser = true;
    req->LoadingResultEpoch = req_epoch;

    PanelController *const target = [_panel panelForEditedPath:*req];
    if( target == nil ) {
        if( _completion )
            _completion(std::unexpected(nc::Error{nc::Error::POSIX, ENOTSUP}));
        return {};
    }

    __weak PanelController *const original = _panel;
    __weak PanelController *const weak_target = target;
    const bool routed = target != _panel;
    const auto handle_result = [original, weak_target, routed, req_epoch, completion = std::move(_completion)](
                                   const std::expected<void, Error> &_result) {
        if( completion )
            completion(_result);
        if( PanelController *const tab = weak_target; routed && tab && tab.navigationEpoch == *req_epoch )
            FinishPathEditorTab(original, tab, _result.has_value());
    };
    req->LoadingResultCallback = handle_result;
    const auto rc = [target GoToDirWithContext:req];
    if( !rc ) {
        handle_result(rc);
        return {};
    }

    return [original, weak_target, routed, req_epoch] {
        if( PanelController *const tab = weak_target )
            if( [tab cancelDirectoryChangeWithEpoch:*req_epoch] && routed )
                FinishPathEditorTab(original, tab, false);
    };
}

} // namespace nc::panel

@implementation NCPanelPathBarEditView {
    NSTextField *m_TextField;
    NSButton *m_CancelButton;
    NSString *m_LastErrorMessage;
    NSPopover *m_ErrorPopover;
    NSTextField *m_ErrorLabel;
    bool m_Editing;
    bool m_SuppressFocusLossCancel;
}

@synthesize textField = m_TextField;
@synthesize cancelButton = m_CancelButton;
@synthesize editing = m_Editing;
@synthesize lastErrorMessage = m_LastErrorMessage;
@synthesize onCommit;
@synthesize onCancel;

- (instancetype)initWithFrame:(NSRect)frameRect
{
    self = [super initWithFrame:frameRect];
    if( self ) {
        m_Editing = false;
        m_SuppressFocusLossCancel = false;

        m_TextField = [[NSTextField alloc] initWithFrame:NSZeroRect];
        m_TextField.translatesAutoresizingMaskIntoConstraints = NO;
        m_TextField.wantsLayer = YES;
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

- (void)dealloc
{
    if( m_ErrorPopover.shown )
        [m_ErrorPopover close];
    m_ErrorPopover = nil;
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
    [self clearErrorMessage];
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
    [self clearErrorMessage];
    if( !m_Editing )
        return;
    m_Editing = false;
    self.hidden = YES;
    if( notify && self.onCancel )
        self.onCancel(restoreFocus);
}

- (void)showErrorMessage:(NSString *)message
{
    if( message.length == 0 ) {
        [self clearErrorMessage];
        return;
    }

    m_LastErrorMessage = [message copy];
    m_TextField.toolTip = m_LastErrorMessage;
    m_TextField.wantsLayer = YES;
    m_TextField.layer.borderWidth = 1.0;
    m_TextField.layer.borderColor = [NSColor.systemRedColor colorWithAlphaComponent:0.85].CGColor;
    m_TextField.layer.cornerRadius = 2.0;

    if( !m_Editing || self.window == nil )
        return;

    if( !m_ErrorPopover ) {
        m_ErrorLabel = [NSTextField labelWithString:@""];
        m_ErrorLabel.translatesAutoresizingMaskIntoConstraints = NO;
        m_ErrorLabel.editable = NO;
        m_ErrorLabel.selectable = NO;
        m_ErrorLabel.refusesFirstResponder = YES;
        m_ErrorLabel.font = [NSFont systemFontOfSize:12.0];
        m_ErrorLabel.textColor = NSColor.labelColor;
        m_ErrorLabel.lineBreakMode = NSLineBreakByWordWrapping;
        m_ErrorLabel.maximumNumberOfLines = 4;
        m_ErrorLabel.preferredMaxLayoutWidth = 320.0;

        NSView *const content_view = [[NSView alloc] initWithFrame:NSZeroRect];
        content_view.translatesAutoresizingMaskIntoConstraints = YES;
        [content_view addSubview:m_ErrorLabel];
        [NSLayoutConstraint activateConstraints:@[
            [m_ErrorLabel.leadingAnchor constraintEqualToAnchor:content_view.leadingAnchor constant:10.0],
            [m_ErrorLabel.trailingAnchor constraintEqualToAnchor:content_view.trailingAnchor constant:-10.0],
            [m_ErrorLabel.topAnchor constraintEqualToAnchor:content_view.topAnchor constant:8.0],
            [m_ErrorLabel.bottomAnchor constraintEqualToAnchor:content_view.bottomAnchor constant:-8.0],
        ]];

        NSViewController *const vc = [[NSViewController alloc] init];
        vc.view = content_view;

        m_ErrorPopover = [[NSPopover alloc] init];
        m_ErrorPopover.behavior = NSPopoverBehaviorApplicationDefined;
        m_ErrorPopover.animates = NO;
        m_ErrorPopover.contentViewController = vc;
    }

    m_ErrorLabel.stringValue = m_LastErrorMessage;
    [m_ErrorPopover.contentViewController.view layoutSubtreeIfNeeded];
    m_ErrorPopover.contentSize = m_ErrorPopover.contentViewController.view.fittingSize;

    const bool was_suppressed = m_SuppressFocusLossCancel;
    m_SuppressFocusLossCancel = true;
    if( !m_ErrorPopover.shown )
        [m_ErrorPopover showRelativeToRect:m_TextField.bounds ofView:m_TextField preferredEdge:NSRectEdgeMaxY];
    m_SuppressFocusLossCancel = was_suppressed;
}

- (void)clearErrorMessage
{
    m_LastErrorMessage = nil;
    m_TextField.toolTip = nil;
    if( m_TextField.layer ) {
        m_TextField.layer.borderWidth = 0.0;
        m_TextField.layer.borderColor = nil;
    }
    if( m_ErrorPopover.shown )
        [m_ErrorPopover close];
}

- (void)onCancelAction:(id) [[maybe_unused]] sender
{
    [self endEditingAndNotifyCancel:true restoreFocus:true];
}

- (void)controlTextDidChange:(NSNotification *)obj
{
    if( obj.object == m_TextField )
        [self clearErrorMessage];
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
    if( obj.object == m_TextField && m_Editing && !m_SuppressFocusLossCancel )
        [self endEditingAndNotifyCancel:true restoreFocus:false];
}

@end
