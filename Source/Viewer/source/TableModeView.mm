// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "TableModeView.h"
#include "TableModeHost.h"
#include "Internal.h"
#include <Utility/StringExtras.h>

namespace {

NSString *CSSColor(NSColor *_color)
{
    NSColor *const rgb = [_color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    if( !rgb )
        return @"";
    return [NSString stringWithFormat:@"rgba(%d,%d,%d,%.3f)",
                                      static_cast<int>(std::lround(rgb.redComponent * 255.)),
                                      static_cast<int>(std::lround(rgb.greenComponent * 255.)),
                                      static_cast<int>(std::lround(rgb.blueComponent * 255.)),
                                      rgb.alphaComponent];
}

bool IsDark(NSColor *_background)
{
    NSColor *const rgb = [_background colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    if( !rgb )
        return false;
    const double luminance = (0.2126 * rgb.redComponent) + (0.7152 * rgb.greenComponent) + (0.0722 * rgb.blueComponent);
    return luminance < 0.5;
}

} // namespace

@implementation NCViewerTableModeView {
    std::filesystem::path m_Path;
    const nc::viewer::Theme *m_Theme;
    NCViewerTableModeHost *m_Host;
}

@synthesize host = m_Host;

- (instancetype)initWithFrame:(NSRect)_frame
                         path:(const std::filesystem::path &)_path
                        theme:(const nc::viewer::Theme &)_theme
{
    self = [super initWithFrame:_frame];
    if( self ) {
        self.translatesAutoresizingMaskIntoConstraints = false;
        m_Theme = &_theme;
        if( !NCViewerTableModeHost.resourceDirectory )
            NCViewerTableModeHost.resourceDirectory =
                [nc::viewer::Bundle().resourceURL URLByAppendingPathComponent:@"TableMode" isDirectory:true];

        m_Host = [[NCViewerTableModeHost alloc] initWithFrame:NSMakeRect(0, 0, _frame.size.width, _frame.size.height)];
        m_Host.translatesAutoresizingMaskIntoConstraints = false;
        [self addSubview:m_Host];
        const auto views = NSDictionaryOfVariableBindings(m_Host);
        [self addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"|-(==0)-[m_Host]-(==0)-|"
                                                                     options:0
                                                                     metrics:nil
                                                                       views:views]];
        [self addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"V:|-(==0)-[m_Host]-(==0)-|"
                                                                     options:0
                                                                     metrics:nil
                                                                       views:views]];
        [self themeHasChanged];
        [self attachToNewFilepath:_path];
    }
    return self;
}

- (void)dealloc
{
    [m_Host close];
}

- (void)attachToNewFilepath:(std::filesystem::path)_path
{
    m_Path = std::move(_path);
    [m_Host openWithPath:m_Path.empty() ? nil : [NSString stringWithUTF8StdString:m_Path.native()]];
}

- (NSResponder *)keyboardResponder
{
    return m_Host.webView ?: static_cast<NSResponder *>(self);
}

- (void)focusFilter
{
    [m_Host focusFilter];
}

- (void)drawRect:(NSRect) [[maybe_unused]] _dirty_rect
{
    const auto context = NSGraphicsContext.currentContext.CGContext;
    CGContextSetFillColorWithColor(context, m_Theme->ViewerBackgroundColor().CGColor);
    CGContextFillRect(context, NSRectToCGRect(self.bounds));
}

- (void)themeHasChanged
{
    NSColor *const background = m_Theme->ViewerBackgroundColor();
    NSFont *const font = m_Theme->Font();
    [m_Host setThemeWithBackground:CSSColor(background)
                              text:CSSColor(m_Theme->TextColor())
                         selection:CSSColor(m_Theme->ViewerSelectionColor())
                        fontFamily:font.familyName ?: @""
                          fontSize:font.pointSize
                            isDark:IsDark(background)];
    [self setNeedsDisplay:true];
}

@end
