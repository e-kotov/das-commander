// Copyright (C) 2019-2026 Michael Kazakov and Nimble Commander-Fork contributors. Subject to GNU General Public License
// version 3.
#include "HexModeView.h"
#include "HexModeFrame.h"
#include "HexModeInspector.h"
#include "HexModeLayout.h"
#include <Viewer/Localizable.h>

#include <Base/CFRange.h>
#include <Base/algo.h>
#include <Utility/ObjCpp.h>
#include <Utility/StringExtras.h>

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <optional>
#include <span>
#include <string>
#include <vector>

namespace nc::viewer {

namespace {

constexpr double g_HexInspectorHeight = 68.;
constexpr double g_ScrollerThickness = HexModeLayout::ScrollerThickness;
constexpr int g_BytesPerColumn = 8;

constexpr HexModeLayout::Gaps g_ModernGaps{
    .left_inset = 8.,
    .address_columns_gap = 24.,
    .between_columns_gap = 14.,
    .columns_snippet_gap = 24.,
};

NSColor *BlendColors(NSColor *_a, NSColor *_b, CGFloat _t)
{
    NSColor *const sa = [_a colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    NSColor *const sb = [_b colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    if( sa != nil && sb != nil ) {
        if( NSColor *const blended = [sa blendedColorWithFraction:_t ofColor:sb] )
            return blended;
    }
    return _a;
}

bool ColorsAreClose(NSColor *_a, NSColor *_b)
{
    NSColor *const sa = [_a colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    NSColor *const sb = [_b colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    if( sa == nil || sb == nil )
        return false;
    return std::abs(sa.redComponent - sb.redComponent) < 0.02 &&
           std::abs(sa.greenComponent - sb.greenComponent) < 0.02 &&
           std::abs(sa.blueComponent - sb.blueComponent) < 0.02;
}

struct HexDerivedPalette {
    NSColor *background = nil;
    NSColor *text = nil;
    NSColor *address = nil;
    NSColor *null_byte = nil;
    NSColor *control_byte = nil;
    NSColor *high_byte = nil;
    NSColor *non_printable_snippet = nil;
    NSColor *header_bg = nil;
    NSColor *divider = nil;
    NSColor *hover_bg = nil;
    NSColor *selection_bg = nil;
};

HexDerivedPalette BuildHexPalette(const Theme &_theme)
{
    NSColor *const bg = _theme.ViewerBackgroundColor();
    NSColor *const text = _theme.TextColor();
    NSColor *const comment = _theme.TextSyntaxCommentColor();
    NSColor *const number = _theme.TextSyntaxNumberColor();
    NSColor *const keyword = _theme.TextSyntaxKeywordColor();
    NSColor *const selection = _theme.ViewerSelectionColor();

    HexDerivedPalette p;
    p.background = bg;
    p.text = text;
    p.address = BlendColors(comment, text, 0.15);
    p.null_byte = BlendColors(text, bg, 0.62);
    p.control_byte = BlendColors(number, text, 0.25);
    p.high_byte = BlendColors(keyword, text, 0.30);
    p.non_printable_snippet = BlendColors(text, bg, 0.58);
    p.header_bg = BlendColors(bg, text, 0.045);
    p.divider = BlendColors(bg, text, 0.14);
    p.selection_bg = selection;
    if( ColorsAreClose(bg, selection) )
        p.hover_bg = BlendColors(bg, text, 0.12);
    else
        p.hover_bg = BlendColors(bg, selection, 0.42);
    return p;
}

int AddressDigitsForFileSize(uint64_t _file_size) noexcept
{
    if( _file_size <= 0xFFFFFFFFULL )
        return 8;
    if( _file_size <= 0xFFFFFFFFFFULL )
        return 10;
    return 12;
}

void CopyStringToPasteboard(NSString *_string)
{
    if( _string == nil )
        return;
    NSPasteboard *const pb = NSPasteboard.generalPasteboard;
    [pb clearContents];
    [pb setString:_string forType:NSPasteboardTypeString];
}

using HexDigitGlyphs = std::array<CGGlyph, 16>;

std::optional<HexDigitGlyphs> MakeHexDigitGlyphs(CTFontRef _font, CGFloat _width)
{
    // Leave transformed or proportional fonts on the existing Core Text shaping path.
    if( _font == nullptr || _width <= 0. || !CGAffineTransformIsIdentity(CTFontGetMatrix(_font)) )
        return std::nullopt;
    constexpr std::array<UniChar, 16> digits{
        '0', '1', '2', '3', '4', '5', '6', '7', '8', '9', 'A', 'B', 'C', 'D', 'E', 'F'};
    HexDigitGlyphs glyphs{};
    if( !CTFontGetGlyphsForCharacters(_font, digits.data(), glyphs.data(), glyphs.size()) )
        return std::nullopt;
    std::array<CGSize, 16> advances{};
    CTFontGetAdvancesForGlyphs(_font, kCTFontOrientationHorizontal, glyphs.data(), advances.data(), glyphs.size());
    if( !std::ranges::all_of(advances, [_width](CGSize _advance) {
            return std::abs(_advance.width - _width) < 0.05 && std::abs(_advance.height) < 0.05;
        }) )
        return std::nullopt;
    return glyphs;
}

struct HexGlyphBatch {
    std::vector<CGGlyph> glyphs;
    std::vector<CGPoint> positions;

    void Reset()
    {
        glyphs.clear();
        positions.clear();
    }

    void Append(CGGlyph _glyph, CGPoint _position)
    {
        glyphs.push_back(_glyph);
        positions.push_back(_position);
    }
};

enum class HexSelectionOrigin : uint8_t {
    Hex = 0,
    Snippet = 1
};

} // namespace

} // namespace nc::viewer

@interface NCViewerHexInspectorView : NSView

@property(nonatomic, copy) void (^onToggleEndian)();
@property(nonatomic, copy) void (^onCollapse)();
@property(nonatomic) bool bigEndian;

- (void)updatePalette:(const nc::viewer::HexDerivedPalette &)_palette;
- (void)updateValues:(const nc::viewer::HexInspectorValues &)_values
        globalOffset:(int64_t)_offset
     selectionLength:(int64_t)_selection_length;

@end

@implementation NCViewerHexInspectorView {
    nc::viewer::HexDerivedPalette m_Palette;
    nc::viewer::HexInspectorValues m_Values;
    int64_t m_GlobalOffset;
    int64_t m_SelectionLength;
    bool m_BigEndian;
    NSFont *m_MonoFont;
    NSButton *m_EndianButton;
    NSButton *m_CollapseButton;
}

@synthesize onToggleEndian;
@synthesize onCollapse;

- (instancetype)initWithFrame:(NSRect)_frame
{
    self = [super initWithFrame:_frame];
    if( self ) {
        self.translatesAutoresizingMaskIntoConstraints = false;
        self.clipsToBounds = true;
        m_GlobalOffset = -1;
        m_SelectionLength = 0;
        m_BigEndian = false;
        m_MonoFont = [NSFont monospacedSystemFontOfSize:11.0 weight:NSFontWeightRegular];

        m_EndianButton = [NSButton buttonWithTitle:@"LE" target:self action:@selector(handleToggleEndian:)];
        m_EndianButton.translatesAutoresizingMaskIntoConstraints = false;
        m_EndianButton.bezelStyle = NSBezelStyleInline;
        m_EndianButton.font = [NSFont monospacedSystemFontOfSize:10.0 weight:NSFontWeightMedium];
        m_EndianButton.toolTip = nc::viewer::localizable::HexInspectorEndianTooltip();
        [self addSubview:m_EndianButton];

        m_CollapseButton = [[NSButton alloc] initWithFrame:NSZeroRect];
        m_CollapseButton.translatesAutoresizingMaskIntoConstraints = false;
        m_CollapseButton.bordered = false;
        m_CollapseButton.buttonType = NSButtonTypeMomentaryChange;
        NSImageSymbolConfiguration *const sym_cfg =
            [NSImageSymbolConfiguration configurationWithPointSize:10.0 weight:NSFontWeightMedium];
        NSImage *const chevron = [[NSImage imageWithSystemSymbolName:@"chevron.down"
                                            accessibilityDescription:nil] imageWithSymbolConfiguration:sym_cfg];
        [chevron setTemplate:true];
        m_CollapseButton.image = chevron;
        m_CollapseButton.imagePosition = NSImageOnly;
        m_CollapseButton.target = self;
        m_CollapseButton.action = @selector(handleCollapse:);
        m_CollapseButton.toolTip = nc::viewer::localizable::HexInspectorHideTooltip();
        [self addSubview:m_CollapseButton];

        [NSLayoutConstraint activateConstraints:@[
            [m_CollapseButton.topAnchor constraintEqualToAnchor:self.topAnchor constant:4.],
            [m_CollapseButton.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-8.],
            [m_CollapseButton.widthAnchor constraintEqualToConstant:18.],
            [m_CollapseButton.heightAnchor constraintEqualToConstant:18.],

            [m_EndianButton.centerYAnchor constraintEqualToAnchor:m_CollapseButton.centerYAnchor],
            [m_EndianButton.trailingAnchor constraintEqualToAnchor:m_CollapseButton.leadingAnchor constant:-6.],
            [m_EndianButton.widthAnchor constraintGreaterThanOrEqualToConstant:30.],
            [m_EndianButton.heightAnchor constraintEqualToConstant:17.],
        ]];
    }
    return self;
}

- (BOOL)isFlipped
{
    return true;
}

- (BOOL)isOpaque
{
    return true;
}

- (bool)bigEndian
{
    return m_BigEndian;
}

- (void)setBigEndian:(bool)_big_endian
{
    m_BigEndian = _big_endian;
    m_EndianButton.title = m_BigEndian ? @"BE" : @"LE";
    [self setNeedsDisplay:true];
}

- (void)handleToggleEndian:(id) [[maybe_unused]] _sender
{
    if( self.onToggleEndian )
        self.onToggleEndian();
}

- (void)handleCollapse:(id) [[maybe_unused]] _sender
{
    if( self.onCollapse )
        self.onCollapse();
}

- (void)updatePalette:(const nc::viewer::HexDerivedPalette &)_palette
{
    m_Palette = _palette;
    m_CollapseButton.contentTintColor = m_Palette.address ?: NSColor.secondaryLabelColor;
    [self setNeedsDisplay:true];
}

- (void)updateValues:(const nc::viewer::HexInspectorValues &)_values
        globalOffset:(int64_t)_offset
     selectionLength:(int64_t)_selection_length
{
    m_Values = _values;
    m_GlobalOffset = _offset;
    m_SelectionLength = _selection_length;
    [self setNeedsDisplay:true];
}

- (void)drawKey:(NSString *)_key
          value:(NSString *)_value
         dimmed:(bool)_dimmed
             at:(CGPoint)_pt
       maxWidth:(CGFloat)_max_width
       keyAttrs:(NSDictionary *)_key_attrs
       valAttrs:(NSDictionary *)_val_attrs
       dimAttrs:(NSDictionary *)_dim_attrs
{
    const CGSize key_sz = [_key sizeWithAttributes:_key_attrs];
    [_key drawAtPoint:_pt withAttributes:_key_attrs];
    const CGFloat val_x = _pt.x + key_sz.width + 4.;
    const CGFloat avail = _max_width - (key_sz.width + 4.);
    if( avail <= 4. )
        return;
    NSDictionary *const chosen = _dimmed ? _dim_attrs : _val_attrs;
    [_value drawWithRect:NSMakeRect(val_x, _pt.y, avail, 16.)
                 options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingTruncatesLastVisibleLine
              attributes:chosen];
}

- (void)drawRect:(NSRect) [[maybe_unused]] _dirty_rect
{
    const CGContextRef ctx = NSGraphicsContext.currentContext.CGContext;
    NSColor *const bg = m_Palette.header_bg ?: NSColor.controlBackgroundColor;
    NSColor *const divider = m_Palette.divider ?: NSColor.separatorColor;
    NSColor *const key_color = m_Palette.address ?: NSColor.secondaryLabelColor;
    NSColor *const val_color = m_Palette.text ?: NSColor.labelColor;
    NSColor *const dim_color = m_Palette.non_printable_snippet ?: NSColor.tertiaryLabelColor;

    CGContextSetFillColorWithColor(ctx, bg.CGColor);
    CGContextFillRect(ctx, NSRectToCGRect(self.bounds));

    CGContextSetFillColorWithColor(ctx, divider.CGColor);
    CGContextFillRect(ctx, CGRectMake(0., 0., self.bounds.size.width, 1.));

    NSDictionary *const key_attrs = @{
        NSFontAttributeName: m_MonoFont,
        NSForegroundColorAttributeName: key_color,
    };
    NSDictionary *const val_attrs = @{
        NSFontAttributeName: m_MonoFont,
        NSForegroundColorAttributeName: val_color,
    };
    NSDictionary *const dim_attrs = @{
        NSFontAttributeName: m_MonoFont,
        NSForegroundColorAttributeName: dim_color,
    };

    const CGFloat pad_x = 10.;
    const CGFloat right_reserve = 72.;
    const CGFloat row1_y = 6.;
    const CGFloat row2_y = 26.;
    const CGFloat row3_y = 46.;

    // Row 1: Offset, optional Sel, Bin
    const CGFloat row1_width = std::max<CGFloat>(100., self.bounds.size.width - pad_x - right_reserve);
    NSString *offset_str = @"—";
    if( m_Values.valid && m_GlobalOffset >= 0 ) {
        const std::string hex_off = nc::viewer::FormatOffsetHex(m_GlobalOffset);
        offset_str = [NSString stringWithFormat:@"%s (%lld)", hex_off.c_str(), static_cast<long long>(m_GlobalOffset)];
    }
    [self drawKey:@"Offset"
            value:offset_str
           dimmed:!m_Values.valid
               at:CGPointMake(pad_x, row1_y)
         maxWidth:row1_width * 0.44
         keyAttrs:key_attrs
         valAttrs:val_attrs
         dimAttrs:dim_attrs];

    const CGFloat sel_x = pad_x + (row1_width * 0.45);
    if( m_SelectionLength > 0 ) {
        NSString *const sel_str = [NSString stringWithFormat:@"%lld B", static_cast<long long>(m_SelectionLength)];
        [self drawKey:@"Sel"
                value:sel_str
               dimmed:false
                   at:CGPointMake(sel_x, row1_y)
             maxWidth:row1_width * 0.22
             keyAttrs:key_attrs
             valAttrs:val_attrs
             dimAttrs:dim_attrs];
    }

    const CGFloat bin_x = pad_x + (row1_width * 0.68);
    NSString *bin_str = @"—";
    if( m_Values.valid )
        bin_str = [NSString stringWithUTF8StdString:m_Values.binary];
    [self drawKey:@"Bin"
            value:bin_str
           dimmed:!m_Values.valid
               at:CGPointMake(bin_x, row1_y)
         maxWidth:row1_width * 0.32
         keyAttrs:key_attrs
         valAttrs:val_attrs
         dimAttrs:dim_attrs];

    // Row 2 & 3: 5 aligned numeric columns
    const CGFloat usable_w = std::max<CGFloat>(160., self.bounds.size.width - (pad_x * 2.));
    const std::array<CGFloat, 5> col_fracs = {0.0, 0.14, 0.31, 0.52, 0.78};
    const std::array<CGFloat, 5> col_widths = {0.13, 0.16, 0.20, 0.25, 0.22};

    const auto draw_opt_u = [&](size_t col, NSString *key, std::optional<uint64_t> val, CGFloat y) {
        NSString *const str = val ? [NSString stringWithFormat:@"%llu", static_cast<unsigned long long>(*val)] : @"—";
        [self drawKey:key
                value:str
               dimmed:!val.has_value()
                   at:CGPointMake(pad_x + (usable_w * col_fracs[col]), y)
             maxWidth:usable_w * col_widths[col]
             keyAttrs:key_attrs
             valAttrs:val_attrs
             dimAttrs:dim_attrs];
    };
    const auto draw_opt_i = [&](size_t col, NSString *key, std::optional<int64_t> val, CGFloat y) {
        NSString *const str = val ? [NSString stringWithFormat:@"%lld", static_cast<long long>(*val)] : @"—";
        [self drawKey:key
                value:str
               dimmed:!val.has_value()
                   at:CGPointMake(pad_x + (usable_w * col_fracs[col]), y)
             maxWidth:usable_w * col_widths[col]
             keyAttrs:key_attrs
             valAttrs:val_attrs
             dimAttrs:dim_attrs];
    };

    const auto to_u64 = [](const auto &_opt) -> std::optional<uint64_t> {
        if( !_opt )
            return std::nullopt;
        return static_cast<uint64_t>(*_opt);
    };
    const auto to_i64 = [](const auto &_opt) -> std::optional<int64_t> {
        if( !_opt )
            return std::nullopt;
        return static_cast<int64_t>(*_opt);
    };

    draw_opt_u(0, @"u8 ", to_u64(m_Values.u8), row2_y);
    draw_opt_u(1, @"u16", to_u64(m_Values.u16), row2_y);
    draw_opt_u(2, @"u32", to_u64(m_Values.u32), row2_y);
    draw_opt_u(3, @"u64", m_Values.u64, row2_y);

    NSString *f32_str = @"—";
    if( m_Values.f32 )
        f32_str = [NSString stringWithUTF8StdString:nc::viewer::FormatHexInspectorFloat(*m_Values.f32)];
    [self drawKey:@"f32"
            value:f32_str
           dimmed:!m_Values.f32.has_value()
               at:CGPointMake(pad_x + (usable_w * col_fracs[4]), row2_y)
         maxWidth:usable_w * col_widths[4]
         keyAttrs:key_attrs
         valAttrs:val_attrs
         dimAttrs:dim_attrs];

    draw_opt_i(0, @"i8 ", to_i64(m_Values.i8), row3_y);
    draw_opt_i(1, @"i16", to_i64(m_Values.i16), row3_y);
    draw_opt_i(2, @"i32", to_i64(m_Values.i32), row3_y);
    draw_opt_i(3, @"i64", m_Values.i64, row3_y);

    NSString *f64_str = @"—";
    if( m_Values.f64 )
        f64_str = [NSString stringWithUTF8StdString:nc::viewer::FormatHexInspectorDouble(*m_Values.f64)];
    [self drawKey:@"f64"
            value:f64_str
           dimmed:!m_Values.f64.has_value()
               at:CGPointMake(pad_x + (usable_w * col_fracs[4]), row3_y)
         maxWidth:usable_w * col_widths[4]
         keyAttrs:key_attrs
         valAttrs:val_attrs
         dimAttrs:dim_attrs];
}

@end

@implementation NCViewerHexModeView {
    std::shared_ptr<const nc::viewer::DataBackend> m_Backend;
    const nc::viewer::Theme *m_Theme;
    nc::viewer::HexDerivedPalette m_Palette;
    std::shared_ptr<const nc::viewer::TextModeWorkingSet> m_WorkingSet;
    std::shared_ptr<const nc::viewer::HexModeFrame> m_Frame;
    nc::utility::FontGeometryInfo m_FontInfo;
    std::unique_ptr<nc::viewer::HexModeLayout> m_Layout;
    NSScroller *m_VerticalScroller;
    NSScroller *m_HorizontalScroller;
    NSLayoutConstraint *m_VerticalScrollerTopConstraint;
    NSLayoutConstraint *m_VerticalScrollerBottomConstraint;
    NSLayoutConstraint *m_HorizontalScrollerTrailingConstraint;
    NCViewerHexInspectorView *m_InspectorView;
    NSLayoutConstraint *m_InspectorHeightConstraint;
    NSTrackingArea *m_TrackingArea;
    std::optional<nc::viewer::HexModeLayout::HoverHit> m_HoverHit;
    nc::viewer::HexBytesPerRowMode m_BytesPerRowMode;
    nc::viewer::HexSelectionOrigin m_SelectionOrigin;
    bool m_InspectorVisible;
    bool m_InspectorBigEndian;
    bool m_PinnedToEnd;
    int m_NumColumns;
    std::optional<nc::viewer::HexDigitGlyphs> m_ByteGlyphs;
    std::array<nc::viewer::HexGlyphBatch, 4> m_ByteGlyphBatches;
}

@synthesize delegate;

- (instancetype)initWithFrame:(NSRect)_frame
                      backend:(std::shared_ptr<const nc::viewer::DataBackend>)_backend
                        theme:(const nc::viewer::Theme &)_theme
{
    self = [super initWithFrame:_frame];
    if( self ) {
        self.translatesAutoresizingMaskIntoConstraints = false;
        self.clipsToBounds = true;
        m_Backend = _backend;
        m_Theme = &_theme;
        m_FontInfo = nc::utility::FontGeometryInfo{(__bridge CTFontRef)m_Theme->Font()};
        m_ByteGlyphs =
            nc::viewer::MakeHexDigitGlyphs((__bridge CTFontRef)m_Theme->Font(), m_FontInfo.PreciseMonospaceWidth());
        m_Palette = nc::viewer::BuildHexPalette(*m_Theme);
        m_BytesPerRowMode = nc::viewer::HexBytesPerRowMode::Auto;
        m_SelectionOrigin = nc::viewer::HexSelectionOrigin::Hex;
        m_InspectorVisible = true;
        m_InspectorBigEndian = false;
        m_PinnedToEnd = false;
        m_WorkingSet = [self makeEmptyTextModeWorkingSet];
        m_NumColumns = [self desiredColumnCountForWidth:_frame.size.width];
        m_Frame = [self buildFrame];

        nc::viewer::HexModeLayout::Source layout_source;
        layout_source.file_size = static_cast<long>(m_Backend->FileSize());
        layout_source.frame = m_Frame;
        layout_source.view_size =
            CGSizeMake(_frame.size.width, std::max(0., _frame.size.height - nc::viewer::g_HexInspectorHeight));
        layout_source.scroll_offset = nc::viewer::HexModeLayout::ScrollOffset{};
        layout_source.header_height = [self headerHeight];
        m_Layout = std::make_unique<nc::viewer::HexModeLayout>(layout_source);
        m_Layout->SetGaps(nc::viewer::g_ModernGaps);

        [self setupSubviews];

        [NSNotificationCenter.defaultCenter addObserver:self
                                               selector:@selector(frameDidChange)
                                                   name:NSViewFrameDidChangeNotification
                                                 object:self];

        [self backendContentHasChanged];
    }
    return self;
}

- (void)setupSubviews
{
    __weak NCViewerHexModeView *const weak_self = self;

    m_InspectorView = [[NCViewerHexInspectorView alloc] initWithFrame:NSZeroRect];
    [m_InspectorView updatePalette:m_Palette];
    m_InspectorView.bigEndian = m_InspectorBigEndian;
    m_InspectorView.onToggleEndian = ^{
      if( NCViewerHexModeView *const strong_self = weak_self )
          strong_self.inspectorBigEndian = !strong_self.inspectorBigEndian;
    };
    m_InspectorView.onCollapse = ^{
      if( NCViewerHexModeView *const strong_self = weak_self ) {
          strong_self.inspectorVisible = false;
          if( [strong_self.delegate respondsToSelector:@selector(hexModeView:didChangeInspectorVisible:)] )
              [strong_self.delegate hexModeView:strong_self didChangeInspectorVisible:false];
      }
    };
    [self addSubview:m_InspectorView];

    m_VerticalScroller = [[NSScroller alloc] initWithFrame:NSMakeRect(0, 0, 15, 100)];
    m_VerticalScroller.enabled = true;
    m_VerticalScroller.target = self;
    m_VerticalScroller.action = @selector(onVerticalScroll:);
    m_VerticalScroller.translatesAutoresizingMaskIntoConstraints = false;
    [self addSubview:m_VerticalScroller];

    m_HorizontalScroller = [[NSScroller alloc] initWithFrame:NSMakeRect(0, 0, 100, 15)];
    m_HorizontalScroller.enabled = true;
    m_HorizontalScroller.target = self;
    m_HorizontalScroller.action = @selector(onHorizontalScroll:);
    m_HorizontalScroller.translatesAutoresizingMaskIntoConstraints = false;
    [self addSubview:m_HorizontalScroller];

    m_InspectorHeightConstraint = [m_InspectorView.heightAnchor
        constraintEqualToConstant:m_InspectorVisible ? nc::viewer::g_HexInspectorHeight : 0.];
    m_VerticalScrollerTopConstraint =
        [m_VerticalScroller.topAnchor constraintEqualToAnchor:self.topAnchor constant:m_Layout->BodyRect().origin.y];
    m_VerticalScrollerBottomConstraint =
        [m_VerticalScroller.bottomAnchor constraintEqualToAnchor:m_InspectorView.topAnchor constant:0.];
    m_HorizontalScrollerTrailingConstraint =
        [m_HorizontalScroller.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:0.];

    [NSLayoutConstraint activateConstraints:@[
        [m_InspectorView.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [m_InspectorView.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [m_InspectorView.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
        m_InspectorHeightConstraint,

        [m_VerticalScroller.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [m_VerticalScroller.widthAnchor constraintEqualToConstant:nc::viewer::g_ScrollerThickness],
        m_VerticalScrollerTopConstraint,
        m_VerticalScrollerBottomConstraint,

        [m_HorizontalScroller.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        m_HorizontalScrollerTrailingConstraint,
        [m_HorizontalScroller.bottomAnchor constraintEqualToAnchor:m_InspectorView.topAnchor],
        [m_HorizontalScroller.heightAnchor constraintEqualToConstant:nc::viewer::g_ScrollerThickness],
    ]];
}

- (void)updateScrollerInsets
{
    const double top_inset = m_Layout->BodyRect().origin.y;
    const double bottom_inset = m_HorizontalScroller.hidden ? 0. : -nc::viewer::g_ScrollerThickness;
    const double trailing_inset = m_VerticalScroller.hidden ? 0. : -nc::viewer::g_ScrollerThickness;
    if( m_VerticalScrollerTopConstraint.constant != top_inset ||
        m_VerticalScrollerBottomConstraint.constant != bottom_inset ||
        m_HorizontalScrollerTrailingConstraint.constant != trailing_inset ) {
        m_VerticalScrollerTopConstraint.constant = top_inset;
        m_VerticalScrollerBottomConstraint.constant = bottom_inset;
        m_HorizontalScrollerTrailingConstraint.constant = trailing_inset;
        [self.window invalidateCursorRectsForView:self];
    }
}

- (double)headerHeight
{
    return std::ceil(m_FontInfo.LineHeight()) + 8.;
}

- (double)inspectorHeight
{
    return m_InspectorVisible ? nc::viewer::g_HexInspectorHeight : 0.;
}

- (double)heightAboveInspector
{
    return std::max(0., self.bounds.size.height - [self inspectorHeight]);
}

- (int)desiredColumnCountForWidth:(double)_width
{
    switch( m_BytesPerRowMode ) {
        case nc::viewer::HexBytesPerRowMode::Bytes8:
            return 1;
        case nc::viewer::HexBytesPerRowMode::Bytes16:
            return 2;
        case nc::viewer::HexBytesPerRowMode::Bytes32:
            return 4;
        case nc::viewer::HexBytesPerRowMode::Auto: {
            const int digits = nc::viewer::AddressDigitsForFileSize(m_Backend ? m_Backend->FileSize() : 0);
            return nc::viewer::HexModeLayout::ChooseColumnsForWidth(
                _width, m_FontInfo, digits, nc::viewer::g_BytesPerColumn, nc::viewer::g_ModernGaps);
        }
    }
    return 2;
}

- (nc::viewer::HexBytesPerRowMode)bytesPerRowMode
{
    return m_BytesPerRowMode;
}

- (void)setBytesPerRowMode:(nc::viewer::HexBytesPerRowMode)_mode
{
    if( m_BytesPerRowMode == _mode )
        return;
    m_BytesPerRowMode = _mode;
    [self relayoutRebuildingFrame:false];
}

- (bool)inspectorVisible
{
    return m_InspectorVisible;
}

- (void)setInspectorVisible:(bool)_visible
{
    if( m_InspectorVisible == _visible )
        return;
    m_InspectorVisible = _visible;
    m_InspectorView.hidden = !m_InspectorVisible;
    m_InspectorHeightConstraint.constant = [self inspectorHeight];
    [self relayoutRebuildingFrame:false];
}

- (int)effectiveBytesPerRow
{
    return m_Frame ? m_Frame->BytesPerRow() : (m_NumColumns * nc::viewer::g_BytesPerColumn);
}

- (bool)inspectorBigEndian
{
    return m_InspectorBigEndian;
}

- (void)setInspectorBigEndian:(bool)_big_endian
{
    if( m_InspectorBigEndian == _big_endian )
        return;
    m_InspectorBigEndian = _big_endian;
    m_InspectorView.bigEndian = m_InspectorBigEndian;
    [self updateInspector];
}

- (BOOL)isFlipped
{
    return true;
}

- (BOOL)acceptsFirstResponder
{
    return true;
}

- (void)viewDidMoveToSuperview
{
    if( self.superview != nil ) {
        if( self.delegate == nil ) {
            throw std::logic_error("HexModeView was inserted without a delegete to work with");
        }
    }
}

- (void)updateTrackingAreas
{
    [super updateTrackingAreas];
    if( m_TrackingArea != nil )
        [self removeTrackingArea:m_TrackingArea];
    const NSTrackingAreaOptions opts =
        NSTrackingMouseMoved | NSTrackingMouseEnteredAndExited | NSTrackingActiveInKeyWindow | NSTrackingInVisibleRect;
    m_TrackingArea = [[NSTrackingArea alloc] initWithRect:self.bounds options:opts owner:self userInfo:nil];
    [self addTrackingArea:m_TrackingArea];
}

- (void)resetCursorRects
{
    [super resetCursorRects];
    const double hdr_h = [self headerHeight];
    const double w = self.bounds.size.width;
    [self addCursorRect:NSMakeRect(0., 0., w, hdr_h) cursor:NSCursor.arrowCursor];
    const auto body = m_Layout->BodyRect();
    if( !CGRectIsEmpty(body) )
        [self addCursorRect:NSRectFromCGRect(body) cursor:NSCursor.IBeamCursor];
    if( m_InspectorVisible )
        [self addCursorRect:NSMakeRect(0., [self heightAboveInspector], w, [self inspectorHeight])
                     cursor:NSCursor.arrowCursor];
}

- (void)backendContentHasChanged
{
    [self rebuildWorkingSetAndFrame];
    [self scrollPositionDidChange];
}

- (void)attachToNewBackend:(std::shared_ptr<const nc::viewer::DataBackend>)_backend
{
    m_Backend = _backend;
    m_PinnedToEnd = false;
    [self backendContentHasChanged];
}

- (void)rebuildWorkingSetAndFrame
{
    m_WorkingSet = [self buildWorkingSetForBackendState:*m_Backend];
    m_NumColumns = [self desiredColumnCountForWidth:self.bounds.size.width];
    m_Frame = [self buildFrame];
    m_HoverHit.reset();

    m_Layout->SetFileSize(m_Backend->FileSize());
    m_Layout->SetFrame(m_Frame);
}

- (std::shared_ptr<const nc::viewer::HexModeFrame>)buildFrame
{
    nc::viewer::HexModeFrame::Source source;
    source.font = (__bridge CTFontRef)m_Theme->Font();
    source.font_info = m_FontInfo;
    source.foreground_color = m_Palette.text.CGColor;
    source.address_color = m_Palette.address.CGColor;
    source.null_byte_color = m_Palette.null_byte.CGColor;
    source.control_byte_color = m_Palette.control_byte.CGColor;
    source.high_byte_color = m_Palette.high_byte.CGColor;
    source.non_printable_snippet_color = m_Palette.non_printable_snippet.CGColor;
    source.replace_non_printable_in_snippet = true;
    source.working_set = m_WorkingSet;
    source.raw_bytes_begin = reinterpret_cast<const std::byte *>(m_Backend->Raw());
    source.raw_bytes_end = reinterpret_cast<const std::byte *>(m_Backend->Raw()) + m_Backend->RawSize();
    source.number_of_columns = m_NumColumns;
    source.bytes_per_column = nc::viewer::g_BytesPerColumn;
    source.digits_in_address = nc::viewer::AddressDigitsForFileSize(m_Backend->FileSize());

    return std::make_shared<nc::viewer::HexModeFrame>(source);
}

- (void)syncVerticalScrollerPosition
{
    const auto scroll_pos = m_Layout->CalcScrollerPosition();
    m_VerticalScroller.doubleValue = scroll_pos.position;
    m_VerticalScroller.knobProportion = scroll_pos.proportion;
    m_VerticalScroller.hidden = !m_Layout->HasVerticalScroller();
}

- (void)syncHorizontalScrollerPosition
{
    const auto h_pos = m_Layout->CalcHorizontalScrollerPosition();
    m_HorizontalScroller.doubleValue = h_pos.position;
    m_HorizontalScroller.knobProportion = h_pos.proportion;
    m_HorizontalScroller.hidden = !m_Layout->HasHorizontalScroller();
}

- (void)updateInspector
{
    if( !m_InspectorVisible || !m_Backend )
        return;

    const auto raw_begin = reinterpret_cast<const std::byte *>(m_Backend->Raw());
    const auto raw_size = static_cast<size_t>(m_Backend->RawSize());

    const auto selection = [self globalBytesSelection];
    const auto window_start = m_WorkingSet->GlobalOffset();
    if( selection.length > 0 && selection.location >= window_start &&
        static_cast<size_t>(selection.location - window_start) < raw_size ) {
        const auto start = static_cast<size_t>(selection.location - window_start);
        const auto avail = std::min<size_t>(8, raw_size - start);
        const auto values =
            nc::viewer::DecodeHexInspectorValues(std::span{raw_begin + start, avail}, m_InspectorBigEndian);
        [m_InspectorView updateValues:values globalOffset:selection.location selectionLength:selection.length];
        return;
    }

    if( m_HoverHit && m_HoverHit->local_byte_index >= 0 &&
        static_cast<size_t>(m_HoverHit->local_byte_index) < raw_size ) {
        const auto start = static_cast<size_t>(m_HoverHit->local_byte_index);
        const auto avail = std::min<size_t>(8, raw_size - start);
        const auto values =
            nc::viewer::DecodeHexInspectorValues(std::span{raw_begin + start, avail}, m_InspectorBigEndian);
        const int64_t global_off = m_WorkingSet->GlobalOffset() + static_cast<int64_t>(start);
        [m_InspectorView updateValues:values globalOffset:global_off selectionLength:0];
        return;
    }

    [m_InspectorView updateValues:nc::viewer::HexInspectorValues {} globalOffset:-1 selectionLength:0];
}

- (void)moveUp:(id) [[maybe_unused]] _sender
{
    m_Layout->SetOffset(m_Layout->GetOffset().WithoutSmoothOffset());
    [self doMoveUpByOneLine];
    [self verticalScrollDidChange];
}

- (void)moveDown:(id) [[maybe_unused]] _sender
{
    m_Layout->SetOffset(m_Layout->GetOffset().WithoutSmoothOffset());
    [self doMoveDownByOneLine];
    [self verticalScrollDidChange];
}

- (void)pageDown:(id) [[maybe_unused]] _sender
{
    m_Layout->SetOffset(m_Layout->GetOffset().WithoutSmoothOffset());
    int lines_to_scroll = std::max(1, m_Layout->RowsInView());
    while( lines_to_scroll-- > 0 )
        [self doMoveDownByOneLine];
    [self verticalScrollDidChange];
}

- (void)pageUp:(id) [[maybe_unused]] _sender
{
    m_Layout->SetOffset(m_Layout->GetOffset().WithoutSmoothOffset());
    int lines_to_scroll = std::max(1, m_Layout->RowsInView());
    while( lines_to_scroll-- > 0 )
        [self doMoveUpByOneLine];
    [self verticalScrollDidChange];
}

- (void)onVerticalScroll:(id)_sender
{
    switch( m_VerticalScroller.hitPart ) {
        case NSScrollerIncrementPage:
            [self pageDown:_sender];
            break;
        case NSScrollerDecrementPage:
            [self pageUp:_sender];
            break;
        case NSScrollerKnob: {
            auto scroller_pos = nc::viewer::HexModeLayout::ScrollerPosition{
                .position = m_VerticalScroller.doubleValue, .proportion = m_VerticalScroller.knobProportion};
            const auto offset = m_Layout->CalcGlobalOffsetForScrollerPosition(scroller_pos);
            [self scrollToGlobalBytesOffset:offset];
            break;
        }
        default:
            break;
    }
}

- (void)onHorizontalScroll:(id) [[maybe_unused]] _sender
{
    const double max_off = m_Layout->MaxHorizontalOffset();
    if( max_off <= 0. )
        return;

    const double page_step = std::max(m_FontInfo.PreciseMonospaceWidth() * 8., self.bounds.size.width * 0.75);
    switch( m_HorizontalScroller.hitPart ) {
        case NSScrollerIncrementPage:
            m_Layout->SetHorizontalOffset(m_Layout->HorizontalOffset() + page_step);
            break;
        case NSScrollerDecrementPage:
            m_Layout->SetHorizontalOffset(m_Layout->HorizontalOffset() - page_step);
            break;
        case NSScrollerKnob:
            m_Layout->SetHorizontalOffset(m_HorizontalScroller.doubleValue * max_off);
            break;
        default:
            return;
    }
    m_HoverHit.reset();
    [self syncHorizontalScrollerPosition];
    [self updateInspector];
    [self setNeedsDisplay:true];
}

- (std::optional<int>)activeRulerColumnIndex:(CFRange)_local_bytes_selection
{
    const int bpr = m_Frame->BytesPerRow();
    if( bpr <= 0 )
        return std::nullopt;
    if( m_HoverHit && m_HoverHit->local_byte_index >= 0 )
        return m_HoverHit->local_byte_index % bpr;
    if( _local_bytes_selection.location >= 0 && _local_bytes_selection.length == 1 )
        return static_cast<int>(_local_bytes_selection.location % bpr);
    return std::nullopt;
}

- (void)drawColumnRulerWithContext:(CGContextRef)_context
                           offsets:(const nc::viewer::HexModeLayout::HorizontalOffsets &)_offsets
                      activeColumn:(std::optional<int>)_active_col
{
    const double hdr_h = [self headerHeight];
    const double view_w = self.bounds.size.width;

    CGContextSaveGState(_context);
    CGContextSetFillColorWithColor(_context, m_Palette.header_bg.CGColor);
    CGContextFillRect(_context, CGRectMake(0., 0., view_w, hdr_h));

    CGContextSetFillColorWithColor(_context, m_Palette.divider.CGColor);
    CGContextFillRect(_context, CGRectMake(0., hdr_h - 1., view_w, 1.));

    const double baseline_y =
        std::floor((hdr_h - m_FontInfo.LineHeight()) / 2.) + m_FontInfo.LineHeight() - m_FontInfo.Descent();
    NSFont *const mono_font = m_Theme->Font();
    NSDictionary *const muted_attrs = @{
        NSFontAttributeName: mono_font,
        NSForegroundColorAttributeName: m_Palette.address,
    };
    NSDictionary *const active_attrs = @{
        NSFontAttributeName: mono_font,
        NSForegroundColorAttributeName: m_Palette.text,
    };

    const auto draw_str = [&](NSString *_s, double _x, NSDictionary *_attrs) {
        const CFAttributedStringRef attr =
            CFAttributedStringCreate(nullptr, (__bridge CFStringRef)_s, (__bridge CFDictionaryRef)_attrs);
        const CTLineRef line = CTLineCreateWithAttributedString(attr);
        CGContextSetTextPosition(_context, _x, baseline_y);
        CTLineDraw(line, _context);
        CFRelease(line);
        CFRelease(attr);
    };

    draw_str(nc::viewer::localizable::HexRulerOffsetTitle(), _offsets.address, muted_attrs);

    const double symb_w = m_FontInfo.PreciseMonospaceWidth();
    const int bpc = m_Frame->BytesPerColumn();
    for( int col = 0; col < m_Frame->NumberOfColumns(); ++col ) {
        const double col_x = _offsets.columns.at(col);
        for( int b = 0; b < bpc; ++b ) {
            const int byte_idx = (col * bpc) + b;
            NSString *const label = [NSString stringWithFormat:@"%02X", byte_idx];
            const bool is_active = _active_col && *_active_col == byte_idx;
            draw_str(label, col_x + (static_cast<double>(b) * symb_w * 3.), is_active ? active_attrs : muted_attrs);
        }
    }

    draw_str(nc::viewer::localizable::HexRulerDecodedTitle(), _offsets.snippet, muted_attrs);
    CGContextRestoreGState(_context);
}

- (void)drawRect:(NSRect) [[maybe_unused]] dirtyRect
{
    const auto context = NSGraphicsContext.currentContext.CGContext;
    const auto body = m_Layout->BodyRect();
    const double body_top = CGRectGetMinY(body);

    CGContextSetFillColorWithColor(context, m_Palette.background.CGColor);
    CGContextFillRect(context, NSRectToCGRect(self.bounds));

    CGAffineTransform transform;
    transform.a = 1.;
    transform.b = 0.;
    transform.c = 0.;
    transform.d = -1.;
    transform.tx = 0.;
    transform.ty = 0.;
    CGContextSetTextMatrix(context, transform);
    CGContextSetTextDrawingMode(context, kCGTextFill);
    CGContextSetShouldSmoothFonts(context, true);
    CGContextSetShouldAntialias(context, true);

    const auto offsets = m_Layout->CalcHorizontalOffsets();
    const auto gaps = m_Layout->GetGaps();
    const auto bytes_selection = [self localBytesSelection];
    const auto chars_selection = [self localCharsSelection];

    // Clip both dividers and rows to the same body used for scroll capacity and hit-testing.
    CGContextSaveGState(context);
    CGContextClipToRect(context, body);
    CGContextSetFillColorWithColor(context, m_Palette.divider.CGColor);
    const double div1_x = std::floor(offsets.columns.front() - (gaps.address_columns_gap / 2.));
    const double div2_x = std::floor(offsets.snippet - (gaps.columns_snippet_gap / 2.));
    CGContextFillRect(context, CGRectMake(div1_x, body_top, 1., body.size.height));
    CGContextFillRect(context, CGRectMake(div2_x, body_top, 1., body.size.height));

    // Hover byte/char ranges for dual-pane cross-highlighting
    CFRange hover_bytes = CFRangeMake(-1, 0);
    CFRange hover_chars = CFRangeMake(-1, 0);
    if( m_HoverHit && m_HoverHit->local_byte_index >= 0 ) {
        if( m_HoverHit->in_snippet && m_HoverHit->local_char_index >= 0 &&
            m_HoverHit->local_char_index < m_WorkingSet->Length() ) {
            const int b0 = m_WorkingSet->ToLocalByteOffset(m_HoverHit->local_char_index);
            const int b1 = m_WorkingSet->ToLocalByteOffset(m_HoverHit->local_char_index + 1);
            hover_bytes = CFRangeMake(b0, std::max(1, b1 - b0));
            hover_chars = CFRangeMake(m_HoverHit->local_char_index, 1);
        }
        else {
            hover_bytes = CFRangeMake(m_HoverHit->local_byte_index, 1);
            if( m_HoverHit->local_char_index >= 0 && m_HoverHit->local_char_index < m_WorkingSet->Length() )
                hover_chars = CFRangeMake(m_HoverHit->local_char_index, 1);
        }
    }

    const auto [lines_start, lines_end] = m_Layout->VisibleRows();
    const auto offset = m_Layout->GetOffset();
    const auto line_height = m_Frame->FontInfo().LineHeight();
    const auto glyph_width = m_Frame->FontInfo().PreciseMonospaceWidth();
    const auto raw_bytes = m_Frame->RawBytes();
    for( auto &batch : m_ByteGlyphBatches )
        batch.Reset();
    auto line_pos = CGPointMake(gaps.left_inset,
                                m_Layout->RowOriginY() - offset.smooth + ((lines_start - offset.row) * line_height));
    for( int row_index = lines_start; row_index < lines_end; ++row_index, line_pos.y += line_height ) {
        const auto text_origin = CGPointMake(line_pos.x, line_pos.y + line_height - m_Frame->FontInfo().Descent());
        auto &row = m_Frame->RowAtIndex(row_index);

        // address
        CGContextSetTextPosition(context, offsets.address, text_origin.y);
        CTLineDraw(row.AddressLine(), context);

        // hex columns
        for( int column_index = 0; column_index < row.ColumnsNumber(); ++column_index ) {
            if( hover_bytes.location >= 0 && hover_bytes.length > 0 ) {
                const auto hov_bg =
                    m_Layout->CalcColumnSelectionBackground(hover_bytes, row_index, column_index, offsets);
                if( hov_bg.first < hov_bg.second ) {
                    [self fillHighlightRect:CGRectMake(hov_bg.first - 2.,
                                                       line_pos.y,
                                                       hov_bg.second - hov_bg.first + 4.,
                                                       line_height)
                                  withColor:m_Palette.hover_bg.CGColor];
                }
            }
            const auto sel_bg =
                m_Layout->CalcColumnSelectionBackground(bytes_selection, row_index, column_index, offsets);
            if( sel_bg.first < sel_bg.second ) {
                [self fillHighlightRect:CGRectMake(sel_bg.first, line_pos.y, sel_bg.second - sel_bg.first, line_height)
                              withColor:m_Palette.selection_bg.CGColor];
            }

            const auto first_byte =
                static_cast<size_t>(row.BytesStart()) + (static_cast<size_t>(column_index) * m_Frame->BytesPerColumn());
            const auto byte_count = static_cast<size_t>(row.BytesInColum(column_index));
            const double x = offsets.columns.at(column_index);
            if( m_ByteGlyphs && first_byte <= raw_bytes.size() && byte_count <= raw_bytes.size() - first_byte ) {
                for( size_t byte_index = 0; byte_index < byte_count; ++byte_index ) {
                    const std::byte value = raw_bytes[first_byte + byte_index];
                    const auto byte = std::to_integer<uint8_t>(value);
                    auto &batch = m_ByteGlyphBatches[static_cast<size_t>(nc::viewer::ClassifyHexByte(value))];
                    const double glyph_x = x + (static_cast<double>(byte_index) * 3. * glyph_width);
                    batch.Append((*m_ByteGlyphs)[byte >> 4U], CGPointMake(glyph_x, -text_origin.y));
                    batch.Append((*m_ByteGlyphs)[byte & 0x0FU], CGPointMake(glyph_x + glyph_width, -text_origin.y));
                }
            }
            else {
                CGContextSetTextPosition(context, x, text_origin.y);
                CTLineDraw(row.ColumnLine(column_index), context);
            }
        }

        // decoded snippet column
        if( hover_chars.location >= 0 && hover_chars.length > 0 ) {
            const auto hov_bg = m_Layout->CalcSnippetSelectionBackground(hover_chars, row_index, offsets);
            if( hov_bg.first < hov_bg.second ) {
                [self fillHighlightRect:CGRectMake(hov_bg.first, line_pos.y, hov_bg.second - hov_bg.first, line_height)
                              withColor:m_Palette.hover_bg.CGColor];
            }
        }
        const auto sel_bg = m_Layout->CalcSnippetSelectionBackground(chars_selection, row_index, offsets);
        if( sel_bg.first < sel_bg.second ) {
            [self fillHighlightRect:CGRectMake(sel_bg.first, line_pos.y, sel_bg.second - sel_bg.first, line_height)
                          withColor:m_Palette.selection_bg.CGColor];
        }
        if( row.CharsNum() > 0 ) {
            CGContextSetTextPosition(context, offsets.snippet, text_origin.y);
            CTLineDraw(row.SnippetLine(), context);
        }
    }

    const auto draw_byte_batch = [&](nc::viewer::HexByteCategory _category, NSColor *_color) {
        const auto &batch = m_ByteGlyphBatches[static_cast<size_t>(_category)];
        if( batch.glyphs.empty() )
            return;
        CGContextSetTextMatrix(context, transform);
        CGContextSetTextPosition(context, 0., 0.);
        CGContextSetFillColorWithColor(context, _color.CGColor);
        CTFontDrawGlyphs((__bridge CTFontRef)m_Theme->Font(),
                         batch.glyphs.data(),
                         batch.positions.data(),
                         batch.glyphs.size(),
                         context);
    };
    draw_byte_batch(nc::viewer::HexByteCategory::Null, m_Palette.null_byte);
    draw_byte_batch(nc::viewer::HexByteCategory::Control, m_Palette.control_byte);
    draw_byte_batch(nc::viewer::HexByteCategory::PrintableASCII, m_Palette.text);
    draw_byte_batch(nc::viewer::HexByteCategory::HighByte, m_Palette.high_byte);

    CGContextRestoreGState(context);

    // Draw pinned top column ruler last so it cleanly covers scrolled content
    [self drawColumnRulerWithContext:context
                             offsets:offsets
                        activeColumn:[self activeRulerColumnIndex:bytes_selection]];
}

- (void)fillHighlightRect:(CGRect)_rc withColor:(CGColorRef)_color
{
    const auto context = NSGraphicsContext.currentContext.CGContext;
    CGContextSaveGState(context);
    CGContextSetShouldAntialias(context, false);
    CGContextSetFillColorWithColor(context, _color);
    CGContextFillRect(context, _rc);
    CGContextRestoreGState(context);
}

- (void)drawFocusRingMask
{
    NSRectFill(self.focusRingMaskBounds);
}

- (NSRect)focusRingMaskBounds
{
    return self.bounds;
}

- (void)frameDidChange
{
    [self relayoutRebuildingFrame:false];
}

- (void)relayoutRebuildingFrame:(bool)_rebuild
{
    // Capture the anchor and EOF intent before changing any viewport geometry.
    const auto old_frame = m_Frame;
    const auto old_offset = m_Layout->GetOffset();
    const bool pin_end = m_PinnedToEnd && [self isAtTheEnd];
    const auto anchor = pin_end ? static_cast<int64_t>(m_Backend->FileSize()) : m_Layout->CalcGlobalOffset();
    const int columns = [self desiredColumnCountForWidth:self.bounds.size.width];
    if( _rebuild || columns != m_NumColumns ) {
        m_NumColumns = columns;
        m_Frame = [self buildFrame];
    }
    m_Layout->SetViewport(
        m_Frame, CGSizeMake(self.bounds.size.width, [self heightAboveInspector]), [self headerHeight]);

    const double lh = m_FontInfo.LineHeight();
    const auto smooth = pin_end ? 0. : std::clamp(old_offset.smooth, -lh, lh);
    if( ![self restoreByteAnchor:anchor smoothOffset:smooth] ) {
        // If a standalone view has no delegate, or the read fails, stay as close
        // to the old anchor as the current window permits.
        const int row =
            nc::viewer::HexModeLayout::FindEqualVerticalOffsetForRebuiltFrame(*old_frame, old_offset.row, *m_Frame);
        m_Layout->SetOffset({.row = row, .smooth = smooth});
    }
    m_HoverHit.reset();
    [self.window invalidateCursorRectsForView:self];
    [self scrollPositionDidChange];
}

- (bool)restoreByteAnchor:(int64_t)_offset smoothOffset:(double)_smooth
{
    if( _offset < 0 || _offset > static_cast<int64_t>(m_Backend->FileSize()) )
        return false;

    auto row = m_Layout->FindRowToScrollWithGlobalOffset(_offset);
    if( !row ) {
        const auto delegate_for_read = self.delegate;
        if( !delegate_for_read )
            return false;
        const auto desired = m_Layout->WindowPositionForGlobalOffset(_offset);
        if( desired == m_WorkingSet->GlobalOffset() || ![delegate_for_read hexModeView:self
                                                           requestsSyncBackendWindowMovementAt:desired] )
            return false;
        [self rebuildWorkingSetAndFrame];
        row = m_Layout->FindRowToScrollWithGlobalOffset(_offset);
    }
    if( !row )
        return false;
    m_Layout->SetOffset({.row = *row, .smooth = _smooth});
    return true;
}

- (bool)scrollToGlobalBytesOffset:(int64_t)_offset
{
    const auto old_frame = m_Frame;
    const bool restored = [self restoreByteAnchor:_offset smoothOffset:0.];
    if( restored ) {
        // A seek within a fully visible file does not express End intent.
        const bool requested_end = _offset == static_cast<int64_t>(m_Backend->FileSize());
        m_PinnedToEnd = _offset > 0 && [self isAtTheEnd] && (requested_end || ![self isAtTheBeginning]);
        m_HoverHit.reset();
    }
    if( restored || m_Frame != old_frame )
        [self scrollPositionDidChange];
    return restored;
}

- (void)verticalScrollDidChange
{
    // A scrollable EOF is sticky; a file that happens to fit is not. Preserve
    // an explicit End across no-op scrolls when the view is both top and bottom.
    if( ![self isAtTheEnd] )
        m_PinnedToEnd = false;
    else if( ![self isAtTheBeginning] )
        m_PinnedToEnd = true;
    [self scrollPositionDidChange];
}

- (void)scrollPositionDidChange
{
    m_Layout->ClampVerticalOffset();
    [self syncVerticalScrollerPosition];
    [self syncHorizontalScrollerPosition];
    [self updateScrollerInsets];
    [self updateInspector];
    [self setNeedsDisplay:true];

    if( self.delegate ) {
        const auto bytes_position = m_Layout->CalcGlobalOffset();
        const auto scroll_position = m_VerticalScroller.doubleValue;
        [self.delegate hexModeView:self
            didScrollAtGlobalBytePosition:bytes_position
                     withScrollerPosition:scroll_position];
    }
}

- (bool)canScrollUp
{
    return m_Layout->GetOffset().row > 0 || m_WorkingSet->GlobalOffset() > 0;
}

- (bool)isAtTheBeginning
{
    return ![self canScrollUp];
}

- (bool)canScrollDown
{
    return [self canMoveFileWindowDown] || m_Layout->GetOffset().row < m_Layout->MaxTopRow();
}

- (bool)isAtTheEnd
{
    return ![self canScrollDown];
}

- (bool)canMoveFileWindowUp
{
    return m_Backend->FilePos() > 0;
}

- (bool)canMoveFileWindowDown
{
    return m_Backend->FilePos() + m_Backend->RawSize() < m_Backend->FileSize();
}

- (bool)doMoveUpByOneLine
{
    auto scroll_offset = m_Layout->GetOffset();
    if( scroll_offset.row > 0 ) {
        scroll_offset.row--;
        m_Layout->SetOffset(scroll_offset);
        [self setNeedsDisplay:true];
        return true;
    }
    else if( [self canMoveFileWindowUp] ) {
        const auto old_frame = m_Frame;
        const auto old_anchor_row_index = std::clamp(scroll_offset.row, 0, old_frame->NumberOfRows() - 1);
        const auto old_anchor_glob_offset =
            static_cast<long>(old_frame->RowAtIndex(old_anchor_row_index).BytesStart()) +
            old_frame->WorkingSet().GlobalOffset();
        const int64_t max_wnd_pos = (m_Backend->FileSize() > m_Backend->RawSize())
                                        ? static_cast<int64_t>(m_Backend->FileSize() - m_Backend->RawSize())
                                        : int64_t{0};
        const auto desired_window_offset =
            std::clamp(old_anchor_glob_offset - static_cast<int64_t>(m_Backend->RawSize()) +
                           (static_cast<int64_t>(m_Backend->RawSize()) / 4),
                       static_cast<int64_t>(0),
                       max_wnd_pos);

        const auto rc = [self.delegate hexModeView:self requestsSyncBackendWindowMovementAt:desired_window_offset];
        if( !rc )
            return false;

        [self rebuildWorkingSetAndFrame];

        auto new_offset =
            nc::viewer::HexModeLayout::FindEqualVerticalOffsetForRebuiltFrame(*old_frame, scroll_offset.row, *m_Frame);
        if( new_offset > 0 )
            new_offset--;

        m_Layout->SetOffset({.row = new_offset, .smooth = scroll_offset.smooth});
        [self setNeedsDisplay:true];
        return true;
    }
    return false;
}

- (bool)doMoveDownByOneLine
{
    auto scroll_offset = m_Layout->GetOffset();
    if( scroll_offset.row < m_Layout->MaxTopRow() ) {
        scroll_offset.row++;
        m_Layout->SetOffset(scroll_offset);
        [self setNeedsDisplay:true];
        return true;
    }
    else if( [self canMoveFileWindowDown] ) {
        const auto old_frame = m_Frame;
        const auto old_anchor_row_index = std::clamp(scroll_offset.row, 0, old_frame->NumberOfRows() - 1);
        const auto old_anchor_glob_offset =
            static_cast<long>(old_frame->RowAtIndex(old_anchor_row_index).BytesStart()) +
            old_frame->WorkingSet().GlobalOffset();
        const auto raw_desired =
            std::max<int64_t>(old_anchor_glob_offset - (static_cast<int64_t>(m_Backend->RawSize()) / 4),
                              static_cast<int64_t>(m_Backend->FilePos()) + m_Frame->BytesPerRow());
        const int64_t max_wnd_pos = (m_Backend->FileSize() > m_Backend->RawSize())
                                        ? static_cast<int64_t>(m_Backend->FileSize() - m_Backend->RawSize())
                                        : int64_t{0};
        const auto desired_window_offset = std::clamp(raw_desired, static_cast<int64_t>(0), max_wnd_pos);

        if( desired_window_offset <= static_cast<int64_t>(m_Backend->FilePos()) )
            return false;

        const auto rc = [self.delegate hexModeView:self requestsSyncBackendWindowMovementAt:desired_window_offset];
        if( !rc )
            return false;

        [self rebuildWorkingSetAndFrame];

        auto new_offset =
            nc::viewer::HexModeLayout::FindEqualVerticalOffsetForRebuiltFrame(*old_frame, scroll_offset.row, *m_Frame);
        if( new_offset < m_Layout->MaxTopRow() )
            new_offset++;

        m_Layout->SetOffset({.row = new_offset, .smooth = scroll_offset.smooth});
        [self setNeedsDisplay:true];
        return true;
    }
    return false;
}

- (void)scrollWheelVertical:(double)_delta_y
{
    [self setNeedsDisplay:true];
    const auto delta_y = _delta_y;
    if( delta_y > 0 ) {
        double smooth_offset = m_Layout->GetOffset().smooth;
        if( [self canScrollUp] ) {
            smooth_offset -= delta_y;
            while( smooth_offset <= -m_FontInfo.LineHeight() ) {
                const auto did_move = [self doMoveUpByOneLine];
                if( !did_move )
                    break;
                smooth_offset += m_FontInfo.LineHeight();
            }
            smooth_offset = std::clamp(smooth_offset, -m_FontInfo.LineHeight(), 0.);
        }
        else {
            smooth_offset = std::max(smooth_offset - delta_y, 0.0);
        }
        m_Layout->SetOffset({.row = m_Layout->GetOffset().row, .smooth = smooth_offset});
    }
    if( delta_y < 0 ) {
        double smooth_offset = m_Layout->GetOffset().smooth;
        if( [self canScrollDown] ) {
            smooth_offset -= delta_y;
            while( smooth_offset >= m_FontInfo.LineHeight() ) {
                const auto did_move = [self doMoveDownByOneLine];
                if( !did_move )
                    break;
                smooth_offset -= m_FontInfo.LineHeight();
            }
            smooth_offset = std::clamp(smooth_offset, 0., m_FontInfo.LineHeight());
        }
        else {
            smooth_offset = std::clamp(smooth_offset - delta_y, -m_FontInfo.LineHeight(), 0.);
        }
        m_Layout->SetOffset({.row = m_Layout->GetOffset().row, .smooth = smooth_offset});
    }
}

- (void)scrollWheelHorizontal:(double)_delta_x
{
    if( m_Layout->MaxHorizontalOffset() <= 0. )
        return;
    m_Layout->SetHorizontalOffset(m_Layout->HorizontalOffset() - _delta_x);
    [self setNeedsDisplay:true];
}

- (void)scrollWheel:(NSEvent *)_event
{
    const auto delta_y =
        _event.hasPreciseScrollingDeltas ? _event.scrollingDeltaY : _event.scrollingDeltaY * m_FontInfo.LineHeight();
    const auto delta_x = _event.hasPreciseScrollingDeltas ? _event.scrollingDeltaX
                                                          : _event.scrollingDeltaX * m_FontInfo.MonospaceWidth() * 3.;
    if( delta_x == 0. && delta_y == 0. )
        return;

    m_HoverHit.reset();
    if( std::abs(delta_y) >= std::abs(delta_x) ) {
        [self scrollWheelVertical:delta_y];
        [self verticalScrollDidChange];
    }
    else {
        [self scrollWheelHorizontal:delta_x];
        [self scrollPositionDidChange];
    }
}

- (void)mouseMoved:(NSEvent *)_event
{
    const auto coords = [self convertPoint:_event.locationInWindow fromView:nil];
    const auto hit = m_Layout->HitTestByte(coords);
    if( hit == m_HoverHit )
        return;
    m_HoverHit = hit;
    [self updateInspector];
    [self setNeedsDisplay:true];
}

- (void)mouseExited:(NSEvent *) [[maybe_unused]] _event
{
    if( !m_HoverHit )
        return;
    m_HoverHit.reset();
    [self updateInspector];
    [self setNeedsDisplay:true];
}

- (void)keyDown:(NSEvent *)event
{
    if( event.charactersIgnoringModifiers.length != 1 ) {
        [super keyDown:event];
        return;
    }
    switch( [event.charactersIgnoringModifiers characterAtIndex:0] ) {
        case NSHomeFunctionKey:
            [self scrollToGlobalBytesOffset:int64_t(0)];
            break;
        case NSEndFunctionKey:
            [self scrollToGlobalBytesOffset:int64_t(m_Backend->FileSize())];
            break;
        default:
            [super keyDown:event];
            return;
    }
}

- (void)mouseDown:(NSEvent *)_event
{
    const auto coords = [self convertPoint:_event.locationInWindow fromView:nil];
    if( !CGRectContainsPoint(m_Layout->BodyRect(), coords) )
        return;

    if( _event.clickCount == 2 ) {
        [self handleDoubleClickAtPoint:coords];
        return;
    }
    [self handleSelectionWithMouseDragging:_event];
}

- (void)handleDoubleClickAtPoint:(CGPoint)_coords
{
    if( !self.delegate )
        return;
    const auto hit = m_Layout->HitTestByte(_coords);
    if( !hit )
        return;

    if( !hit->in_snippet ) {
        m_SelectionOrigin = nc::viewer::HexSelectionOrigin::Hex;
        const auto global = CFRangeMake(m_WorkingSet->GlobalOffset() + hit->local_byte_index, 1);
        [self.delegate hexModeView:self setSelection:global];
    }
    else if( hit->local_char_index >= 0 && hit->local_char_index < m_WorkingSet->Length() ) {
        m_SelectionOrigin = nc::viewer::HexSelectionOrigin::Snippet;
        const auto [start, end] =
            nc::viewer::FindSnippetWordRange(m_WorkingSet->Characters(), m_WorkingSet->Length(), hit->local_char_index);
        if( end > start ) {
            const long g0 = m_WorkingSet->ToGlobalByteOffset(start);
            const long g1 = m_WorkingSet->ToGlobalByteOffset(end);
            [self.delegate hexModeView:self setSelection:CFRangeMake(g0, g1 - g0)];
        }
    }
}

- (bool)shouldDoDraggingSelectionInColumns:(NSEvent *)_event
{
    const auto coords = [self convertPoint:_event.locationInWindow fromView:nil];
    const auto hit_part = m_Layout->HitTest(coords.x);
    if( hit_part == nc::viewer::HexModeLayout::HitPart::Columns ||
        hit_part == nc::viewer::HexModeLayout::HitPart::AddressColumsGap ) {
        return true;
    }
    if( hit_part == nc::viewer::HexModeLayout::HitPart::ColumnsSnippetGap ) {
        const auto offsets = m_Layout->CalcHorizontalOffsets();
        if( offsets.snippet - coords.x > m_Layout->GetGaps().columns_snippet_gap / 2. )
            return true;
    }
    return false;
}

- (bool)shouldDoDraggingSelectionInSnippet:(NSEvent *)_event
{
    const auto coords = [self convertPoint:_event.locationInWindow fromView:nil];
    const auto hit_part = m_Layout->HitTest(coords.x);
    if( hit_part == nc::viewer::HexModeLayout::HitPart::Snippet )
        return true;

    if( hit_part == nc::viewer::HexModeLayout::HitPart::ColumnsSnippetGap ) {
        const auto offsets = m_Layout->CalcHorizontalOffsets();
        if( offsets.snippet - coords.x < m_Layout->GetGaps().columns_snippet_gap / 2. )
            return true;
    }
    return false;
}

- (void)handleSelectionWithMouseDragging:(NSEvent *)_event
{
    const auto event_mask = NSEventMaskLeftMouseDragged | NSEventMaskLeftMouseUp;
    const auto modifying_existing_selection = bool(_event.modifierFlags & NSEventModifierFlagShift);
    const auto first_down_view_coords = [self convertPoint:_event.locationInWindow fromView:nil];
    const auto drag_coords = [&](NSEvent *event) { return [self convertPoint:event.locationInWindow fromView:nil]; };
    if( [self shouldDoDraggingSelectionInColumns:_event] ) {
        m_SelectionOrigin = nc::viewer::HexSelectionOrigin::Hex;
        const auto first_ind = m_Layout->ByteOffsetFromColumnHit(first_down_view_coords);
        const auto original_selection = [self localBytesSelection];
        for( auto event = _event; event && event.type != NSEventTypeLeftMouseUp;
             event = [self.window nextEventMatchingMask:event_mask] ) {
            const auto curr_ind = m_Layout->ByteOffsetFromColumnHit(drag_coords(event));
            const auto selection = nc::viewer::HexModeLayout::MergeSelection(
                original_selection, modifying_existing_selection, first_ind, curr_ind);
            if( selection.first != selection.second ) {
                const auto global =
                    CFRangeMake(selection.first + m_WorkingSet->GlobalOffset(), selection.second - selection.first);
                [self.delegate hexModeView:self setSelection:global];
            }
            else
                [self.delegate hexModeView:self setSelection:CFRangeMake(-1, 0)];
        }
    }
    else if( [self shouldDoDraggingSelectionInSnippet:_event] ) {
        m_SelectionOrigin = nc::viewer::HexSelectionOrigin::Snippet;
        const auto first_ind = m_Layout->CharOffsetFromSnippetHit(first_down_view_coords);
        const auto original_selection = [self localCharsSelection];
        for( auto event = _event; event && event.type != NSEventTypeLeftMouseUp;
             event = [self.window nextEventMatchingMask:event_mask] ) {
            const auto curr_ind = m_Layout->CharOffsetFromSnippetHit(drag_coords(event));
            const auto selection = nc::viewer::HexModeLayout::MergeSelection(
                original_selection, modifying_existing_selection, first_ind, curr_ind);
            if( selection.first != selection.second ) {
                const auto global = CFRangeMake(m_WorkingSet->ToGlobalByteOffset(selection.first),
                                                m_WorkingSet->ToGlobalByteOffset(selection.second) -
                                                    m_WorkingSet->ToGlobalByteOffset(selection.first));
                [self.delegate hexModeView:self setSelection:global];
            }
            else
                [self.delegate hexModeView:self setSelection:CFRangeMake(-1, 0)];
        }
    }
}

- (CFRange)globalBytesSelection
{
    return self.delegate ? [self.delegate hexModeViewProvideSelection:self] : CFRangeMake(kCFNotFound, 0);
}

- (CFRange)localBytesSelection
{
    return m_WorkingSet->ToLocalBytesRange([self globalBytesSelection]);
}

- (CFRange)localCharsSelection
{
    const auto bytes = [self localBytesSelection];
    if( nc::base::CFRangeEmpty(bytes) )
        return {.location = -1, .length = 0};

    const auto first = m_WorkingSet->ToLocalCharIndex(static_cast<int>(bytes.location));
    const auto last = m_WorkingSet->ToLocalCharIndex(static_cast<int>(nc::base::CFRangeMax(bytes)));
    return CFRangeMake(first, last - first);
}

- (CFRange)residentLocalRangeForGlobalRange:(CFRange)_range
{
    const auto window_start = m_WorkingSet->GlobalOffset();
    if( _range.location < window_start || _range.length <= 0 )
        return CFRangeMake(kCFNotFound, 0);
    const auto start = _range.location - window_start;
    const auto size = m_WorkingSet->BytesLength();
    if( start >= size || _range.length > size - start )
        return CFRangeMake(kCFNotFound, 0);
    return CFRangeMake(start, _range.length);
}

- (std::span<const std::byte>)bytesSpanForLocalRange:(CFRange)_local_range
{
    if( _local_range.length == 0 )
        return {};
    return {reinterpret_cast<const std::byte *>(m_Backend->Raw()) + _local_range.location,
            static_cast<size_t>(_local_range.length)};
}

- (void)copyDecodedTextInLocalRange:(CFRange)_range
{
    if( _range.length == 0 )
        return;
    const int first = m_WorkingSet->ToLocalCharIndex(static_cast<int>(_range.location));
    const int last = m_WorkingSet->ToLocalCharIndex(static_cast<int>(_range.location + _range.length));
    if( last > first ) {
        NSString *const str = [[NSString alloc] initWithCharacters:m_Backend->UniChars() + first
                                                            length:static_cast<NSUInteger>(last - first)];
        nc::viewer::CopyStringToPasteboard(str);
    }
}

- (void)copy:(id) [[maybe_unused]] _sender
{
    const auto selection = [self globalBytesSelection];
    const auto local_bytes = [self residentLocalRangeForGlobalRange:selection];
    if( local_bytes.length == 0 ) {
        if( selection.length > 0 )
            NSBeep();
        return;
    }

    if( m_SelectionOrigin == nc::viewer::HexSelectionOrigin::Hex ) {
        const auto bytes = [self bytesSpanForLocalRange:local_bytes];
        nc::viewer::CopyStringToPasteboard([NSString stringWithUTF8StdString:nc::viewer::FormatBytesAsHex(bytes)]);
    }
    else {
        [self copyDecodedTextInLocalRange:local_bytes];
    }
}

- (BOOL)validateUserInterfaceItem:(id<NSValidatedUserInterfaceItem>)_item
{
    if( _item.action == @selector(copy:) )
        return [self residentLocalRangeForGlobalRange:[self globalBytesSelection]].length > 0;
    return [self respondsToSelector:_item.action];
}

- (void)addCopyItemsToMenu:(NSMenu *)_menu forGlobalRange:(CFRange)_range
{
    const bool enabled = [self residentLocalRangeForGlobalRange:_range].length > 0;
    // Store global offsets so actions can recheck residency even if the read window moves.
    NSValue *const range_val = enabled ? [NSValue valueWithRange:NSMakeRange(_range.location, _range.length)] : nil;
    const auto add_item = [&](NSString *title, SEL action) {
        NSMenuItem *const item = [[NSMenuItem alloc] initWithTitle:title action:action keyEquivalent:@""];
        item.target = self;
        item.enabled = enabled;
        item.representedObject = range_val;
        [_menu addItem:item];
    };

    using namespace nc::viewer::localizable;
    add_item(HexMenuCopyHexTitle(), @selector(onContextCopyHex:));
    add_item(HexMenuCopyCompactHexTitle(), @selector(onContextCopyCompactHex:));
    add_item(HexMenuCopyTextTitle(), @selector(onContextCopyText:));
    add_item(HexMenuCopyCArrayTitle(), @selector(onContextCopyCArray:));
    add_item(HexMenuCopyOffsetTitle(), @selector(onContextCopyOffset:));
}

- (NSMenu *)menuForEvent:(NSEvent *)_event
{
    const auto coords = [self convertPoint:_event.locationInWindow fromView:nil];
    if( coords.y >= CGRectGetMaxY(m_Layout->BodyRect()) )
        return nil;

    const auto selection = [self globalBytesSelection];
    const auto hit = m_Layout->HitTestByte(coords);
    const auto clicked_range =
        hit ? CFRangeMake(m_WorkingSet->GlobalOffset() + hit->local_byte_index, 1) : CFRangeMake(kCFNotFound, 0);
    NSMenu *const menu = [[NSMenu alloc] init];
    menu.autoenablesItems = false;
    [self addCopyItemsToMenu:menu forGlobalRange:selection.length > 0 ? selection : clicked_range];

    if( selection.length > 0 && [self residentLocalRangeForGlobalRange:selection].length == 0 ) {
        NSMenuItem *const reason =
            [[NSMenuItem alloc] initWithTitle:nc::viewer::localizable::HexMenuSelectionNotLoadedTitle()
                                       action:nullptr
                                keyEquivalent:@""];
        reason.enabled = false;
        [menu addItem:reason];
        if( hit ) {
            NSMenuItem *const clicked =
                [[NSMenuItem alloc] initWithTitle:nc::viewer::localizable::HexMenuCopyClickedByteTitle()
                                           action:nullptr
                                    keyEquivalent:@""];
            NSMenu *const submenu = [[NSMenu alloc] init];
            submenu.autoenablesItems = false;
            [self addCopyItemsToMenu:submenu forGlobalRange:clicked_range];
            clicked.submenu = submenu;
            [menu addItem:clicked];
        }
    }

    [menu addItem:NSMenuItem.separatorItem];

    NSMenu *const bpr_submenu = [[NSMenu alloc] init];
    const auto add_bpr = [&](NSString *title, nc::viewer::HexBytesPerRowMode mode) {
        NSMenuItem *const item = [[NSMenuItem alloc] initWithTitle:title
                                                            action:@selector(onContextSelectBytesPerRow:)
                                                     keyEquivalent:@""];
        item.target = self;
        item.tag = static_cast<NSInteger>(mode);
        item.state = (m_BytesPerRowMode == mode) ? NSControlStateValueOn : NSControlStateValueOff;
        [bpr_submenu addItem:item];
    };
    add_bpr(nc::viewer::localizable::HexFooterAutoTitle(), nc::viewer::HexBytesPerRowMode::Auto);
    add_bpr(nc::viewer::localizable::HexMenuBytes8Title(), nc::viewer::HexBytesPerRowMode::Bytes8);
    add_bpr(nc::viewer::localizable::HexMenuBytes16Title(), nc::viewer::HexBytesPerRowMode::Bytes16);
    add_bpr(nc::viewer::localizable::HexMenuBytes32Title(), nc::viewer::HexBytesPerRowMode::Bytes32);

    NSMenuItem *const bpr_parent = [[NSMenuItem alloc] initWithTitle:nc::viewer::localizable::HexMenuBytesPerRowTitle()
                                                              action:nullptr
                                                       keyEquivalent:@""];
    bpr_parent.submenu = bpr_submenu;
    [menu addItem:bpr_parent];

    NSMenuItem *const insp_item = [[NSMenuItem alloc] initWithTitle:nc::viewer::localizable::HexMenuInspectorTitle()
                                                             action:@selector(onContextToggleInspector:)
                                                      keyEquivalent:@""];
    insp_item.target = self;
    insp_item.state = m_InspectorVisible ? NSControlStateValueOn : NSControlStateValueOff;
    [menu addItem:insp_item];

    return menu;
}

- (CFRange)localRangeFromSender:(id)_sender
{
    if( auto *item = nc::objc_cast<NSMenuItem>(_sender) ) {
        if( auto *val = nc::objc_cast<NSValue>(item.representedObject) ) {
            const NSRange r = val.rangeValue;
            return [self residentLocalRangeForGlobalRange:CFRangeMake(r.location, r.length)];
        }
    }
    return CFRangeMake(kCFNotFound, 0);
}

- (void)onContextCopyHex:(id)_sender
{
    const auto bytes = [self bytesSpanForLocalRange:[self localRangeFromSender:_sender]];
    if( !bytes.empty() )
        nc::viewer::CopyStringToPasteboard([NSString stringWithUTF8StdString:nc::viewer::FormatBytesAsHex(bytes)]);
}

- (void)onContextCopyCompactHex:(id)_sender
{
    const auto bytes = [self bytesSpanForLocalRange:[self localRangeFromSender:_sender]];
    if( !bytes.empty() )
        nc::viewer::CopyStringToPasteboard(
            [NSString stringWithUTF8StdString:nc::viewer::FormatBytesAsCompactHex(bytes)]);
}

- (void)onContextCopyText:(id)_sender
{
    [self copyDecodedTextInLocalRange:[self localRangeFromSender:_sender]];
}

- (void)onContextCopyCArray:(id)_sender
{
    const auto bytes = [self bytesSpanForLocalRange:[self localRangeFromSender:_sender]];
    if( !bytes.empty() )
        nc::viewer::CopyStringToPasteboard([NSString stringWithUTF8StdString:nc::viewer::FormatBytesAsCArray(bytes)]);
}

- (void)onContextCopyOffset:(id)_sender
{
    const auto local = [self localRangeFromSender:_sender];
    if( local.length > 0 ) {
        const auto offset = m_WorkingSet->GlobalOffset() + local.location;
        nc::viewer::CopyStringToPasteboard([NSString stringWithUTF8StdString:nc::viewer::FormatOffsetHex(offset)]);
    }
}

- (void)onContextSelectBytesPerRow:(id)_sender
{
    if( auto *item = nc::objc_cast<NSMenuItem>(_sender) ) {
        const auto mode = static_cast<nc::viewer::HexBytesPerRowMode>(item.tag);
        self.bytesPerRowMode = mode;
        if( [self.delegate respondsToSelector:@selector(hexModeView:didChangeBytesPerRowMode:)] )
            [self.delegate hexModeView:self didChangeBytesPerRowMode:mode];
    }
}

- (void)onContextToggleInspector:(id) [[maybe_unused]] _sender
{
    const bool next = !self.inspectorVisible;
    self.inspectorVisible = next;
    if( [self.delegate respondsToSelector:@selector(hexModeView:didChangeInspectorVisible:)] )
        [self.delegate hexModeView:self didChangeInspectorVisible:next];
}

- (void)selectionHasChanged
{
    [self updateInspector];
    [self setNeedsDisplay:true];
}

- (void)themeHasChanged
{
    m_FontInfo = nc::utility::FontGeometryInfo{(__bridge CTFontRef)m_Theme->Font()};
    m_ByteGlyphs =
        nc::viewer::MakeHexDigitGlyphs((__bridge CTFontRef)m_Theme->Font(), m_FontInfo.PreciseMonospaceWidth());
    m_Palette = nc::viewer::BuildHexPalette(*m_Theme);
    [m_InspectorView updatePalette:m_Palette];

    [self relayoutRebuildingFrame:true];
}

- (std::shared_ptr<const nc::viewer::TextModeWorkingSet>)makeEmptyTextModeWorkingSet
{
    char16_t chars[1] = {' '};
    int offsets[1] = {0};
    nc::viewer::TextModeWorkingSet::Source source;
    source.unprocessed_characters = chars;
    source.mapping_to_byte_offsets = offsets;
    source.characters_number = 0;
    source.bytes_offset = 0;
    source.bytes_length = 0;
    return std::make_shared<nc::viewer::TextModeWorkingSet>(source);
}

- (std::shared_ptr<const nc::viewer::TextModeWorkingSet>)buildWorkingSetForBackendState:
    (const nc::viewer::DataBackend &)_backend
{
    nc::viewer::TextModeWorkingSet::Source source;
    source.unprocessed_characters = reinterpret_cast<const char16_t *>(_backend.UniChars());
    source.mapping_to_byte_offsets = reinterpret_cast<const int *>(_backend.UniCharToByteIndeces());
    source.characters_number = _backend.UniCharsSize();
    source.bytes_offset = static_cast<long>(_backend.FilePos());
    source.bytes_length = static_cast<int>(_backend.RawSize());
    return std::make_shared<nc::viewer::TextModeWorkingSet>(source);
}

@end
