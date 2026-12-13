// Copyright (C) 2019-2024 Michael Kazakov. Subject to GNU General Public License version 3.
#include "PreviewModeView.h"
#include "QuickLookHost.h"
#include <Utility/StringExtras.h>

@implementation NCViewerPreviewModeView {
    std::filesystem::path m_Path;
    const nc::viewer::Theme *m_Theme;
    NCViewerQuickLookHost *m_Preview;
    NSTextField *m_StatusLabel;
}

- (instancetype)initWithFrame:(NSRect)_frame
                         path:(const std::filesystem::path &)_path
                        theme:(const nc::viewer::Theme &)_theme
{
    self = [super initWithFrame:_frame];
    if( self ) {
        self.translatesAutoresizingMaskIntoConstraints = false;
        m_Path = _path;
        m_Theme = &_theme;

        m_Preview =
            [[NCViewerQuickLookHost alloc] initWithFrame:NSMakeRect(0, 0, _frame.size.width, _frame.size.height)];
        [self addFillingSubview:m_Preview];

        m_StatusLabel = [NSTextField labelWithString:@""];
        m_StatusLabel.translatesAutoresizingMaskIntoConstraints = false;
        m_StatusLabel.alignment = NSTextAlignmentCenter;
        m_StatusLabel.textColor = NSColor.secondaryLabelColor;
        m_StatusLabel.lineBreakMode = NSLineBreakByWordWrapping;
        m_StatusLabel.maximumNumberOfLines = 0;
        m_StatusLabel.hidden = true;
        [self addSubview:m_StatusLabel];
        [NSLayoutConstraint activateConstraints:@[
            [m_StatusLabel.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
            [m_StatusLabel.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [m_StatusLabel.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.leadingAnchor constant:24.],
            [m_StatusLabel.trailingAnchor constraintLessThanOrEqualToAnchor:self.trailingAnchor constant:-24.],
        ]];

        [self attachToNewFilepath:m_Path];
    }
    return self;
}

- (void)releasePreviewForUnmount
{
    m_Path.clear();
    m_Preview.item = nil;
    m_StatusLabel.hidden = true;
    m_StatusLabel.stringValue = @"";
}

- (void)showStatusMessage:(NSString *)_message
{
    m_Path.clear();
    m_Preview.item = nil;
    m_Preview.hidden = (_message.length > 0);
    m_StatusLabel.stringValue = _message ?: @"";
    m_StatusLabel.hidden = (_message.length == 0);
}

- (void)attachToNewFilepath:(std::filesystem::path)_path
{
    m_Path = std::move(_path);
    m_StatusLabel.hidden = true;
    m_StatusLabel.stringValue = @"";
    m_Preview.hidden = false;
    NSString *const path = m_Path.empty() ? nil : [NSString stringWithUTF8StdString:m_Path];
    m_Preview.item = path ? [NSURL fileURLWithPath:path] : nil;
}

- (void)addFillingSubview:(NSView *)_view
{
    [self addSubview:_view];
    const auto views = NSDictionaryOfVariableBindings(_view);
    [self addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"|-(==0)-[_view]-(==0)-|"
                                                                 options:0
                                                                 metrics:nil
                                                                   views:views]];
    [self addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"V:|-(==0)-[_view]-(==0)-|"
                                                                 options:0
                                                                 metrics:nil
                                                                   views:views]];
}

- (void)drawRect:(NSRect)_dirty_rect
{
    const auto context = NSGraphicsContext.currentContext.CGContext;
    CGContextSetFillColorWithColor(context, m_Theme->ViewerBackgroundColor().CGColor);
    CGContextFillRect(context, NSRectToCGRect(self.bounds));
}

- (void)themeHasChanged
{
    [self setNeedsDisplay:true];
}

@end
