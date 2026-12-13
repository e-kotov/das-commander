// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "GhosttyView.h"

#if defined(DAS_ENABLE_GHOSTTY) && DAS_ENABLE_GHOSTTY

#include <Base/dispatch_cpp.h>
#include <Utility/BlinkScheduler.h>
#include <Utility/FontExtras.h>

#include <algorithm>
#include <atomic>
#include <cmath>
#include <string>
#include <utility>

using namespace nc::term;
using namespace nc::term::ghostty;

namespace {

constexpr NSEdgeInsets kContentInsets = {.top = 2.0, .left = 5.0, .bottom = 2.0, .right = 5.0};
constexpr int kMinGridDim = 1;
constexpr int kMaxGridDim = 1000;

NSString *PlainStringFromTextInput(id _string)
{
    if( [_string isKindOfClass:NSAttributedString.class] ) {
        NSAttributedString *const attr = _string;
        return attr.string;
    }
    if( [_string isKindOfClass:NSString.class] ) {
        NSString *const str = _string;
        return str;
    }
    return nil;
}

uint32_t FirstCodepointFromNSString(NSString *_str)
{
    if( _str == nil || _str.length == 0 )
        return 0;
    const unichar first = [_str characterAtIndex:0];
    if( first >= 0xD800u && first <= 0xDBFFu && _str.length >= 2 ) {
        const unichar second = [_str characterAtIndex:1];
        if( second >= 0xDC00u && second <= 0xDFFFu ) {
            return 0x10000u + (((first - 0xD800u) << 10u) | (second - 0xDC00u));
        }
    }
    return static_cast<uint32_t>(first);
}

bool IsPrintableUTF8(std::string_view _utf8) noexcept
{
    if( _utf8.empty() )
        return false;
    if( _utf8.size() == 1 ) {
        const auto ch = static_cast<unsigned char>(_utf8[0]);
        if( ch < 0x20u || ch == 0x7Fu )
            return false;
    }
    return true;
}

bool IsFunctionKeyPrivateUse(uint32_t _cp) noexcept
{
    return _cp >= 0xF700u && _cp <= 0xF8FFu;
}

} // namespace

@interface NCGhosttyTermView ()
- (void)onScrollerAction:(NSScroller *)_sender;
- (void)onPreferredScrollerStyleChanged:(NSNotification *)_notification;
- (void)viewFocusDidChange;
- (void)applySettingsAndRelayout;
- (void)syncScroller;
- (void)updateBlinkSchedulingForCursor:(const CursorSnapshot &)_cursor;
- (void)scheduleCoalescedOutputUpdate;
@end

@implementation NCGhosttyTermView {
    std::unique_ptr<GhosttyVTAdapter> m_Adapter;
    std::shared_ptr<nc::term::Settings> m_Settings;
    int m_SettingsNotificationTicket;
    std::function<void(int sx, int sy)> m_OnScreenResized;

    FPSLimitedDrawer *m_FPS;
    nc::utility::BlinkScheduler m_BlinkScheduler;
    NSScroller *m_Scroller;
    NSTrackingArea *m_TrackingArea;

    NSFont *m_Font;
    double m_CharWidth;
    double m_CharHeight;
    double m_BackingScale;
    bool m_IsFirstResponder;
    bool m_HideScrollbar;
    bool m_AttachToBottom;
    bool m_Overlapped;
    double m_NonOverlappedHeight;

    // Coalesces background PTY output notifications onto the main queue.
    std::atomic<bool> m_OutputUpdatePending;

    // KeyDown / NSTextInputClient coordination state (main thread only).
    bool m_InKeyDown;
    bool m_KeyDownHadMarkedText;
    bool m_KeyDownHandledByTextInput;
    std::string m_KeyDownInsertedText;

    // Smooth trackpad scroll accumulator and mouse drag selection state (main thread only).
    double m_ScrollPixelAccumulator;
    uint32_t m_PressedMouseButtonsMask;
    uint32_t m_ForwardedMouseButtonsMask; // buttons whose press was reported to the terminal
    bool m_IsDraggingSelection;
    bool m_DragMoved;
    size_t m_DragAnchorRow;
    uint16_t m_DragAnchorCol;
}

@synthesize fpsDrawer = m_FPS;
@synthesize charWidth = m_CharWidth;
@synthesize charHeight = m_CharHeight;
@synthesize onScreenResized = m_OnScreenResized;

- (instancetype)initWithFrame:(NSRect)_frameRect settings:(std::shared_ptr<nc::term::Settings>)_settings
{
    self = [super initWithFrame:_frameRect];
    if( self != nil ) {
        m_Settings = _settings != nullptr ? std::move(_settings) : DefaultSettings::SharedDefaultSettings();
        m_SettingsNotificationTicket = 0;
        m_CharWidth = 8.0;
        m_CharHeight = 16.0;
        m_BackingScale = NSScreen.mainScreen != nil ? NSScreen.mainScreen.backingScaleFactor : 2.0;
        m_IsFirstResponder = false;
        m_HideScrollbar = m_Settings->HideScrollbar();
        m_AttachToBottom = false;
        m_Overlapped = false;
        m_NonOverlappedHeight = 0.0;
        m_OutputUpdatePending.store(false, std::memory_order_relaxed);
        m_InKeyDown = false;
        m_KeyDownHadMarkedText = false;
        m_KeyDownHandledByTextInput = false;
        m_ScrollPixelAccumulator = 0.0;
        m_PressedMouseButtonsMask = 0;
        m_ForwardedMouseButtonsMask = 0;
        m_IsDraggingSelection = false;
        m_DragMoved = false;
        m_DragAnchorRow = 0;
        m_DragAnchorCol = 0;

        [self updateFontMetricsFromFont:m_Settings->Font()];

        const NSRect content_rect = [self terminalContentRectForBounds:self.bounds];
        const auto [init_cols, init_rows] = [self gridSizeForContentRect:content_rect];

        m_Adapter = std::make_unique<GhosttyVTAdapter>(init_cols, init_rows, m_CharWidth, m_CharHeight, m_BackingScale);
        m_Adapter->ApplySettings(*m_Settings);

        m_FPS = [[FPSLimitedDrawer alloc] initWithView:self];
        m_FPS.fps = static_cast<unsigned>(std::max(0, m_Settings->MaxFPS()));

        __weak NCGhosttyTermView *weak_self = self;
        m_BlinkScheduler = nc::utility::BlinkScheduler([weak_self] {
            if( NCGhosttyTermView *const me = weak_self; me != nil )
                [me->m_FPS invalidate];
        });

        m_Scroller = [[NSScroller alloc] initWithFrame:NSZeroRect];
        m_Scroller.scrollerStyle = NSScroller.preferredScrollerStyle;
        m_Scroller.controlSize = NSControlSizeRegular;
        m_Scroller.target = self;
        m_Scroller.action = @selector(onScrollerAction:);
        m_Scroller.hidden = YES;
        [self addSubview:m_Scroller];

        m_SettingsNotificationTicket = m_Settings->StartChangesObserving([weak_self] {
            if( NCGhosttyTermView *const me = weak_self; me != nil )
                [me applySettingsAndRelayout];
        });

        [NSNotificationCenter.defaultCenter addObserver:self
                                               selector:@selector(onPreferredScrollerStyleChanged:)
                                                   name:NSPreferredScrollerStyleDidChangeNotification
                                                 object:nil];

        [self layoutScroller];
        [self updateTrackingAreas];
    }
    return self;
}

- (void)dealloc
{
    [NSNotificationCenter.defaultCenter removeObserver:self];
    if( m_Adapter != nullptr )
        m_Adapter->SetCallbacks({});
    if( m_Settings != nullptr && m_SettingsNotificationTicket != 0 ) {
        auto settings = std::move(m_Settings);
        const int ticket = m_SettingsNotificationTicket;
        m_SettingsNotificationTicket = 0;
        dispatch_or_run_in_main_queue(
            [settings = std::move(settings), ticket] { settings->StopChangesObserving(ticket); });
    }
}

- (GhosttyVTAdapter &)adapter
{
    return *m_Adapter;
}

- (NSFont *)font
{
    return m_Font;
}

- (NSEdgeInsets)contentInsets
{
    return kContentInsets;
}

- (bool)attachToBottom
{
    return m_AttachToBottom;
}

- (void)setAttachToBottom:(bool)_attachToBottom
{
    if( m_AttachToBottom == _attachToBottom )
        return;
    m_AttachToBottom = _attachToBottom;
    [self syncDisplayAfterStateChange];
}

- (bool)overlapped
{
    return m_Overlapped;
}

- (void)setOverlapped:(bool)_overlapped
{
    if( m_Overlapped == _overlapped )
        return;
    m_Overlapped = _overlapped;
    [self updateTrackingAreas];
}

- (double)nonOverlappedHeight
{
    return m_NonOverlappedHeight;
}

- (void)setNonOverlappedHeight:(double)_height
{
    if( m_NonOverlappedHeight == _height )
        return;
    m_NonOverlappedHeight = _height;
    if( m_Overlapped )
        [self updateTrackingAreas];
}

- (int)cols
{
    return m_Adapter != nullptr ? static_cast<int>(m_Adapter->Cols()) : 0;
}

- (int)rows
{
    return m_Adapter != nullptr ? static_cast<int>(m_Adapter->Rows()) : 0;
}

- (void)setCallbacks:(AdapterCallbacks)_callbacks
{
    if( m_Adapter == nullptr )
        return;

    __weak NCGhosttyTermView *weak_self = self;
    AdapterCallbacks wrapped = std::move(_callbacks);
    auto user_input_cb = std::move(wrapped.on_user_input);
    auto render_hold_cb = std::move(wrapped.on_render_hold_changed);

    wrapped.on_user_input = [weak_self, cb = std::move(user_input_cb)](std::span<const std::byte> _bytes) {
        if( cb )
            cb(_bytes);
        if( NCGhosttyTermView *const me = weak_self; me != nil )
            [me scheduleCoalescedOutputUpdate];
    };
    wrapped.on_render_hold_changed = [weak_self, cb = std::move(render_hold_cb)](bool _held) {
        if( cb )
            cb(_held);
        if( !_held ) {
            if( NCGhosttyTermView *const me = weak_self; me != nil )
                [me scheduleCoalescedOutputUpdate];
        }
    };

    m_Adapter->SetCallbacks(std::move(wrapped));
}

- (void)clearCallbacks
{
    if( m_Adapter != nullptr )
        m_Adapter->SetCallbacks({});
}

- (void)feedOutput:(std::span<const std::byte>)_bytes
{
    if( m_Adapter == nullptr || _bytes.empty() )
        return;
    m_Adapter->FeedOutput(_bytes);
    if( !m_Adapter->IsRenderHeld() )
        [self scheduleCoalescedOutputUpdate];
}

- (void)scheduleCoalescedOutputUpdate
{
    if( m_OutputUpdatePending.exchange(true, std::memory_order_acq_rel) )
        return;
    __weak NCGhosttyTermView *weak_self = self;
    dispatch_to_main_queue([weak_self] {
        NCGhosttyTermView *const me = weak_self;
        if( me == nil )
            return;
        me->m_OutputUpdatePending.store(false, std::memory_order_release);
        [me syncDisplayAfterStateChange];
    });
}

- (void)scrollToBottom
{
    if( m_Adapter == nullptr )
        return;
    m_Adapter->ScrollBottom();
    [self syncDisplayAfterStateChange];
}

- (void)syncDisplayAfterStateChange
{
    if( m_Adapter == nullptr )
        return;
    [self syncScroller];
    const CursorSnapshot cursor = m_Adapter->CaptureCursor();
    [self updateBlinkSchedulingForCursor:cursor];
    [m_FPS invalidate];
}

- (void)updateFontMetricsFromFont:(NSFont *)_font
{
    NSFont *const resolved = _font != nil ? _font : [NSFont monospacedSystemFontOfSize:13.0 weight:NSFontWeightRegular];
    m_Font = resolved;
    const nc::utility::FontGeometryInfo info((__bridge CTFontRef)resolved);
    m_CharWidth = std::max(1.0, info.MonospaceWidth());
    m_CharHeight = std::max(1.0, info.LineHeight());
}

- (double)reservedScrollerWidth
{
    if( m_HideScrollbar || NSScroller.preferredScrollerStyle != NSScrollerStyleLegacy )
        return 0.0;
    return [NSScroller scrollerWidthForControlSize:NSControlSizeRegular scrollerStyle:NSScrollerStyleLegacy];
}

- (NSRect)terminalContentRectForBounds:(NSRect)_bounds
{
    const double scroller_w = [self reservedScrollerWidth];
    const double x = kContentInsets.left;
    const double y = kContentInsets.top;
    const double w = std::max(1.0, _bounds.size.width - kContentInsets.left - kContentInsets.right - scroller_w);
    const double h = std::max(1.0, _bounds.size.height - kContentInsets.top - kContentInsets.bottom);
    return NSMakeRect(x, y, w, h);
}

- (int)topPaddingRowsForContentRespectingHold:(bool)_respectHold
{
    if( !m_AttachToBottom || m_Adapter == nullptr || !m_Adapter->IsValid() )
        return 0;
    const int total_rows = static_cast<int>(m_Adapter->Rows());
    if( total_rows <= 1 )
        return 0;
    const int occupied = m_Adapter->OccupiedViewportRows(_respectHold);
    return std::clamp(total_rows - occupied, 0, total_rows - 1);
}

- (int)topPaddingRowsForContent
{
    return [self topPaddingRowsForContentRespectingHold:false];
}

- (NSRect)terminalRenderRectForBounds:(NSRect)_bounds respectHold:(bool)_respectHold
{
    NSRect rect = [self terminalContentRectForBounds:_bounds];
    const int pad_rows = [self topPaddingRowsForContentRespectingHold:_respectHold];
    if( pad_rows > 0 ) {
        const double shift = static_cast<double>(pad_rows) * m_CharHeight;
        rect.origin.y += shift;
        rect.size.height = std::max(0.0, rect.size.height - shift);
    }
    return rect;
}

- (NSRect)terminalRenderRect
{
    return [self terminalRenderRectForBounds:self.bounds respectHold:false];
}

- (std::pair<uint16_t, uint16_t>)gridSizeForContentRect:(NSRect)_contentRect
{
    const int cols =
        std::clamp(static_cast<int>(std::floor(_contentRect.size.width / m_CharWidth)), kMinGridDim, kMaxGridDim);
    const int rows =
        std::clamp(static_cast<int>(std::floor(_contentRect.size.height / m_CharHeight)), kMinGridDim, kMaxGridDim);
    return {static_cast<uint16_t>(cols), static_cast<uint16_t>(rows)};
}

- (void)layoutScroller
{
    if( m_Scroller == nil )
        return;
    const NSScrollerStyle style = NSScroller.preferredScrollerStyle;
    m_Scroller.scrollerStyle = style;
    const CGFloat width = [NSScroller scrollerWidthForControlSize:NSControlSizeRegular scrollerStyle:style];
    const NSRect b = self.bounds;
    m_Scroller.frame = NSMakeRect(std::max<CGFloat>(0.0, b.size.width - width), 0.0, width, b.size.height);
}

- (void)syncScroller
{
    if( m_Scroller == nil || m_Adapter == nullptr )
        return;
    const GhosttyTerminalScrollbar sb = m_Adapter->Scrollbar();
    if( m_HideScrollbar || sb.len == 0 || sb.total <= sb.len ) {
        m_Scroller.hidden = YES;
        return;
    }
    const size_t max_offset = sb.total - sb.len;
    const double proportion = std::clamp(static_cast<double>(sb.len) / static_cast<double>(sb.total), 0.05, 1.0);
    const double value =
        max_offset > 0 ? std::clamp(static_cast<double>(sb.offset) / static_cast<double>(max_offset), 0.0, 1.0) : 1.0;
    m_Scroller.hidden = NO;
    m_Scroller.enabled = YES;
    m_Scroller.knobProportion = proportion;
    m_Scroller.doubleValue = value;
}

- (void)recalculateGridSizeAndNotify:(bool)_notify
{
    if( m_Adapter == nullptr )
        return;

    const double scale = self.window != nil ? self.window.backingScaleFactor : m_BackingScale;
    const bool scale_changed = std::abs(scale - m_BackingScale) > 0.01;
    m_BackingScale = std::max(1.0, scale);

    const NSRect content_rect = [self terminalContentRectForBounds:self.bounds];
    const auto [new_cols, new_rows] = [self gridSizeForContentRect:content_rect];
    const uint16_t old_cols = m_Adapter->Cols();
    const uint16_t old_rows = m_Adapter->Rows();
    const bool dims_changed = (new_cols != old_cols || new_rows != old_rows);

    if( dims_changed || scale_changed || !_notify ) {
        m_Adapter->Resize(new_cols, new_rows, m_CharWidth, m_CharHeight, m_BackingScale);
        if( _notify && dims_changed && m_OnScreenResized )
            m_OnScreenResized(static_cast<int>(new_cols), static_cast<int>(new_rows));
        [self syncDisplayAfterStateChange];
    }
}

- (void)applySettingsAndRelayout
{
    if( m_Settings == nullptr || m_Adapter == nullptr )
        return;

    const bool font_changed = (m_Font == nil || ![m_Font isEqual:m_Settings->Font()]);
    const bool scrollbar_changed = (m_HideScrollbar != m_Settings->HideScrollbar());
    m_HideScrollbar = m_Settings->HideScrollbar();
    m_FPS.fps = static_cast<unsigned>(std::max(0, m_Settings->MaxFPS()));

    if( font_changed )
        [self updateFontMetricsFromFont:m_Settings->Font()];

    m_Adapter->ApplySettings(*m_Settings);

    if( font_changed || scrollbar_changed ) {
        [self layoutScroller];
        [self recalculateGridSizeAndNotify:true];
        if( font_changed ) {
            // Ensure libghostty-vt cell pixel metrics update even if cols/rows stayed equal.
            m_Adapter->Resize(m_Adapter->Cols(), m_Adapter->Rows(), m_CharWidth, m_CharHeight, m_BackingScale);
        }
    }
    [self syncDisplayAfterStateChange];
}

- (void)onPreferredScrollerStyleChanged:(NSNotification *) [[maybe_unused]] _notification
{
    [self layoutScroller];
    [self recalculateGridSizeAndNotify:true];
}

- (void)onScrollerAction:(NSScroller *)_sender
{
    if( m_Adapter == nullptr || _sender == nil )
        return;

    const GhosttyTerminalScrollbar sb = m_Adapter->Scrollbar();
    const size_t page_rows = std::max<size_t>(1, sb.len);
    const size_t max_offset = sb.total > sb.len ? (sb.total - sb.len) : 0;

    switch( _sender.hitPart ) {
        case NSScrollerKnob:
        case NSScrollerKnobSlot: {
            const double frac = std::clamp(_sender.doubleValue, 0.0, 1.0);
            const auto target = static_cast<size_t>(std::llround(frac * static_cast<double>(max_offset)));
            m_Adapter->ScrollToRow(target);
            break;
        }
        case NSScrollerDecrementPage:
            m_Adapter->ScrollDelta(-static_cast<intptr_t>(page_rows));
            break;
        case NSScrollerIncrementPage:
            m_Adapter->ScrollDelta(static_cast<intptr_t>(page_rows));
            break;
        default:
            return;
    }

    [self syncDisplayAfterStateChange];
}

- (BOOL)isFlipped
{
    return YES;
}

- (BOOL)isOpaque
{
    return YES;
}

- (BOOL)acceptsFirstResponder
{
    return YES;
}

- (BOOL)becomeFirstResponder
{
    m_IsFirstResponder = true;
    [self viewFocusDidChange];
    return YES;
}

- (BOOL)resignFirstResponder
{
    m_IsFirstResponder = false;
    m_ForwardedMouseButtonsMask = 0;
    [self viewFocusDidChange];
    return YES;
}

- (void)viewWillMoveToWindow:(NSWindow *)_newWindow
{
    NSNotificationCenter *const notify = NSNotificationCenter.defaultCenter;
    if( self.window != nil ) {
        [notify removeObserver:self name:NSWindowDidBecomeKeyNotification object:self.window];
        [notify removeObserver:self name:NSWindowDidResignKeyNotification object:self.window];
    }
    if( _newWindow != nil ) {
        [notify addObserver:self
                   selector:@selector(viewFocusDidChange)
                       name:NSWindowDidBecomeKeyNotification
                     object:_newWindow];
        [notify addObserver:self
                   selector:@selector(viewFocusDidChange)
                       name:NSWindowDidResignKeyNotification
                     object:_newWindow];
    }
    else {
        m_IsFirstResponder = false;
        [self viewFocusDidChange];
    }
    [super viewWillMoveToWindow:_newWindow];
}

- (void)viewDidMoveToWindow
{
    [super viewDidMoveToWindow];
    if( self.window != nil )
        [self recalculateGridSizeAndNotify:true];
}

- (void)viewDidChangeBackingProperties
{
    [super viewDidChangeBackingProperties];
    [self recalculateGridSizeAndNotify:true];
}

- (void)setFrameSize:(NSSize)_newSize
{
    [super setFrameSize:_newSize];
    [self layoutScroller];
    if( m_Overlapped )
        [self updateTrackingAreas];
    [self recalculateGridSizeAndNotify:true];
}

- (void)layout
{
    [super layout];
    [self layoutScroller];
    if( m_Overlapped )
        [self updateTrackingAreas];
    [self recalculateGridSizeAndNotify:true];
}

- (void)viewFocusDidChange
{
    if( m_Adapter != nullptr ) {
        const CursorSnapshot cursor = m_Adapter->CaptureCursor();
        [self updateBlinkSchedulingForCursor:cursor];
    }
    self.needsDisplay = YES;
}

- (void)updateBlinkSchedulingForCursor:(const CursorSnapshot &)_cursor
{
    const bool focused = self.window != nil && self.window.isKeyWindow && m_IsFirstResponder;
    const bool should_blink = focused && _cursor.visible && _cursor.in_viewport && _cursor.blinking;
    m_BlinkScheduler.Enable(should_blink);
}

- (void)updateTrackingAreas
{
    [super updateTrackingAreas];
    if( m_TrackingArea != nil ) {
        [self removeTrackingArea:m_TrackingArea];
        m_TrackingArea = nil;
    }
    if( m_Overlapped ) {
        if( m_NonOverlappedHeight > 0.0 ) {
            const double clamped_h = std::clamp(m_NonOverlappedHeight, 0.0, std::max(0.0, self.bounds.size.height));
            const NSRect rc = NSMakeRect(0.0, self.bounds.size.height - clamped_h, self.bounds.size.width, clamped_h);
            const NSTrackingAreaOptions options =
                NSTrackingActiveInKeyWindow | NSTrackingCursorUpdate | NSTrackingMouseMoved;
            m_TrackingArea = [[NSTrackingArea alloc] initWithRect:rc options:options owner:self userInfo:nil];
            [self addTrackingArea:m_TrackingArea];
        }
    }
    else {
        const NSTrackingAreaOptions options =
            NSTrackingActiveInKeyWindow | NSTrackingCursorUpdate | NSTrackingInVisibleRect | NSTrackingMouseMoved;
        m_TrackingArea = [[NSTrackingArea alloc] initWithRect:NSZeroRect options:options owner:self userInfo:nil];
        [self addTrackingArea:m_TrackingArea];
    }
}

- (void)cursorUpdate:(NSEvent *)_event
{
    if( m_Overlapped ) {
        if( m_TrackingArea == nil || self.window == nil ) {
            [super cursorUpdate:_event];
            return;
        }
        const NSPoint global_mouse = NSEvent.mouseLocation;
        const NSPoint window_mouse = [self.window convertPointFromScreen:global_mouse];
        const NSPoint local_mouse = [self convertPoint:window_mouse fromView:nil];
        if( !NSPointInRect(local_mouse, m_TrackingArea.rect) ) {
            [super cursorUpdate:_event];
            return;
        }
    }
    if( m_Adapter != nullptr && m_Adapter->IsMouseTrackingEnabled() )
        [NSCursor.arrowCursor set];
    else
        [NSCursor.IBeamCursor set];
}

- (void)drawRect:(NSRect)_dirtyRect
{
    const CGContextRef ctx = NSGraphicsContext.currentContext.CGContext;
    if( ctx == nullptr )
        return;

    NSColor *const bg_color = m_Settings != nullptr ? m_Settings->BackgroundColor() : NSColor.blackColor;
    CGContextSetFillColorWithColor(ctx, bg_color.CGColor);
    CGContextFillRect(ctx, NSRectToCGRect(NSIntersectionRect(_dirtyRect, self.bounds)));

    if( m_Adapter == nullptr || !m_Adapter->IsValid() )
        return;

    const bool focused = self.window != nil && self.window.isKeyWindow && m_IsFirstResponder;
    const CursorSnapshot cursor = m_Adapter->CaptureCursor();
    [self updateBlinkSchedulingForCursor:cursor];
    const bool blink_visible = !cursor.blinking || m_BlinkScheduler.Visible();
    const NSRect content_rect = [self terminalContentRectForBounds:self.bounds];
    const NSRect render_rect = [self terminalRenderRectForBounds:self.bounds respectHold:true];
    CGContextSaveGState(ctx);
    CGContextClipToRect(ctx, NSRectToCGRect(content_rect));
    m_Adapter->RenderToContext(ctx, NSRectToCGRect(render_rect), focused, blink_visible, true);
    CGContextRestoreGState(ctx);
}

#pragma mark - Keyboard & NSTextInputClient

- (void)keyDown:(NSEvent *)_event
{
    if( m_Adapter == nullptr || !m_Adapter->IsValid() ) {
        [super keyDown:_event];
        return;
    }

    const NSEventModifierFlags mods = _event.modifierFlags;
    if( (mods & NSEventModifierFlagCommand) != 0 ) {
        [super keyDown:_event];
        return;
    }

    m_InKeyDown = true;
    m_KeyDownHadMarkedText = m_Adapter->HasMarkedText();
    m_KeyDownHandledByTextInput = false;
    m_KeyDownInsertedText.clear();

    [self interpretKeyEvents:@[_event]];

    const bool handled_by_ime = m_KeyDownHandledByTextInput || m_Adapter->HasMarkedText();
    std::string inserted_utf8 = std::move(m_KeyDownInsertedText);
    m_KeyDownInsertedText.clear();
    m_InKeyDown = false;

    if( handled_by_ime ) {
        [self syncDisplayAfterStateChange];
        return;
    }

    if( m_Adapter->HasSelection() )
        m_Adapter->ClearSelection();

    uint32_t unshifted_cp = FirstCodepointFromNSString([_event charactersByApplyingModifiers:0]);
    if( IsFunctionKeyPrivateUse(unshifted_cp) )
        unshifted_cp = 0;

    std::string key_utf8 = IsPrintableUTF8(inserted_utf8) ? inserted_utf8 : std::string{};
    NSEventModifierFlags consumed_mods = 0;
    if( !key_utf8.empty() ) {
        if( (mods & NSEventModifierFlagShift) != 0 )
            consumed_mods |= NSEventModifierFlagShift;
        if( (mods & NSEventModifierFlagOption) != 0 )
            consumed_mods |= NSEventModifierFlagOption;
    }

    const KeyInput input = {
        .action = GHOSTTY_KEY_ACTION_PRESS,
        .mac_key_code = _event.keyCode,
        .modifier_flags = mods,
        .consumed_modifier_flags = consumed_mods,
        .utf8 = key_utf8,
        .unshifted_codepoint = unshifted_cp,
    };

    if( !m_Adapter->EncodeKeyEvent(input, GHOSTTY_OPTION_AS_ALT_FALSE) && !key_utf8.empty() )
        m_Adapter->CommitText(key_utf8);

    [self syncDisplayAfterStateChange];
}

- (void)insertText:(id)_string replacementRange:(NSRange) [[maybe_unused]] _replacementRange
{
    if( m_Adapter == nullptr )
        return;
    NSString *const plain = PlainStringFromTextInput(_string);
    if( plain == nil || plain.length == 0 )
        return;
    const char *const utf8_cstr = plain.UTF8String;
    if( utf8_cstr == nullptr )
        return;
    const std::string_view utf8(utf8_cstr);
    if( utf8.empty() )
        return;

    if( !m_InKeyDown || m_KeyDownHadMarkedText || m_Adapter->HasMarkedText() ) {
        if( m_Adapter->HasSelection() )
            m_Adapter->ClearSelection();
        m_Adapter->CommitText(utf8);
        m_KeyDownHandledByTextInput = true;
        [self syncDisplayAfterStateChange];
        return;
    }

    m_KeyDownInsertedText.assign(utf8);
}

- (void)doCommandBySelector:(SEL) [[maybe_unused]] _selector
{
    // Intentionally empty so keyDown: encodes navigation/control keys directly via libghostty-vt.
}

- (void)setMarkedText:(id)_string
        selectedRange:(NSRange)_selectedRange
     replacementRange:(NSRange) [[maybe_unused]] _replacementRange
{
    if( m_Adapter == nullptr )
        return;
    NSString *const plain = PlainStringFromTextInput(_string);
    if( plain == nil || plain.length == 0 ) {
        m_Adapter->UnmarkText();
    }
    else if( const char *const utf8_cstr = plain.UTF8String; utf8_cstr != nullptr ) {
        m_Adapter->SetMarkedText(utf8_cstr, _selectedRange);
    }
    m_KeyDownHandledByTextInput = true;
    [self syncDisplayAfterStateChange];
}

- (void)unmarkText
{
    if( m_Adapter == nullptr )
        return;
    m_Adapter->UnmarkText();
    if( m_InKeyDown )
        m_KeyDownHandledByTextInput = true;
    [self syncDisplayAfterStateChange];
}

- (NSRange)selectedRange
{
    return NSMakeRange(NSNotFound, 0);
}

- (NSRange)markedRange
{
    if( m_Adapter == nullptr || !m_Adapter->HasMarkedText() )
        return NSMakeRange(NSNotFound, 0);
    const std::string marked = m_Adapter->MarkedText();
    NSString *const ns = [[NSString alloc] initWithBytes:marked.data()
                                                  length:marked.size()
                                                encoding:NSUTF8StringEncoding];
    return ns != nil ? NSMakeRange(0, ns.length) : NSMakeRange(NSNotFound, 0);
}

- (BOOL)hasMarkedText
{
    return m_Adapter != nullptr && m_Adapter->HasMarkedText();
}

- (nullable NSAttributedString *)attributedSubstringForProposedRange:(NSRange) [[maybe_unused]] _range
                                                         actualRange:(nullable NSRangePointer)
                                                                         [[maybe_unused]] _actualRange
{
    return nil;
}

- (NSArray<NSAttributedStringKey> *)validAttributesForMarkedText
{
    return @[];
}

- (NSRect)firstRectForCharacterRange:(NSRange) [[maybe_unused]] _range
                         actualRange:(nullable NSRangePointer) [[maybe_unused]] _actualRange
{
    if( m_Adapter == nullptr || self.window == nil )
        return NSZeroRect;
    const NSRect render_rect = [self terminalRenderRectForBounds:self.bounds respectHold:false];
    const CGRect view_rect = m_Adapter->MarkedTextRect(CGPointMake(render_rect.origin.x, render_rect.origin.y));
    const NSRect win_rect = [self convertRect:NSRectFromCGRect(view_rect) toView:nil];
    return [self.window convertRectToScreen:win_rect];
}

- (NSUInteger)characterIndexForPoint:(NSPoint) [[maybe_unused]] _point
{
    return NSNotFound;
}

#pragma mark - Scrolling & Mouse

- (CGPoint)contentPointForEvent:(NSEvent *)_event
{
    const NSPoint local = [self convertPoint:_event.locationInWindow fromView:nil];
    const NSRect render_rect = [self terminalRenderRectForBounds:self.bounds respectHold:false];
    const double x = std::clamp(local.x - render_rect.origin.x, 0.0, std::max(0.0, render_rect.size.width));
    const double y = std::clamp(local.y - render_rect.origin.y, 0.0, std::max(0.0, render_rect.size.height));
    return CGPointMake(x, y);
}

- (std::pair<uint16_t, uint32_t>)viewportCellForContentPoint:(CGPoint)_pt
{
    const int max_col = std::max(0, self.cols - 1);
    const int max_row = std::max(0, self.rows - 1);
    const int col = std::clamp(static_cast<int>(std::floor(_pt.x / m_CharWidth)), 0, max_col);
    const int row = std::clamp(static_cast<int>(std::floor(_pt.y / m_CharHeight)), 0, max_row);
    return {static_cast<uint16_t>(col), static_cast<uint32_t>(row)};
}

- (bool)shouldForwardMouseToTerminalForEvent:(NSEvent *)_event
{
    if( m_Adapter == nullptr || !m_Adapter->IsMouseTrackingEnabled() )
        return false;
    // Holding Option temporarily bypasses terminal mouse reporting for local text selection.
    return (_event.modifierFlags & NSEventModifierFlagOption) == 0;
}

- (void)scrollWheel:(NSEvent *)_event
{
    if( m_Adapter == nullptr || !m_Adapter->IsValid() )
        return;

    if( _event.phase == NSEventPhaseBegan || _event.phase == NSEventPhaseMayBegin )
        m_ScrollPixelAccumulator = 0.0;

    int delta_rows = 0;
    if( _event.hasPreciseScrollingDeltas ) {
        m_ScrollPixelAccumulator += _event.scrollingDeltaY;
        const double step_pt = std::max(1.0, m_CharHeight);
        const int rows_up = static_cast<int>(std::trunc(m_ScrollPixelAccumulator / step_pt));
        if( rows_up != 0 ) {
            m_ScrollPixelAccumulator -= static_cast<double>(rows_up) * step_pt;
            delta_rows = -rows_up;
        }
    }
    else {
        const double dy = _event.scrollingDeltaY;
        if( dy != 0.0 ) {
            int lines = static_cast<int>(std::lround(dy));
            if( lines == 0 )
                lines = dy > 0.0 ? 1 : -1;
            delta_rows = -lines;
        }
    }

    if( delta_rows == 0 )
        return;

    const CGPoint content_pt = [self contentPointForEvent:_event];
    m_Adapter->HandleScrollWheel(delta_rows, content_pt);
    [self syncDisplayAfterStateChange];
}

- (void)mouseDown:(NSEvent *)_event
{
    if( self.window != nil && self.window.firstResponder != self )
        [self.window makeFirstResponder:self];
    if( m_Adapter == nullptr )
        return;

    m_PressedMouseButtonsMask |= (1u << 0u);
    const CGPoint content_pt = [self contentPointForEvent:_event];
    if( [self shouldForwardMouseToTerminalForEvent:_event] ) {
        m_IsDraggingSelection = false;
        m_ForwardedMouseButtonsMask |= (1u << 0u);
        m_Adapter->HandleMouseEvent(GHOSTTY_MOUSE_ACTION_PRESS,
                                    GHOSTTY_MOUSE_BUTTON_LEFT,
                                    GhosttyVTAdapter::GhosttyModsFromNSEventFlags(_event.modifierFlags),
                                    content_pt,
                                    m_PressedMouseButtonsMask != 0);
        return;
    }

    const auto [col, row] = [self viewportCellForContentPoint:content_pt];
    const NSInteger clicks = _event.clickCount;
    if( clicks >= 3 ) {
        m_IsDraggingSelection = false;
        m_Adapter->SelectLineAtViewport(row);
    }
    else if( clicks == 2 ) {
        m_IsDraggingSelection = false;
        m_Adapter->SelectWordAtViewport(col, row);
    }
    else {
        m_Adapter->ClearSelection();
        const GhosttyTerminalScrollbar sb = m_Adapter->Scrollbar();
        m_IsDraggingSelection = true;
        m_DragMoved = false;
        m_DragAnchorRow = sb.offset + static_cast<size_t>(row);
        m_DragAnchorCol = col;
    }
    [self syncDisplayAfterStateChange];
}

- (void)mouseDragged:(NSEvent *)_event
{
    if( m_Adapter == nullptr )
        return;

    const CGPoint content_pt = [self contentPointForEvent:_event];
    if( !m_IsDraggingSelection && (m_ForwardedMouseButtonsMask & (1u << 0u)) != 0 ) {
        m_Adapter->HandleMouseEvent(GHOSTTY_MOUSE_ACTION_MOTION,
                                    GHOSTTY_MOUSE_BUTTON_LEFT,
                                    GhosttyVTAdapter::GhosttyModsFromNSEventFlags(_event.modifierFlags),
                                    content_pt,
                                    m_PressedMouseButtonsMask != 0);
        return;
    }

    if( m_IsDraggingSelection ) {
        const auto [col, row] = [self viewportCellForContentPoint:content_pt];
        const GhosttyTerminalScrollbar sb = m_Adapter->Scrollbar();
        const size_t active_row = sb.offset + static_cast<size_t>(row);
        if( m_DragMoved || active_row != m_DragAnchorRow || col != m_DragAnchorCol ) {
            m_DragMoved = true;
            m_Adapter->SetDragSelection(m_DragAnchorRow, m_DragAnchorCol, active_row, col);
            [self syncDisplayAfterStateChange];
        }
    }
}

- (void)mouseUp:(NSEvent *)_event
{
    m_PressedMouseButtonsMask &= ~(1u << 0u);
    if( m_Adapter == nullptr )
        return;

    if( m_IsDraggingSelection ) {
        m_IsDraggingSelection = false;
        return;
    }

    // Release exactly the buttons whose press was reported, whatever Option is doing now.
    if( (m_ForwardedMouseButtonsMask & (1u << 0u)) != 0 ) {
        m_ForwardedMouseButtonsMask &= ~(1u << 0u);
        m_Adapter->HandleMouseEvent(GHOSTTY_MOUSE_ACTION_RELEASE,
                                    GHOSTTY_MOUSE_BUTTON_LEFT,
                                    GhosttyVTAdapter::GhosttyModsFromNSEventFlags(_event.modifierFlags),
                                    [self contentPointForEvent:_event],
                                    m_PressedMouseButtonsMask != 0);
    }
}

- (void)rightMouseDown:(NSEvent *)_event
{
    if( m_Adapter == nullptr )
        return;
    m_PressedMouseButtonsMask |= (1u << 1u);
    if( [self shouldForwardMouseToTerminalForEvent:_event] ) {
        m_ForwardedMouseButtonsMask |= (1u << 1u);
        m_Adapter->HandleMouseEvent(GHOSTTY_MOUSE_ACTION_PRESS,
                                    GHOSTTY_MOUSE_BUTTON_RIGHT,
                                    GhosttyVTAdapter::GhosttyModsFromNSEventFlags(_event.modifierFlags),
                                    [self contentPointForEvent:_event],
                                    m_PressedMouseButtonsMask != 0);
    }
    else {
        [super rightMouseDown:_event];
    }
}

- (void)rightMouseDragged:(NSEvent *)_event
{
    if( m_Adapter == nullptr )
        return;
    if( (m_ForwardedMouseButtonsMask & (1u << 1u)) != 0 ) {
        m_Adapter->HandleMouseEvent(GHOSTTY_MOUSE_ACTION_MOTION,
                                    GHOSTTY_MOUSE_BUTTON_RIGHT,
                                    GhosttyVTAdapter::GhosttyModsFromNSEventFlags(_event.modifierFlags),
                                    [self contentPointForEvent:_event],
                                    m_PressedMouseButtonsMask != 0);
    }
}

- (void)rightMouseUp:(NSEvent *)_event
{
    m_PressedMouseButtonsMask &= ~(1u << 1u);
    if( m_Adapter == nullptr )
        return;
    // Release exactly the buttons whose press was reported, whatever Option is doing now.
    if( (m_ForwardedMouseButtonsMask & (1u << 1u)) != 0 ) {
        m_ForwardedMouseButtonsMask &= ~(1u << 1u);
        m_Adapter->HandleMouseEvent(GHOSTTY_MOUSE_ACTION_RELEASE,
                                    GHOSTTY_MOUSE_BUTTON_RIGHT,
                                    GhosttyVTAdapter::GhosttyModsFromNSEventFlags(_event.modifierFlags),
                                    [self contentPointForEvent:_event],
                                    m_PressedMouseButtonsMask != 0);
    }
}

- (void)otherMouseDown:(NSEvent *)_event
{
    if( m_Adapter == nullptr )
        return;
    m_PressedMouseButtonsMask |= (1u << 2u);
    if( [self shouldForwardMouseToTerminalForEvent:_event] ) {
        m_ForwardedMouseButtonsMask |= (1u << 2u);
        m_Adapter->HandleMouseEvent(GHOSTTY_MOUSE_ACTION_PRESS,
                                    GHOSTTY_MOUSE_BUTTON_MIDDLE,
                                    GhosttyVTAdapter::GhosttyModsFromNSEventFlags(_event.modifierFlags),
                                    [self contentPointForEvent:_event],
                                    m_PressedMouseButtonsMask != 0);
    }
}

- (void)otherMouseDragged:(NSEvent *)_event
{
    if( m_Adapter == nullptr )
        return;
    if( (m_ForwardedMouseButtonsMask & (1u << 2u)) != 0 ) {
        m_Adapter->HandleMouseEvent(GHOSTTY_MOUSE_ACTION_MOTION,
                                    GHOSTTY_MOUSE_BUTTON_MIDDLE,
                                    GhosttyVTAdapter::GhosttyModsFromNSEventFlags(_event.modifierFlags),
                                    [self contentPointForEvent:_event],
                                    m_PressedMouseButtonsMask != 0);
    }
}

- (void)otherMouseUp:(NSEvent *)_event
{
    m_PressedMouseButtonsMask &= ~(1u << 2u);
    if( m_Adapter == nullptr )
        return;
    // Release exactly the buttons whose press was reported, whatever Option is doing now.
    if( (m_ForwardedMouseButtonsMask & (1u << 2u)) != 0 ) {
        m_ForwardedMouseButtonsMask &= ~(1u << 2u);
        m_Adapter->HandleMouseEvent(GHOSTTY_MOUSE_ACTION_RELEASE,
                                    GHOSTTY_MOUSE_BUTTON_MIDDLE,
                                    GhosttyVTAdapter::GhosttyModsFromNSEventFlags(_event.modifierFlags),
                                    [self contentPointForEvent:_event],
                                    m_PressedMouseButtonsMask != 0);
    }
}

- (void)mouseMoved:(NSEvent *)_event
{
    if( m_Adapter == nullptr )
        return;
    if( [self shouldForwardMouseToTerminalForEvent:_event] ) {
        m_Adapter->HandleMouseEvent(GHOSTTY_MOUSE_ACTION_MOTION,
                                    std::nullopt,
                                    GhosttyVTAdapter::GhosttyModsFromNSEventFlags(_event.modifierFlags),
                                    [self contentPointForEvent:_event],
                                    m_PressedMouseButtonsMask != 0);
    }
}

#pragma mark - Edit Menu Actions

- (void)copy:(id) [[maybe_unused]] _sender
{
    if( m_Adapter == nullptr )
        return;
    const auto selected = m_Adapter->SelectedText();
    if( !selected.has_value() || selected->empty() )
        return;
    NSString *const text = [[NSString alloc] initWithBytes:selected->data()
                                                    length:selected->size()
                                                  encoding:NSUTF8StringEncoding];
    if( text == nil )
        return;
    NSPasteboard *const pasteboard = NSPasteboard.generalPasteboard;
    [pasteboard clearContents];
    [pasteboard setString:text forType:NSPasteboardTypeString];
}

- (IBAction)paste:(id) [[maybe_unused]] _sender
{
    if( m_Adapter == nullptr )
        return;
    NSPasteboard *const pasteboard = NSPasteboard.generalPasteboard;
    NSString *const best_type = [pasteboard availableTypeFromArray:@[NSPasteboardTypeString]];
    if( best_type == nil )
        return;
    NSString *const text = [pasteboard stringForType:NSPasteboardTypeString];
    if( text == nil )
        return;
    if( const char *const utf8 = text.UTF8String; utf8 != nullptr ) {
        if( m_Adapter->HasSelection() )
            m_Adapter->ClearSelection();
        m_Adapter->Paste(utf8, true);
        [self syncDisplayAfterStateChange];
    }
}

- (void)selectAll:(id) [[maybe_unused]] _sender
{
    if( m_Adapter == nullptr )
        return;
    m_Adapter->SelectAll();
    [self syncDisplayAfterStateChange];
}

- (void)deselectAll:(id) [[maybe_unused]] _sender
{
    if( m_Adapter == nullptr )
        return;
    m_Adapter->ClearSelection();
    [self syncDisplayAfterStateChange];
}

- (BOOL)validateMenuItem:(NSMenuItem *)_item
{
    const SEL action = _item.action;
    if( action == @selector(copy:) || action == @selector(deselectAll:) )
        return m_Adapter != nullptr && m_Adapter->HasSelection();
    if( action == @selector(paste:) )
        return [NSPasteboard.generalPasteboard availableTypeFromArray:@[NSPasteboardTypeString]] != nil;
    if( action == @selector(selectAll:) )
        return m_Adapter != nullptr;
    return YES;
}

@end

#endif // defined(DAS_ENABLE_GHOSTTY) && DAS_ENABLE_GHOSTTY
