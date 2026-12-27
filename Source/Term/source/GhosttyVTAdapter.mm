// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "GhosttyVTAdapter.h"

#if defined(DAS_ENABLE_GHOSTTY) && DAS_ENABLE_GHOSTTY

#include <Carbon/Carbon.h>
#include <CoreText/CoreText.h>
#include <IOKit/hidsystem/IOLLEvent.h>

#include <algorithm>
#include <cmath>
#include <utility>
#include <vector>

namespace nc::term::ghostty {

namespace {

constexpr GhosttyStyleFlags kStyleBold = 1u << 0u;
constexpr GhosttyStyleFlags kStyleItalic = 1u << 1u;
constexpr GhosttyStyleFlags kStyleFaint = 1u << 2u;
constexpr GhosttyStyleFlags kStyleInverse = 1u << 4u;
constexpr GhosttyStyleFlags kStyleInvisible = 1u << 5u;
constexpr GhosttyStyleFlags kStyleStrikethrough = 1u << 6u;
constexpr GhosttyStyleFlags kStyleUnderlineMask = 0x7u << 8u;

constexpr double kFaintAlpha = 0.6;
constexpr std::string_view kMimeTextPlain = "text/plain";

struct PendingFeedEvents {
    std::vector<std::string> terminal_replies;
    size_t bell_count = 0;
    std::optional<std::string> title;
    std::optional<bool> render_hold;
};

struct PasteSliceContext {
    std::string_view utf8;
};

bool PasteMimeReader(void *_userdata, GhosttyString _mime, GhosttyWriter _writer)
{
    if( _userdata == nullptr || _writer.write == nullptr )
        return false;
    const auto *ctx = static_cast<const PasteSliceContext *>(_userdata);
    const std::string_view mime(reinterpret_cast<const char *>(_mime.ptr), _mime.len);
    if( mime != kMimeTextPlain )
        return false;
    if( ctx->utf8.empty() )
        return true;
    return _writer.write(_writer.userdata, reinterpret_cast<const uint8_t *>(ctx->utf8.data()), ctx->utf8.size());
}

CGColorRef CreateCGColor(GhosttyColorRgb _rgb, double _alpha = 1.0)
{
    static CGColorSpaceRef srgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    const CGFloat components[4] = {
        static_cast<CGFloat>(_rgb.r) / 255.0,
        static_cast<CGFloat>(_rgb.g) / 255.0,
        static_cast<CGFloat>(_rgb.b) / 255.0,
        _alpha,
    };
    return CGColorCreate(srgb, components);
}

bool ColorsEqual(GhosttyColorRgb _a, GhosttyColorRgb _b) noexcept
{
    return _a.r == _b.r && _a.g == _b.g && _a.b == _b.b;
}

uint32_t PixelDimension(double _pt, double _scale) noexcept
{
    const double scaled = std::max(1.0, std::round(_pt * std::max(_scale, 1.0)));
    return static_cast<uint32_t>(scaled);
}

// Maps a point in the terminal's content area to the mouse encoder's pixel grid. The encoder works with whole-pixel
// cells, so scale by cell rather than by the backing factor: with 7.8 pt cells at 2x, cells are 16 px wide for the
// encoder, and a plain 2x scale would drift by a column every 20 cells.
GhosttyMousePosition EncoderMousePosition(CGPoint _point_pt,
                                          double _cell_width_pt,
                                          double _cell_height_pt,
                                          const GhosttyMouseEncoderSize &_size) noexcept
{
    const double scale_x = static_cast<double>(_size.cell_width) / std::max(1.0, _cell_width_pt);
    const double scale_y = static_cast<double>(_size.cell_height) / std::max(1.0, _cell_height_pt);
    const double max_x = _size.screen_width > 0 ? static_cast<double>(_size.screen_width - 1) : 0.0;
    const double max_y = _size.screen_height > 0 ? static_cast<double>(_size.screen_height - 1) : 0.0;
    return GhosttyMousePosition{.x = static_cast<float>(std::clamp(_point_pt.x * scale_x, 0.0, max_x)),
                                .y = static_cast<float>(std::clamp(_point_pt.y * scale_y, 0.0, max_y))};
}

std::pair<GhosttyCursorStyle, bool> MapCursorMode(nc::term::CursorMode _mode) noexcept
{
    switch( _mode ) {
        case nc::term::CursorMode::BlinkingBlock:
            return {GHOSTTY_CURSOR_STYLE_BLOCK, true};
        case nc::term::CursorMode::BlinkingUnderline:
            return {GHOSTTY_CURSOR_STYLE_UNDERLINE, true};
        case nc::term::CursorMode::BlinkingBar:
            return {GHOSTTY_CURSOR_STYLE_BAR, true};
        case nc::term::CursorMode::SteadyBlock:
            return {GHOSTTY_CURSOR_STYLE_BLOCK, false};
        case nc::term::CursorMode::SteadyUnderline:
            return {GHOSTTY_CURSOR_STYLE_UNDERLINE, false};
        case nc::term::CursorMode::SteadyBar:
            return {GHOSTTY_CURSOR_STYLE_BAR, false};
        default:
            return {GHOSTTY_CURSOR_STYLE_BLOCK, true};
    }
}

} // namespace

// Thread-local capture pointer used only while FeedOutput/Resize holds m_Mutex so libghostty-vt
// callbacks can record events without invoking external callbacks under lock.
static thread_local PendingFeedEvents *g_ActiveFeedEvents = nullptr;

GhosttyVTAdapter::GhosttyVTAdapter(uint16_t _cols,
                                   uint16_t _rows,
                                   double _cell_width_pt,
                                   double _cell_height_pt,
                                   double _backing_scale)
    : m_Cols(std::max<uint16_t>(1, _cols)), m_Rows(std::max<uint16_t>(1, _rows)),
      m_CellWidthPt(std::max(1.0, _cell_width_pt)), m_CellHeightPt(std::max(1.0, _cell_height_pt)),
      m_BackingScale(std::max(1.0, _backing_scale))
{
    if( ghostty_terminal_new(nullptr, &m_Terminal, m_Cols, m_Rows) != GHOSTTY_SUCCESS ||
        ghostty_render_state_new(nullptr, &m_RenderState) != GHOSTTY_SUCCESS ||
        ghostty_render_state_row_iterator_new(nullptr, &m_RowIterator) != GHOSTTY_SUCCESS ||
        ghostty_render_state_row_cells_new(nullptr, &m_RowCells) != GHOSTTY_SUCCESS ||
        ghostty_key_encoder_new(nullptr, &m_KeyEncoder) != GHOSTTY_SUCCESS ||
        ghostty_key_event_new(nullptr, &m_KeyEvent) != GHOSTTY_SUCCESS ||
        ghostty_mouse_encoder_new(nullptr, &m_MouseEncoder) != GHOSTTY_SUCCESS ||
        ghostty_mouse_event_new(nullptr, &m_MouseEvent) != GHOSTTY_SUCCESS ) {
        ghostty_mouse_event_free(m_MouseEvent);
        ghostty_mouse_encoder_free(m_MouseEncoder);
        ghostty_key_event_free(m_KeyEvent);
        ghostty_key_encoder_free(m_KeyEncoder);
        ghostty_render_state_row_cells_free(m_RowCells);
        ghostty_render_state_row_iterator_free(m_RowIterator);
        ghostty_render_state_free(m_RenderState);
        ghostty_terminal_free(m_Terminal);
        m_MouseEvent = nullptr;
        m_MouseEncoder = nullptr;
        m_KeyEvent = nullptr;
        m_KeyEncoder = nullptr;
        m_RowCells = nullptr;
        m_RowIterator = nullptr;
        m_RenderState = nullptr;
        m_Terminal = nullptr;
        return;
    }

    ghostty_terminal_get(m_Terminal, GHOSTTY_TERMINAL_DATA_COLOR_PALETTE_DEFAULT, m_DefaultPalette.data());

    // Match Ghostty defaults for modern grapheme clusters (DEC 2027) and alternate-screen scroll (DEC 1007).
    GhosttyTerminalModeConfig grapheme_mode = {.mode = GHOSTTY_MODE_GRAPHEME_CLUSTER, .value = true};
    ghostty_terminal_set(m_Terminal, GHOSTTY_TERMINAL_OPT_MODE_DEFAULT, &grapheme_mode);

    GhosttyTerminalModeConfig alt_scroll_mode = {.mode = GHOSTTY_MODE_MOUSE_ALTERNATE_SCROLL, .value = true};
    ghostty_terminal_set(m_Terminal, GHOSTTY_TERMINAL_OPT_MODE_DEFAULT, &alt_scroll_mode);

    size_t scrollback_bytes = 10'000'000;
    ghostty_terminal_set(m_Terminal, GHOSTTY_TERMINAL_OPT_SCROLLBACK_MAX_BYTES, &scrollback_bytes);

    bool pull_scrollback = true;
    ghostty_terminal_set(m_Terminal, GHOSTTY_TERMINAL_OPT_RESIZE_PULL_SCROLLBACK, &pull_scrollback);

    ghostty_terminal_set(m_Terminal, GHOSTTY_TERMINAL_OPT_USERDATA, this);
    ghostty_terminal_set(
        m_Terminal, GHOSTTY_TERMINAL_OPT_WRITE_PTY, reinterpret_cast<const void *>(OnWritePtyTrampoline));
    ghostty_terminal_set(m_Terminal, GHOSTTY_TERMINAL_OPT_BELL, reinterpret_cast<const void *>(OnBellTrampoline));
    ghostty_terminal_set(
        m_Terminal, GHOSTTY_TERMINAL_OPT_TITLE_CHANGED, reinterpret_cast<const void *>(OnTitleChangedTrampoline));
    ghostty_terminal_set(
        m_Terminal, GHOSTTY_TERMINAL_OPT_RENDER_HOLD, reinterpret_cast<const void *>(OnRenderHoldTrampoline));
    ghostty_terminal_set(m_Terminal, GHOSTTY_TERMINAL_OPT_SIZE, reinterpret_cast<const void *>(OnSizeTrampoline));

    bool track_last_cell = true;
    ghostty_mouse_encoder_set(m_MouseEncoder, GHOSTTY_MOUSE_ENCODER_OPT_TRACK_LAST_CELL, &track_last_cell);

    ghostty_terminal_resize(m_Terminal,
                            m_Cols,
                            m_Rows,
                            PixelDimension(m_CellWidthPt, m_BackingScale),
                            PixelDimension(m_CellHeightPt, m_BackingScale));

    m_Font = [NSFont monospacedSystemFontOfSize:13.0 weight:NSFontWeightRegular];
    RebuildStyledFonts();
}

GhosttyVTAdapter::~GhosttyVTAdapter()
{
    const std::lock_guard render_lock(m_RenderMutex);
    const std::lock_guard lock(m_Mutex);
    ghostty_mouse_event_free(m_MouseEvent);
    ghostty_mouse_encoder_free(m_MouseEncoder);
    ghostty_key_event_free(m_KeyEvent);
    ghostty_key_encoder_free(m_KeyEncoder);
    ghostty_render_state_row_cells_free(m_RowCells);
    ghostty_render_state_row_iterator_free(m_RowIterator);
    ghostty_render_state_free(m_RenderState);
    ghostty_terminal_free(m_Terminal);
}

bool GhosttyVTAdapter::IsValid() const noexcept
{
    return m_Terminal != nullptr;
}

void GhosttyVTAdapter::SetCallbacks(AdapterCallbacks _callbacks)
{
    const std::lock_guard lock(m_Mutex);
    m_Callbacks = std::move(_callbacks);
}

GhosttyColorRgb GhosttyVTAdapter::ColorFromNSColor(NSColor *_color)
{
    if( _color == nil )
        return {.r = 0, .g = 0, .b = 0};

    NSColor *rgb = [_color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    if( rgb == nil )
        rgb = [_color colorUsingColorSpace:NSColorSpace.deviceRGBColorSpace];
    if( rgb == nil )
        return {.r = 0, .g = 0, .b = 0};

    CGFloat r = 0.0;
    CGFloat g = 0.0;
    CGFloat b = 0.0;
    CGFloat a = 1.0;
    [rgb getRed:&r green:&g blue:&b alpha:&a];
    const auto to_byte = [](CGFloat _c) -> uint8_t {
        const double clamped = std::clamp(_c, 0.0, 1.0);
        return static_cast<uint8_t>(std::lround(clamped * 255.0));
    };
    return {.r = to_byte(r), .g = to_byte(g), .b = to_byte(b)};
}

void GhosttyVTAdapter::ApplySettings(const nc::term::Settings &_settings)
{
    const std::lock_guard lock(m_Mutex);
    if( m_Terminal == nullptr )
        return;

    GhosttyColorRgb fg = ColorFromNSColor(_settings.ForegroundColor());
    GhosttyColorRgb bg = ColorFromNSColor(_settings.BackgroundColor());
    GhosttyColorRgb cursor = ColorFromNSColor(_settings.CursorColor());
    m_DefaultFg = fg;
    m_BoldFg = ColorFromNSColor(_settings.BoldForegroundColor());
    m_UseBoldFgOverride = !ColorsEqual(m_BoldFg, m_DefaultFg);
    m_SelectionColor = ColorFromNSColor(_settings.SelectionColor());

    std::array<GhosttyColorRgb, 256> palette = m_DefaultPalette;
    palette[0] = ColorFromNSColor(_settings.AnsiColor0());
    palette[1] = ColorFromNSColor(_settings.AnsiColor1());
    palette[2] = ColorFromNSColor(_settings.AnsiColor2());
    palette[3] = ColorFromNSColor(_settings.AnsiColor3());
    palette[4] = ColorFromNSColor(_settings.AnsiColor4());
    palette[5] = ColorFromNSColor(_settings.AnsiColor5());
    palette[6] = ColorFromNSColor(_settings.AnsiColor6());
    palette[7] = ColorFromNSColor(_settings.AnsiColor7());
    palette[8] = ColorFromNSColor(_settings.AnsiColor8());
    palette[9] = ColorFromNSColor(_settings.AnsiColor9());
    palette[10] = ColorFromNSColor(_settings.AnsiColorA());
    palette[11] = ColorFromNSColor(_settings.AnsiColorB());
    palette[12] = ColorFromNSColor(_settings.AnsiColorC());
    palette[13] = ColorFromNSColor(_settings.AnsiColorD());
    palette[14] = ColorFromNSColor(_settings.AnsiColorE());
    palette[15] = ColorFromNSColor(_settings.AnsiColorF());

    ghostty_terminal_set(m_Terminal, GHOSTTY_TERMINAL_OPT_COLOR_FOREGROUND, &fg);
    ghostty_terminal_set(m_Terminal, GHOSTTY_TERMINAL_OPT_COLOR_BACKGROUND, &bg);
    ghostty_terminal_set(m_Terminal, GHOSTTY_TERMINAL_OPT_COLOR_CURSOR, &cursor);
    ghostty_terminal_set(m_Terminal, GHOSTTY_TERMINAL_OPT_COLOR_PALETTE, palette.data());

    const auto [cursor_style, cursor_blink] = MapCursorMode(_settings.CursorMode());
    ghostty_terminal_set(m_Terminal, GHOSTTY_TERMINAL_OPT_DEFAULT_CURSOR_STYLE, &cursor_style);
    ghostty_terminal_set(m_Terminal, GHOSTTY_TERMINAL_OPT_DEFAULT_CURSOR_BLINK, &cursor_blink);

    if( NSFont *const font = _settings.Font(); font != nil ) {
        m_Font = font;
        RebuildStyledFonts();
    }
}

void GhosttyVTAdapter::ApplyCursorMode(nc::term::CursorMode _mode)
{
    const std::lock_guard lock(m_Mutex);
    if( m_Terminal == nullptr )
        return;

    const auto [cursor_style, cursor_blink] = MapCursorMode(_mode);
    ghostty_terminal_set(m_Terminal, GHOSTTY_TERMINAL_OPT_DEFAULT_CURSOR_STYLE, &cursor_style);
    ghostty_terminal_set(m_Terminal, GHOSTTY_TERMINAL_OPT_DEFAULT_CURSOR_BLINK, &cursor_blink);
}

void GhosttyVTAdapter::SetFont(NSFont *_font)
{
    if( _font == nil )
        return;
    const std::lock_guard lock(m_Mutex);
    m_Font = _font;
    RebuildStyledFonts();
}

void GhosttyVTAdapter::SetScrollbackMaxBytes(size_t _max_bytes)
{
    const std::lock_guard lock(m_Mutex);
    if( m_Terminal == nullptr )
        return;
    ghostty_terminal_set(m_Terminal, GHOSTTY_TERMINAL_OPT_SCROLLBACK_MAX_BYTES, &_max_bytes);
}

void GhosttyVTAdapter::SetResizePullScrollback(bool _pull)
{
    const std::lock_guard lock(m_Mutex);
    if( m_Terminal == nullptr )
        return;
    ghostty_terminal_set(m_Terminal, GHOSTTY_TERMINAL_OPT_RESIZE_PULL_SCROLLBACK, &_pull);
}

void GhosttyVTAdapter::FeedOutput(std::span<const std::byte> _bytes)
{
    if( _bytes.empty() )
        return;

    PendingFeedEvents events;
    AdapterCallbacks callbacks_copy;
    {
        const std::lock_guard lock(m_Mutex);
        if( m_Terminal == nullptr )
            return;
        g_ActiveFeedEvents = &events;
        ghostty_terminal_vt_write(m_Terminal, reinterpret_cast<const uint8_t *>(_bytes.data()), _bytes.size());
        g_ActiveFeedEvents = nullptr;
        callbacks_copy = m_Callbacks;
    }

    for( const auto &reply : events.terminal_replies ) {
        if( callbacks_copy.on_terminal_reply && !reply.empty() ) {
            callbacks_copy.on_terminal_reply({reinterpret_cast<const std::byte *>(reply.data()), reply.size()});
        }
    }
    for( size_t i = 0; i < events.bell_count; ++i ) {
        if( callbacks_copy.on_bell )
            callbacks_copy.on_bell();
    }
    if( events.title.has_value() && callbacks_copy.on_title_changed )
        callbacks_copy.on_title_changed(*events.title);
    if( events.render_hold.has_value() && callbacks_copy.on_render_hold_changed )
        callbacks_copy.on_render_hold_changed(*events.render_hold);
}

void GhosttyVTAdapter::FeedOutput(std::string_view _bytes)
{
    FeedOutput({reinterpret_cast<const std::byte *>(_bytes.data()), _bytes.size()});
}

bool GhosttyVTAdapter::Resize(uint16_t _cols,
                              uint16_t _rows,
                              double _cell_width_pt,
                              double _cell_height_pt,
                              double _backing_scale)
{
    PendingFeedEvents events;
    AdapterCallbacks callbacks_copy;
    bool ok = false;
    {
        const std::lock_guard lock(m_Mutex);
        if( m_Terminal == nullptr )
            return false;

        m_Cols = std::max<uint16_t>(1, _cols);
        m_Rows = std::max<uint16_t>(1, _rows);
        m_CellWidthPt = std::max(1.0, _cell_width_pt);
        m_CellHeightPt = std::max(1.0, _cell_height_pt);
        m_BackingScale = std::max(1.0, _backing_scale);

        g_ActiveFeedEvents = &events;
        ok = ghostty_terminal_resize(m_Terminal,
                                     m_Cols,
                                     m_Rows,
                                     PixelDimension(m_CellWidthPt, m_BackingScale),
                                     PixelDimension(m_CellHeightPt, m_BackingScale)) == GHOSTTY_SUCCESS;
        g_ActiveFeedEvents = nullptr;
        callbacks_copy = m_Callbacks;
    }

    for( const auto &reply : events.terminal_replies ) {
        if( callbacks_copy.on_terminal_reply && !reply.empty() ) {
            callbacks_copy.on_terminal_reply({reinterpret_cast<const std::byte *>(reply.data()), reply.size()});
        }
    }
    if( events.render_hold.has_value() && callbacks_copy.on_render_hold_changed )
        callbacks_copy.on_render_hold_changed(*events.render_hold);
    return ok;
}

uint16_t GhosttyVTAdapter::Cols() const
{
    const std::lock_guard lock(m_Mutex);
    uint16_t cols = m_Cols;
    if( m_Terminal != nullptr )
        ghostty_terminal_get(m_Terminal, GHOSTTY_TERMINAL_DATA_COLS, &cols);
    return cols;
}

uint16_t GhosttyVTAdapter::Rows() const
{
    const std::lock_guard lock(m_Mutex);
    uint16_t rows = m_Rows;
    if( m_Terminal != nullptr )
        ghostty_terminal_get(m_Terminal, GHOSTTY_TERMINAL_DATA_ROWS, &rows);
    return rows;
}

GhosttyTerminalScrollbar GhosttyVTAdapter::Scrollbar() const
{
    const std::lock_guard lock(m_Mutex);
    GhosttyTerminalScrollbar sb{};
    if( m_Terminal != nullptr )
        ghostty_terminal_get(m_Terminal, GHOSTTY_TERMINAL_DATA_SCROLLBAR, &sb);
    return sb;
}

bool GhosttyVTAdapter::IsAlternateScreen() const
{
    const std::lock_guard lock(m_Mutex);
    if( m_Terminal == nullptr )
        return false;
    GhosttyTerminalScreen screen = GHOSTTY_TERMINAL_SCREEN_PRIMARY;
    return ghostty_terminal_get(m_Terminal, GHOSTTY_TERMINAL_DATA_ACTIVE_SCREEN, &screen) == GHOSTTY_SUCCESS &&
           screen == GHOSTTY_TERMINAL_SCREEN_ALTERNATE;
}

bool GhosttyVTAdapter::IsViewportAtBottom() const
{
    const std::lock_guard lock(m_Mutex);
    if( m_Terminal == nullptr )
        return true;
    bool at_bottom = true;
    ghostty_terminal_get(m_Terminal, GHOSTTY_TERMINAL_DATA_VIEWPORT_ACTIVE, &at_bottom);
    return at_bottom;
}

bool GhosttyVTAdapter::IsModeEnabled(GhosttyMode _mode) const
{
    const std::lock_guard lock(m_Mutex);
    if( m_Terminal == nullptr )
        return false;
    GhosttyTerminalModeConfig cfg = {.mode = _mode, .value = false};
    return ghostty_terminal_get(m_Terminal, GHOSTTY_TERMINAL_DATA_MODE, &cfg) == GHOSTTY_SUCCESS && cfg.value;
}

bool GhosttyVTAdapter::IsMouseTrackingEnabled() const
{
    const std::lock_guard lock(m_Mutex);
    if( m_Terminal == nullptr )
        return false;
    bool tracking = false;
    return ghostty_terminal_get(m_Terminal, GHOSTTY_TERMINAL_DATA_MOUSE_TRACKING, &tracking) == GHOSTTY_SUCCESS &&
           tracking;
}

bool GhosttyVTAdapter::IsRenderHeld() const
{
    const std::lock_guard lock(m_Mutex);
    return m_RenderHeld;
}

std::string GhosttyVTAdapter::Title() const
{
    const std::lock_guard lock(m_Mutex);
    if( m_Terminal == nullptr )
        return {};
    GhosttyString title{};
    if( ghostty_terminal_get(m_Terminal, GHOSTTY_TERMINAL_DATA_TITLE, &title) != GHOSTTY_SUCCESS ||
        title.ptr == nullptr || title.len == 0 ) {
        return {};
    }
    return {reinterpret_cast<const char *>(title.ptr), title.len};
}

void GhosttyVTAdapter::ScrollTop()
{
    const std::lock_guard lock(m_Mutex);
    if( m_Terminal == nullptr )
        return;
    GhosttyTerminalScrollViewport req{};
    req.tag = GHOSTTY_TERMINAL_SCROLL_VIEWPORT_TOP;
    ghostty_terminal_scroll_viewport(m_Terminal, req);
}

void GhosttyVTAdapter::ScrollBottom()
{
    const std::lock_guard lock(m_Mutex);
    if( m_Terminal == nullptr )
        return;
    GhosttyTerminalScrollViewport req{};
    req.tag = GHOSTTY_TERMINAL_SCROLL_VIEWPORT_BOTTOM;
    ghostty_terminal_scroll_viewport(m_Terminal, req);
}

void GhosttyVTAdapter::ScrollDelta(intptr_t _rows)
{
    const std::lock_guard lock(m_Mutex);
    if( m_Terminal == nullptr || _rows == 0 )
        return;
    GhosttyTerminalScrollViewport req{};
    req.tag = GHOSTTY_TERMINAL_SCROLL_VIEWPORT_DELTA;
    req.value.delta = _rows;
    ghostty_terminal_scroll_viewport(m_Terminal, req);
}

void GhosttyVTAdapter::ScrollToRow(size_t _row)
{
    const std::lock_guard lock(m_Mutex);
    if( m_Terminal == nullptr )
        return;
    GhosttyTerminalScrollViewport req{};
    req.tag = GHOSTTY_TERMINAL_SCROLL_VIEWPORT_ROW;
    req.value.row = _row;
    ghostty_terminal_scroll_viewport(m_Terminal, req);
}

bool GhosttyVTAdapter::HandleScrollWheel(int _delta_rows, CGPoint _point_pt)
{
    if( _delta_rows == 0 )
        return false;

    std::string emitted;
    {
        const std::lock_guard lock(m_Mutex);
        if( m_Terminal == nullptr )
            return false;

        bool mouse_tracking = false;
        ghostty_terminal_get(m_Terminal, GHOSTTY_TERMINAL_DATA_MOUSE_TRACKING, &mouse_tracking);
        if( mouse_tracking ) {
            ghostty_mouse_encoder_set_from_terminal(m_MouseEncoder, m_Terminal);
            GhosttyMouseEncoderSize size{};
            ghostty_sized_init(&size, sizeof(size));
            size.cell_width = PixelDimension(m_CellWidthPt, m_BackingScale);
            size.cell_height = PixelDimension(m_CellHeightPt, m_BackingScale);
            size.screen_width = size.cell_width * static_cast<uint32_t>(m_Cols);
            size.screen_height = size.cell_height * static_cast<uint32_t>(m_Rows);
            ghostty_mouse_encoder_set(m_MouseEncoder, GHOSTTY_MOUSE_ENCODER_OPT_SIZE, &size);
            bool any_pressed = false;
            ghostty_mouse_encoder_set(m_MouseEncoder, GHOSTTY_MOUSE_ENCODER_OPT_ANY_BUTTON_PRESSED, &any_pressed);

            ghostty_mouse_event_set_action(m_MouseEvent, GHOSTTY_MOUSE_ACTION_PRESS);
            ghostty_mouse_event_set_button(m_MouseEvent,
                                           _delta_rows < 0 ? GHOSTTY_MOUSE_BUTTON_FOUR : GHOSTTY_MOUSE_BUTTON_FIVE);
            ghostty_mouse_event_set_mods(m_MouseEvent, 0);
            ghostty_mouse_event_set_position(m_MouseEvent,
                                             EncoderMousePosition(_point_pt, m_CellWidthPt, m_CellHeightPt, size));

            uint8_t buf[64];
            size_t written = 0;
            if( ghostty_mouse_encoder_encode(m_MouseEncoder, m_MouseEvent, buf, sizeof(buf), &written) ==
                    GHOSTTY_SUCCESS &&
                written > 0 ) {
                const int steps = std::abs(_delta_rows);
                emitted.reserve(written * static_cast<size_t>(steps));
                for( int i = 0; i < steps; ++i )
                    emitted.append(reinterpret_cast<const char *>(buf), written);
            }
        }
        else {
            GhosttyTerminalScreen screen = GHOSTTY_TERMINAL_SCREEN_PRIMARY;
            ghostty_terminal_get(m_Terminal, GHOSTTY_TERMINAL_DATA_ACTIVE_SCREEN, &screen);
            GhosttyTerminalModeConfig alt_scroll = {.mode = GHOSTTY_MODE_MOUSE_ALTERNATE_SCROLL, .value = false};
            ghostty_terminal_get(m_Terminal, GHOSTTY_TERMINAL_DATA_MODE, &alt_scroll);

            if( screen == GHOSTTY_TERMINAL_SCREEN_ALTERNATE && alt_scroll.value ) {
                GhosttyTerminalModeConfig app_cursor = {.mode = GHOSTTY_MODE_CURSOR_KEYS, .value = false};
                ghostty_terminal_get(m_Terminal, GHOSTTY_TERMINAL_DATA_MODE, &app_cursor);
                std::string_view key;
                if( _delta_rows < 0 )
                    key = app_cursor.value ? "\x1bOA" : "\x1b[A";
                else
                    key = app_cursor.value ? "\x1bOB" : "\x1b[B";
                const int steps = std::abs(_delta_rows);
                emitted.reserve(key.size() * static_cast<size_t>(steps));
                for( int i = 0; i < steps; ++i )
                    emitted.append(key);
            }
            else {
                GhosttyTerminalScrollViewport req{};
                req.tag = GHOSTTY_TERMINAL_SCROLL_VIEWPORT_DELTA;
                req.value.delta = _delta_rows;
                ghostty_terminal_scroll_viewport(m_Terminal, req);
                return false;
            }
        }
    }

    if( !emitted.empty() ) {
        EmitUserInputUnlocked(emitted);
        return true;
    }
    return false;
}

GhosttyKey GhosttyVTAdapter::GhosttyKeyFromMacKeyCode(uint16_t _mac_key_code) noexcept
{
    switch( _mac_key_code ) {
        case kVK_ANSI_A:
            return GHOSTTY_KEY_A;
        case kVK_ANSI_B:
            return GHOSTTY_KEY_B;
        case kVK_ANSI_C:
            return GHOSTTY_KEY_C;
        case kVK_ANSI_D:
            return GHOSTTY_KEY_D;
        case kVK_ANSI_E:
            return GHOSTTY_KEY_E;
        case kVK_ANSI_F:
            return GHOSTTY_KEY_F;
        case kVK_ANSI_G:
            return GHOSTTY_KEY_G;
        case kVK_ANSI_H:
            return GHOSTTY_KEY_H;
        case kVK_ANSI_I:
            return GHOSTTY_KEY_I;
        case kVK_ANSI_J:
            return GHOSTTY_KEY_J;
        case kVK_ANSI_K:
            return GHOSTTY_KEY_K;
        case kVK_ANSI_L:
            return GHOSTTY_KEY_L;
        case kVK_ANSI_M:
            return GHOSTTY_KEY_M;
        case kVK_ANSI_N:
            return GHOSTTY_KEY_N;
        case kVK_ANSI_O:
            return GHOSTTY_KEY_O;
        case kVK_ANSI_P:
            return GHOSTTY_KEY_P;
        case kVK_ANSI_Q:
            return GHOSTTY_KEY_Q;
        case kVK_ANSI_R:
            return GHOSTTY_KEY_R;
        case kVK_ANSI_S:
            return GHOSTTY_KEY_S;
        case kVK_ANSI_T:
            return GHOSTTY_KEY_T;
        case kVK_ANSI_U:
            return GHOSTTY_KEY_U;
        case kVK_ANSI_V:
            return GHOSTTY_KEY_V;
        case kVK_ANSI_W:
            return GHOSTTY_KEY_W;
        case kVK_ANSI_X:
            return GHOSTTY_KEY_X;
        case kVK_ANSI_Y:
            return GHOSTTY_KEY_Y;
        case kVK_ANSI_Z:
            return GHOSTTY_KEY_Z;
        case kVK_ANSI_0:
            return GHOSTTY_KEY_DIGIT_0;
        case kVK_ANSI_1:
            return GHOSTTY_KEY_DIGIT_1;
        case kVK_ANSI_2:
            return GHOSTTY_KEY_DIGIT_2;
        case kVK_ANSI_3:
            return GHOSTTY_KEY_DIGIT_3;
        case kVK_ANSI_4:
            return GHOSTTY_KEY_DIGIT_4;
        case kVK_ANSI_5:
            return GHOSTTY_KEY_DIGIT_5;
        case kVK_ANSI_6:
            return GHOSTTY_KEY_DIGIT_6;
        case kVK_ANSI_7:
            return GHOSTTY_KEY_DIGIT_7;
        case kVK_ANSI_8:
            return GHOSTTY_KEY_DIGIT_8;
        case kVK_ANSI_9:
            return GHOSTTY_KEY_DIGIT_9;
        case kVK_ANSI_Grave:
            return GHOSTTY_KEY_BACKQUOTE;
        case kVK_ANSI_Minus:
            return GHOSTTY_KEY_MINUS;
        case kVK_ANSI_Equal:
            return GHOSTTY_KEY_EQUAL;
        case kVK_ANSI_LeftBracket:
            return GHOSTTY_KEY_BRACKET_LEFT;
        case kVK_ANSI_RightBracket:
            return GHOSTTY_KEY_BRACKET_RIGHT;
        case kVK_ANSI_Backslash:
            return GHOSTTY_KEY_BACKSLASH;
        case kVK_ANSI_Semicolon:
            return GHOSTTY_KEY_SEMICOLON;
        case kVK_ANSI_Quote:
            return GHOSTTY_KEY_QUOTE;
        case kVK_ANSI_Comma:
            return GHOSTTY_KEY_COMMA;
        case kVK_ANSI_Period:
            return GHOSTTY_KEY_PERIOD;
        case kVK_ANSI_Slash:
            return GHOSTTY_KEY_SLASH;
        case kVK_ISO_Section:
            return GHOSTTY_KEY_INTL_BACKSLASH;
        case kVK_JIS_Yen:
            return GHOSTTY_KEY_INTL_YEN;
        case kVK_JIS_Underscore:
            return GHOSTTY_KEY_INTL_RO;
        case kVK_Return:
            return GHOSTTY_KEY_ENTER;
        case kVK_Tab:
            return GHOSTTY_KEY_TAB;
        case kVK_Space:
            return GHOSTTY_KEY_SPACE;
        case kVK_Delete:
            return GHOSTTY_KEY_BACKSPACE;
        case kVK_ForwardDelete:
            return GHOSTTY_KEY_DELETE;
        case kVK_Escape:
            return GHOSTTY_KEY_ESCAPE;
        case kVK_Home:
            return GHOSTTY_KEY_HOME;
        case kVK_End:
            return GHOSTTY_KEY_END;
        case kVK_PageUp:
            return GHOSTTY_KEY_PAGE_UP;
        case kVK_PageDown:
            return GHOSTTY_KEY_PAGE_DOWN;
        case kVK_Help:
            return GHOSTTY_KEY_INSERT;
        case kVK_UpArrow:
            return GHOSTTY_KEY_ARROW_UP;
        case kVK_DownArrow:
            return GHOSTTY_KEY_ARROW_DOWN;
        case kVK_LeftArrow:
            return GHOSTTY_KEY_ARROW_LEFT;
        case kVK_RightArrow:
            return GHOSTTY_KEY_ARROW_RIGHT;
        case kVK_F1:
            return GHOSTTY_KEY_F1;
        case kVK_F2:
            return GHOSTTY_KEY_F2;
        case kVK_F3:
            return GHOSTTY_KEY_F3;
        case kVK_F4:
            return GHOSTTY_KEY_F4;
        case kVK_F5:
            return GHOSTTY_KEY_F5;
        case kVK_F6:
            return GHOSTTY_KEY_F6;
        case kVK_F7:
            return GHOSTTY_KEY_F7;
        case kVK_F8:
            return GHOSTTY_KEY_F8;
        case kVK_F9:
            return GHOSTTY_KEY_F9;
        case kVK_F10:
            return GHOSTTY_KEY_F10;
        case kVK_F11:
            return GHOSTTY_KEY_F11;
        case kVK_F12:
            return GHOSTTY_KEY_F12;
        case kVK_ANSI_Keypad0:
            return GHOSTTY_KEY_NUMPAD_0;
        case kVK_ANSI_Keypad1:
            return GHOSTTY_KEY_NUMPAD_1;
        case kVK_ANSI_Keypad2:
            return GHOSTTY_KEY_NUMPAD_2;
        case kVK_ANSI_Keypad3:
            return GHOSTTY_KEY_NUMPAD_3;
        case kVK_ANSI_Keypad4:
            return GHOSTTY_KEY_NUMPAD_4;
        case kVK_ANSI_Keypad5:
            return GHOSTTY_KEY_NUMPAD_5;
        case kVK_ANSI_Keypad6:
            return GHOSTTY_KEY_NUMPAD_6;
        case kVK_ANSI_Keypad7:
            return GHOSTTY_KEY_NUMPAD_7;
        case kVK_ANSI_Keypad8:
            return GHOSTTY_KEY_NUMPAD_8;
        case kVK_ANSI_Keypad9:
            return GHOSTTY_KEY_NUMPAD_9;
        case kVK_ANSI_KeypadDecimal:
            return GHOSTTY_KEY_NUMPAD_DECIMAL;
        case kVK_ANSI_KeypadMultiply:
            return GHOSTTY_KEY_NUMPAD_MULTIPLY;
        case kVK_ANSI_KeypadPlus:
            return GHOSTTY_KEY_NUMPAD_ADD;
        case kVK_ANSI_KeypadClear:
            return GHOSTTY_KEY_NUMPAD_CLEAR;
        case kVK_ANSI_KeypadDivide:
            return GHOSTTY_KEY_NUMPAD_DIVIDE;
        case kVK_ANSI_KeypadEnter:
            return GHOSTTY_KEY_NUMPAD_ENTER;
        case kVK_ANSI_KeypadMinus:
            return GHOSTTY_KEY_NUMPAD_SUBTRACT;
        case kVK_ANSI_KeypadEquals:
            return GHOSTTY_KEY_NUMPAD_EQUAL;
        case kVK_Shift:
            return GHOSTTY_KEY_SHIFT_LEFT;
        case kVK_RightShift:
            return GHOSTTY_KEY_SHIFT_RIGHT;
        case kVK_Control:
            return GHOSTTY_KEY_CONTROL_LEFT;
        case kVK_RightControl:
            return GHOSTTY_KEY_CONTROL_RIGHT;
        case kVK_Option:
            return GHOSTTY_KEY_ALT_LEFT;
        case kVK_RightOption:
            return GHOSTTY_KEY_ALT_RIGHT;
        case kVK_Command:
            return GHOSTTY_KEY_META_LEFT;
        case kVK_RightCommand:
            return GHOSTTY_KEY_META_RIGHT;
        case kVK_CapsLock:
            return GHOSTTY_KEY_CAPS_LOCK;
        default:
            return GHOSTTY_KEY_UNIDENTIFIED;
    }
}

GhosttyMods GhosttyVTAdapter::GhosttyModsFromNSEventFlags(NSEventModifierFlags _flags) noexcept
{
    GhosttyMods mods = 0;
    if( (_flags & NSEventModifierFlagShift) != 0 ) {
        mods |= GHOSTTY_MODS_SHIFT;
        if( (_flags & NX_DEVICERSHIFTKEYMASK) != 0 )
            mods |= GHOSTTY_MODS_SHIFT_SIDE;
    }
    if( (_flags & NSEventModifierFlagControl) != 0 ) {
        mods |= GHOSTTY_MODS_CTRL;
        if( (_flags & NX_DEVICERCTLKEYMASK) != 0 )
            mods |= GHOSTTY_MODS_CTRL_SIDE;
    }
    if( (_flags & NSEventModifierFlagOption) != 0 ) {
        mods |= GHOSTTY_MODS_ALT;
        if( (_flags & NX_DEVICERALTKEYMASK) != 0 )
            mods |= GHOSTTY_MODS_ALT_SIDE;
    }
    if( (_flags & NSEventModifierFlagCommand) != 0 ) {
        mods |= GHOSTTY_MODS_SUPER;
        if( (_flags & NX_DEVICERCMDKEYMASK) != 0 )
            mods |= GHOSTTY_MODS_SUPER_SIDE;
    }
    if( (_flags & NSEventModifierFlagCapsLock) != 0 )
        mods |= GHOSTTY_MODS_CAPS_LOCK;
    return mods;
}

bool GhosttyVTAdapter::EncodeKeyEvent(const KeyInput &_input, GhosttyOptionAsAlt _option_as_alt)
{
    std::string encoded;
    {
        const std::lock_guard lock(m_Mutex);
        if( m_Terminal == nullptr || m_KeyEncoder == nullptr || m_KeyEvent == nullptr )
            return false;

        ghostty_key_encoder_set_from_terminal(m_KeyEncoder, m_Terminal);
        ghostty_key_encoder_set(m_KeyEncoder, GHOSTTY_KEY_ENCODER_OPT_MACOS_OPTION_AS_ALT, &_option_as_alt);

        ghostty_key_event_set_action(m_KeyEvent, _input.action);
        ghostty_key_event_set_key(m_KeyEvent, GhosttyKeyFromMacKeyCode(_input.mac_key_code));
        ghostty_key_event_set_mods(m_KeyEvent, GhosttyModsFromNSEventFlags(_input.modifier_flags));
        ghostty_key_event_set_consumed_mods(m_KeyEvent, GhosttyModsFromNSEventFlags(_input.consumed_modifier_flags));
        ghostty_key_event_set_composing(m_KeyEvent, !m_MarkedText.empty());
        ghostty_key_event_set_unshifted_codepoint(m_KeyEvent, _input.unshifted_codepoint);
        const GhosttyString utf8 = {
            .ptr = _input.utf8.empty() ? nullptr : reinterpret_cast<const uint8_t *>(_input.utf8.data()),
            .len = _input.utf8.size(),
        };
        ghostty_key_event_set_utf8(m_KeyEvent, utf8);

        uint8_t stack_buf[128];
        size_t written = 0;
        GhosttyResult rc = ghostty_key_encoder_encode(m_KeyEncoder, m_KeyEvent, stack_buf, sizeof(stack_buf), &written);
        if( rc == GHOSTTY_OUT_OF_SPACE && written > 0 ) {
            encoded.resize(written);
            rc = ghostty_key_encoder_encode(
                m_KeyEncoder, m_KeyEvent, reinterpret_cast<uint8_t *>(encoded.data()), encoded.size(), &written);
            if( rc == GHOSTTY_SUCCESS )
                encoded.resize(written);
            else
                encoded.clear();
        }
        else if( rc == GHOSTTY_SUCCESS && written > 0 ) {
            encoded.assign(reinterpret_cast<const char *>(stack_buf), written);
        }

        // Default zsh binds ESC b / ESC f (not ESC[1;3D / ESC[1;3C) to word movement. Match macOS Terminal.app
        // when Option is the sole modifier on Left/Right arrow press or repeat outside kitty keyboard protocol.
        GhosttyKittyKeyFlags kitty_flags = 0;
        const bool have_kitty_flags =
            ghostty_terminal_get(m_Terminal, GHOSTTY_TERMINAL_DATA_KITTY_KEYBOARD_FLAGS, &kitty_flags) ==
            GHOSTTY_SUCCESS;
        constexpr NSEventModifierFlags kWordMoveMask = NSEventModifierFlagOption | NSEventModifierFlagControl |
                                                       NSEventModifierFlagCommand | NSEventModifierFlagShift;
        const bool option_only = (_input.modifier_flags & kWordMoveMask) == NSEventModifierFlagOption;
        if( option_only && have_kitty_flags && kitty_flags == 0 &&
            (_input.action == GHOSTTY_KEY_ACTION_PRESS || _input.action == GHOSTTY_KEY_ACTION_REPEAT) ) {
            if( _input.mac_key_code == kVK_LeftArrow &&
                (encoded == "\x1b[1;3D" || encoded == "\x1b[D" || encoded == "\x1bOD") )
                encoded = "\033b";
            else if( _input.mac_key_code == kVK_RightArrow &&
                     (encoded == "\x1b[1;3C" || encoded == "\x1b[C" || encoded == "\x1bOC") )
                encoded = "\033f";
        }
    }

    if( encoded.empty() )
        return false;

    EmitUserInputUnlocked(encoded);
    return true;
}

void GhosttyVTAdapter::SetMarkedText(std::string_view _utf8, NSRange _selected_range)
{
    const std::lock_guard lock(m_Mutex);
    m_MarkedText.assign(_utf8);
    m_MarkedSelectedRange = _selected_range;
}

void GhosttyVTAdapter::UnmarkText()
{
    const std::lock_guard lock(m_Mutex);
    m_MarkedText.clear();
    m_MarkedSelectedRange = NSMakeRange(0, 0);
}

bool GhosttyVTAdapter::CommitText(std::string_view _utf8)
{
    {
        const std::lock_guard lock(m_Mutex);
        m_MarkedText.clear();
        m_MarkedSelectedRange = NSMakeRange(0, 0);
        if( m_Terminal == nullptr || _utf8.empty() )
            return false;
    }

    // Committed IME text is keyboard input. Clipboard paste uses Ghostty's paste encoder.
    EmitUserInputUnlocked(_utf8);
    return true;
}

bool GhosttyVTAdapter::HasMarkedText() const
{
    const std::lock_guard lock(m_Mutex);
    return !m_MarkedText.empty();
}

std::string GhosttyVTAdapter::MarkedText() const
{
    const std::lock_guard lock(m_Mutex);
    return m_MarkedText;
}

CGRect GhosttyVTAdapter::MarkedTextRect(CGPoint _view_origin_pt) const
{
    const std::lock_guard lock(m_Mutex);
    if( m_Terminal == nullptr )
        return CGRectZero;
    uint16_t cx = 0;
    uint16_t cy = 0;
    ghostty_terminal_get(m_Terminal, GHOSTTY_TERMINAL_DATA_CURSOR_X, &cx);
    ghostty_terminal_get(m_Terminal, GHOSTTY_TERMINAL_DATA_CURSOR_Y, &cy);
    return CGRectMake(_view_origin_pt.x + (static_cast<double>(cx) * m_CellWidthPt),
                      _view_origin_pt.y + (static_cast<double>(cy) * m_CellHeightPt),
                      m_CellWidthPt,
                      m_CellHeightPt);
}

GhosttyResult GhosttyVTAdapter::Paste(std::string_view _utf8, bool _allow_unsafe)
{
    std::string emitted;
    GhosttyResult rc = GHOSTTY_INVALID_VALUE;
    {
        const std::lock_guard lock(m_Mutex);
        if( m_Terminal == nullptr )
            return GHOSTTY_INVALID_VALUE;
        if( _utf8.empty() )
            return GHOSTTY_SUCCESS;

        PasteSliceContext ctx{.utf8 = _utf8};
        const GhosttyString mimes[1] = {
            {.ptr = reinterpret_cast<const uint8_t *>(kMimeTextPlain.data()), .len = kMimeTextPlain.size()},
        };
        GhosttyPaste paste{};
        ghostty_sized_init(&paste, sizeof(paste));
        paste.location = GHOSTTY_CLIPBOARD_LOCATION_STANDARD;
        paste.source = GHOSTTY_PASTE_SOURCE_CLIPBOARD;
        paste.mimes = mimes;
        paste.mimes_len = 1;
        paste.reader = GhosttyMimeReader{.read = PasteMimeReader, .userdata = &ctx};
        paste.allow_unsafe = _allow_unsafe;

        bool pasted = false;
        m_PendingPasteOutput.clear();
        m_HasPendingWritePtyUserRoute = true;
        rc = ghostty_terminal_paste(m_Terminal, &paste, &pasted);
        m_HasPendingWritePtyUserRoute = false;
        if( rc == GHOSTTY_SUCCESS && pasted )
            emitted = std::move(m_PendingPasteOutput);
        else
            m_PendingPasteOutput.clear();
    }

    if( rc == GHOSTTY_SUCCESS && !emitted.empty() )
        EmitUserInputUnlocked(emitted);
    return rc;
}

bool GhosttyVTAdapter::HandleMouseEvent(GhosttyMouseAction _action,
                                        std::optional<GhosttyMouseButton> _button,
                                        GhosttyMods _mods,
                                        CGPoint _point_pt,
                                        bool _any_button_pressed)
{
    std::string emitted;
    {
        const std::lock_guard lock(m_Mutex);
        if( m_Terminal == nullptr || m_MouseEncoder == nullptr || m_MouseEvent == nullptr )
            return false;

        bool tracking = false;
        ghostty_terminal_get(m_Terminal, GHOSTTY_TERMINAL_DATA_MOUSE_TRACKING, &tracking);
        if( !tracking )
            return false;

        ghostty_mouse_encoder_set_from_terminal(m_MouseEncoder, m_Terminal);
        GhosttyMouseEncoderSize size{};
        ghostty_sized_init(&size, sizeof(size));
        size.cell_width = PixelDimension(m_CellWidthPt, m_BackingScale);
        size.cell_height = PixelDimension(m_CellHeightPt, m_BackingScale);
        size.screen_width = size.cell_width * static_cast<uint32_t>(m_Cols);
        size.screen_height = size.cell_height * static_cast<uint32_t>(m_Rows);
        ghostty_mouse_encoder_set(m_MouseEncoder, GHOSTTY_MOUSE_ENCODER_OPT_SIZE, &size);
        ghostty_mouse_encoder_set(m_MouseEncoder, GHOSTTY_MOUSE_ENCODER_OPT_ANY_BUTTON_PRESSED, &_any_button_pressed);

        ghostty_mouse_event_set_action(m_MouseEvent, _action);
        if( _button.has_value() )
            ghostty_mouse_event_set_button(m_MouseEvent, *_button);
        else
            ghostty_mouse_event_clear_button(m_MouseEvent);
        ghostty_mouse_event_set_mods(m_MouseEvent, _mods);

        ghostty_mouse_event_set_position(m_MouseEvent,
                                         EncoderMousePosition(_point_pt, m_CellWidthPt, m_CellHeightPt, size));

        uint8_t buf[64];
        size_t written = 0;
        if( ghostty_mouse_encoder_encode(m_MouseEncoder, m_MouseEvent, buf, sizeof(buf), &written) == GHOSTTY_SUCCESS &&
            written > 0 ) {
            emitted.assign(reinterpret_cast<const char *>(buf), written);
        }
    }

    if( emitted.empty() )
        return false;
    EmitUserInputUnlocked(emitted);
    return true;
}

bool GhosttyVTAdapter::SelectWordAtViewport(uint16_t _col, uint32_t _row)
{
    const std::lock_guard lock(m_Mutex);
    if( m_Terminal == nullptr )
        return false;

    m_DragSelection.reset();
    m_SelectAll = false;

    GhosttyPoint pt{};
    pt.tag = GHOSTTY_POINT_TAG_VIEWPORT;
    pt.value.coordinate = {.x = _col, .y = _row};

    GhosttyGridRef ref{};
    if( ghostty_terminal_grid_ref(m_Terminal, pt, &ref) != GHOSTTY_SUCCESS )
        return false;

    GhosttyTerminalSelectWordOptions opts{};
    ghostty_sized_init(&opts, sizeof(opts));
    opts.ref = ref;

    GhosttySelection sel{};
    if( ghostty_terminal_select_word(m_Terminal, &opts, &sel) != GHOSTTY_SUCCESS )
        return false;

    return ghostty_terminal_set(m_Terminal, GHOSTTY_TERMINAL_OPT_SELECTION, &sel) == GHOSTTY_SUCCESS;
}

bool GhosttyVTAdapter::SelectLineAtViewport(uint32_t _row)
{
    const std::lock_guard lock(m_Mutex);
    if( m_Terminal == nullptr || _row >= m_Rows )
        return false;

    ghostty_terminal_set(m_Terminal, GHOSTTY_TERMINAL_OPT_SELECTION, nullptr);
    m_SelectAll = false;

    GhosttyTerminalScrollbar sb{};
    ghostty_terminal_get(m_Terminal, GHOSTTY_TERMINAL_DATA_SCROLLBAR, &sb);
    const size_t abs_row = sb.offset + static_cast<size_t>(_row);
    const uint16_t last_col = m_Cols > 0 ? static_cast<uint16_t>(m_Cols - 1) : 0;
    m_DragSelection = DragSelection{
        .anchor_row = abs_row,
        .anchor_col = 0,
        .active_row = abs_row,
        .active_col = last_col,
        .line_mode = true,
    };
    return true;
}

void GhosttyVTAdapter::SetDragSelection(size_t _anchor_abs_row,
                                        uint16_t _anchor_col,
                                        size_t _active_abs_row,
                                        uint16_t _active_col)
{
    const std::lock_guard lock(m_Mutex);
    if( m_Terminal == nullptr )
        return;

    ghostty_terminal_set(m_Terminal, GHOSTTY_TERMINAL_OPT_SELECTION, nullptr);
    m_SelectAll = false;
    m_DragSelection = DragSelection{
        .anchor_row = _anchor_abs_row,
        .anchor_col = _anchor_col,
        .active_row = _active_abs_row,
        .active_col = _active_col,
        .line_mode = false,
    };
}

void GhosttyVTAdapter::SelectAll()
{
    const std::lock_guard lock(m_Mutex);
    if( m_Terminal == nullptr )
        return;
    ghostty_terminal_set(m_Terminal, GHOSTTY_TERMINAL_OPT_SELECTION, nullptr);
    m_DragSelection.reset();
    m_SelectAll = true;
}

void GhosttyVTAdapter::ClearSelection()
{
    const std::lock_guard lock(m_Mutex);
    m_DragSelection.reset();
    m_SelectAll = false;
    if( m_Terminal == nullptr )
        return;
    ghostty_terminal_set(m_Terminal, GHOSTTY_TERMINAL_OPT_SELECTION, nullptr);
}

bool GhosttyVTAdapter::HasSelection() const
{
    const std::lock_guard lock(m_Mutex);
    if( m_Terminal == nullptr )
        return false;
    if( m_SelectAll || m_DragSelection.has_value() )
        return true;
    GhosttySelection sel{};
    return ghostty_terminal_get(m_Terminal, GHOSTTY_TERMINAL_DATA_SELECTION, &sel) == GHOSTTY_SUCCESS;
}

std::optional<std::string> GhosttyVTAdapter::FormatTerminalPlainLocked(const GhosttySelection *_selection) const
{
    if( m_Terminal == nullptr )
        return std::nullopt;

    GhosttyFormatter formatter = nullptr;
    if( ghostty_formatter_terminal_new(nullptr, &formatter, m_Terminal) != GHOSTTY_SUCCESS )
        return std::nullopt;

    GhosttyFormatterFormat emit = GHOSTTY_FORMATTER_FORMAT_PLAIN;
    bool trim = true;
    ghostty_formatter_set(formatter, GHOSTTY_FORMATTER_OPT_EMIT, &emit);
    ghostty_formatter_set(formatter, GHOSTTY_FORMATTER_OPT_TRIM, &trim);
    if( _selection != nullptr )
        ghostty_formatter_set(formatter, GHOSTTY_FORMATTER_OPT_SELECTION, _selection);

    size_t needed = 0;
    GhosttyResult rc = ghostty_formatter_format_buf(formatter, nullptr, 0, &needed);
    std::string out;
    if( rc == GHOSTTY_OUT_OF_SPACE && needed > 0 ) {
        out.resize(needed);
        size_t written = 0;
        rc = ghostty_formatter_format_buf(formatter, reinterpret_cast<uint8_t *>(out.data()), out.size(), &written);
        if( rc == GHOSTTY_SUCCESS )
            out.resize(written);
        else
            out.clear();
    }
    ghostty_formatter_free(formatter);
    if( rc != GHOSTTY_SUCCESS )
        return std::nullopt;
    return out;
}

bool GhosttyVTAdapter::IsCellInDragSelection(const DragSelection &_sel, size_t _abs_row, uint16_t _col) noexcept
{
    size_t start_row = _sel.anchor_row;
    uint16_t start_col = _sel.anchor_col;
    size_t end_row = _sel.active_row;
    uint16_t end_col = _sel.active_col;
    if( start_row > end_row || (start_row == end_row && start_col > end_col) ) {
        std::swap(start_row, end_row);
        std::swap(start_col, end_col);
    }

    if( _abs_row < start_row || _abs_row > end_row )
        return false;
    if( _sel.line_mode )
        return true;
    if( _abs_row == start_row && _col < start_col )
        return false;
    if( _abs_row == end_row && _col > end_col )
        return false;
    return true;
}

std::optional<std::string> GhosttyVTAdapter::SelectedText()
{
    const std::lock_guard render_lock(m_RenderMutex);

    std::optional<DragSelection> drag_sel;
    size_t sb_offset = 0;
    {
        const std::lock_guard lock(m_Mutex);
        if( m_Terminal == nullptr )
            return std::nullopt;

        if( m_SelectAll )
            return FormatTerminalPlainLocked(nullptr);

        if( m_DragSelection.has_value() ) {
            drag_sel = m_DragSelection;
            GhosttyTerminalScrollbar sb{};
            ghostty_terminal_get(m_Terminal, GHOSTTY_TERMINAL_DATA_SCROLLBAR, &sb);
            sb_offset = sb.offset;
        }
        else {
            GhosttySelection sel{};
            if( ghostty_terminal_get(m_Terminal, GHOSTTY_TERMINAL_DATA_SELECTION, &sel) != GHOSTTY_SUCCESS )
                return std::nullopt;
            return FormatTerminalPlainLocked(&sel);
        }
    }

    if( !drag_sel.has_value() || !UpdateRenderStateLocked(false) )
        return std::nullopt;

    if( ghostty_render_state_get(m_RenderState,
                                 GHOSTTY_RENDER_STATE_DATA_ROW_ITERATOR,
                                 static_cast<void *>(&m_RowIterator)) != GHOSTTY_SUCCESS ) {
        return std::nullopt;
    }

    std::string out;
    bool has_any_row = false;
    size_t row_idx = 0;
    while( ghostty_render_state_row_iterator_next(m_RowIterator) ) {
        const size_t abs_row = sb_offset + row_idx;
        if( ghostty_render_state_row_get(m_RowIterator,
                                         GHOSTTY_RENDER_STATE_ROW_DATA_CELLS,
                                         static_cast<void *>(&m_RowCells)) != GHOSTTY_SUCCESS ) {
            ++row_idx;
            continue;
        }

        std::string line;
        bool row_selected = false;
        uint16_t col = 0;
        while( ghostty_render_state_row_cells_next(m_RowCells) ) {
            if( IsCellInDragSelection(*drag_sel, abs_row, col) ) {
                row_selected = true;
                const std::string grapheme = ReadGrapheme(m_RowCells);
                if( grapheme.empty() ) {
                    GhosttyCell raw = 0;
                    GhosttyCellWide wide = GHOSTTY_CELL_WIDE_NARROW;
                    if( ghostty_render_state_row_cells_get(m_RowCells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_RAW, &raw) ==
                        GHOSTTY_SUCCESS ) {
                        ghostty_cell_get(raw, GHOSTTY_CELL_DATA_WIDE, &wide);
                    }
                    if( wide != GHOSTTY_CELL_WIDE_SPACER_TAIL && wide != GHOSTTY_CELL_WIDE_SPACER_HEAD )
                        line.push_back(' ');
                }
                else {
                    line.append(grapheme);
                }
            }
            ++col;
        }

        if( row_selected ) {
            while( !line.empty() && line.back() == ' ' )
                line.pop_back();
            if( has_any_row )
                out.push_back('\n');
            has_any_row = true;
            out.append(line);
        }
        ++row_idx;
    }

    if( !has_any_row )
        return std::nullopt;
    return out;
}

std::string GhosttyVTAdapter::ViewportText()
{
    const std::lock_guard render_lock(m_RenderMutex);
    if( !UpdateRenderStateLocked(false) )
        return {};

    std::string out;
    if( ghostty_render_state_get(m_RenderState,
                                 GHOSTTY_RENDER_STATE_DATA_ROW_ITERATOR,
                                 static_cast<void *>(&m_RowIterator)) != GHOSTTY_SUCCESS ) {
        return {};
    }

    bool first_row = true;
    while( ghostty_render_state_row_iterator_next(m_RowIterator) ) {
        if( !first_row )
            out.push_back('\n');
        first_row = false;

        if( ghostty_render_state_row_get(m_RowIterator,
                                         GHOSTTY_RENDER_STATE_ROW_DATA_CELLS,
                                         static_cast<void *>(&m_RowCells)) != GHOSTTY_SUCCESS ) {
            continue;
        }

        std::string line;
        while( ghostty_render_state_row_cells_next(m_RowCells) ) {
            const std::string grapheme = ReadGrapheme(m_RowCells);
            if( grapheme.empty() ) {
                GhosttyCell raw = 0;
                GhosttyCellWide wide = GHOSTTY_CELL_WIDE_NARROW;
                if( ghostty_render_state_row_cells_get(m_RowCells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_RAW, &raw) ==
                    GHOSTTY_SUCCESS ) {
                    ghostty_cell_get(raw, GHOSTTY_CELL_DATA_WIDE, &wide);
                }
                if( wide != GHOSTTY_CELL_WIDE_SPACER_TAIL && wide != GHOSTTY_CELL_WIDE_SPACER_HEAD )
                    line.push_back(' ');
            }
            else {
                line.append(grapheme);
            }
        }
        while( !line.empty() && line.back() == ' ' )
            line.pop_back();
        out.append(line);
    }
    return out;
}

int GhosttyVTAdapter::OccupiedViewportRows(bool _respect_hold)
{
    const std::lock_guard render_lock(m_RenderMutex);
    if( !UpdateRenderStateLocked(_respect_hold) )
        return 0;

    uint16_t rows = 0;
    bool full_height = false;
    {
        const std::lock_guard lock(m_Mutex);
        if( m_Terminal == nullptr )
            return 0;
        rows = m_Rows;
        if( rows == 0 )
            return 0;
        GhosttyTerminalScrollbar sb{};
        ghostty_terminal_get(m_Terminal, GHOSTTY_TERMINAL_DATA_SCROLLBAR, &sb);
        GhosttyTerminalScreen screen = GHOSTTY_TERMINAL_SCREEN_PRIMARY;
        ghostty_terminal_get(m_Terminal, GHOSTTY_TERMINAL_DATA_ACTIVE_SCREEN, &screen);
        full_height = (sb.total > sb.len) || (screen == GHOSTTY_TERMINAL_SCREEN_ALTERNATE);
    }

    if( full_height )
        return static_cast<int>(rows);

    GhosttyRenderStateCursor cursor{};
    ghostty_sized_init(&cursor, sizeof(cursor));
    int occupied = 1;
    if( ghostty_render_state_get(m_RenderState, GHOSTTY_RENDER_STATE_DATA_CURSOR, &cursor) == GHOSTTY_SUCCESS &&
        cursor.viewport_has_value ) {
        occupied = std::max(occupied, static_cast<int>(cursor.viewport_y) + 1);
    }

    GhosttyRenderStateColors colors{};
    ghostty_sized_init(&colors, sizeof(colors));
    const bool has_colors =
        ghostty_render_state_get(m_RenderState, GHOSTTY_RENDER_STATE_DATA_COLORS, &colors) == GHOSTTY_SUCCESS;

    if( ghostty_render_state_get(m_RenderState,
                                 GHOSTTY_RENDER_STATE_DATA_ROW_ITERATOR,
                                 static_cast<void *>(&m_RowIterator)) == GHOSTTY_SUCCESS ) {
        int row_idx = 0;
        while( ghostty_render_state_row_iterator_next(m_RowIterator) ) {
            if( row_idx + 1 > occupied &&
                ghostty_render_state_row_get(m_RowIterator,
                                             GHOSTTY_RENDER_STATE_ROW_DATA_CELLS,
                                             static_cast<void *>(&m_RowCells)) == GHOSTTY_SUCCESS ) {
                while( ghostty_render_state_row_cells_next(m_RowCells) ) {
                    const std::string grapheme = ReadGrapheme(m_RowCells);
                    bool cell_occupied = !grapheme.empty() && grapheme != " ";
                    if( !cell_occupied && has_colors ) {
                        GhosttyColorRgb bg = colors.background;
                        GhosttyStyle style{};
                        ghostty_render_state_row_cells_get(
                            m_RowCells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_BG_COLOR, &bg);
                        ghostty_render_state_row_cells_get(
                            m_RowCells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_STYLE, &style);
                        cell_occupied = !ColorsEqual(bg, colors.background) || (style.flags & kStyleInverse) != 0;
                    }
                    if( cell_occupied ) {
                        occupied = row_idx + 1;
                        break;
                    }
                }
            }
            ++row_idx;
        }
    }

    return std::clamp(occupied, 1, static_cast<int>(rows));
}

PromptLineSnapshot GhosttyVTAdapter::CapturePromptLine()
{
    const std::lock_guard render_lock(m_RenderMutex);
    PromptLineSnapshot snap;
    if( !UpdateRenderStateLocked(false) )
        return snap;

    GhosttyRenderStateCursor cursor{};
    ghostty_sized_init(&cursor, sizeof(cursor));
    if( ghostty_render_state_get(m_RenderState, GHOSTTY_RENDER_STATE_DATA_CURSOR, &cursor) != GHOSTTY_SUCCESS ||
        !cursor.viewport_has_value ) {
        return snap;
    }

    if( ghostty_render_state_get(m_RenderState,
                                 GHOSTTY_RENDER_STATE_DATA_ROW_ITERATOR,
                                 static_cast<void *>(&m_RowIterator)) != GHOSTTY_SUCCESS ) {
        return snap;
    }

    uint16_t row_idx = 0;
    while( ghostty_render_state_row_iterator_next(m_RowIterator) ) {
        if( row_idx == cursor.viewport_y ) {
            if( ghostty_render_state_row_get(m_RowIterator,
                                             GHOSTTY_RENDER_STATE_ROW_DATA_CELLS,
                                             static_cast<void *>(&m_RowCells)) != GHOSTTY_SUCCESS ) {
                return snap;
            }
            snap.valid = true;
            snap.cursor_x = static_cast<int>(cursor.viewport_x);
            snap.cursor_y = static_cast<int>(cursor.viewport_y);
            uint16_t col = 0;
            while( ghostty_render_state_row_cells_next(m_RowCells) ) {
                if( col >= cursor.viewport_x )
                    snap.tail_cells.push_back(ReadGrapheme(m_RowCells));
                ++col;
            }
            return snap;
        }
        ++row_idx;
    }

    return snap;
}

bool GhosttyVTAdapter::IsPromptLineClean(const PromptLineSnapshot &_captured,
                                         const PromptLineSnapshot &_current) noexcept
{
    if( !_captured.valid || !_current.valid )
        return false;
    if( _current.cursor_x != _captured.cursor_x || _current.cursor_y != _captured.cursor_y )
        return false;

    const auto is_blank = [](const std::string &_cell) noexcept { return _cell.empty() || _cell == " "; };
    if( _current.tail_cells.size() == _captured.tail_cells.size() ) {
        for( size_t i = 0; i < _current.tail_cells.size(); ++i ) {
            const bool cur_blank = is_blank(_current.tail_cells[i]);
            const bool orig_blank = is_blank(_captured.tail_cells[i]);
            if( cur_blank && orig_blank )
                continue;
            if( _current.tail_cells[i] != _captured.tail_cells[i] )
                return false;
        }
        return true;
    }

    return std::ranges::all_of(_current.tail_cells, is_blank);
}

CursorSnapshot GhosttyVTAdapter::CaptureCursor()
{
    const std::lock_guard render_lock(m_RenderMutex);
    CursorSnapshot snap;
    if( !UpdateRenderStateLocked(false) )
        return snap;

    GhosttyRenderStateCursor cursor{};
    ghostty_sized_init(&cursor, sizeof(cursor));
    if( ghostty_render_state_get(m_RenderState, GHOSTTY_RENDER_STATE_DATA_CURSOR, &cursor) != GHOSTTY_SUCCESS )
        return snap;

    snap.visible = cursor.visible;
    snap.blinking = cursor.blinking;
    snap.in_viewport = cursor.viewport_has_value;
    snap.wide_tail = cursor.viewport_has_value && cursor.wide_tail;
    snap.x = cursor.viewport_has_value ? cursor.viewport_x : 0;
    snap.y = cursor.viewport_has_value ? cursor.viewport_y : 0;
    snap.style = cursor.visual_style;
    return snap;
}

std::optional<CellSnapshot> GhosttyVTAdapter::CaptureCell(uint16_t _col, uint16_t _row)
{
    const std::lock_guard render_lock(m_RenderMutex);
    if( !UpdateRenderStateLocked(false) )
        return std::nullopt;

    bool use_bold_fg = false;
    GhosttyColorRgb bold_fg{};
    std::optional<DragSelection> drag_sel;
    bool select_all = false;
    size_t sb_offset = 0;
    {
        const std::lock_guard lock(m_Mutex);
        use_bold_fg = m_UseBoldFgOverride;
        bold_fg = m_BoldFg;
        drag_sel = m_DragSelection;
        select_all = m_SelectAll;
        if( m_Terminal != nullptr ) {
            GhosttyTerminalScrollbar sb{};
            ghostty_terminal_get(m_Terminal, GHOSTTY_TERMINAL_DATA_SCROLLBAR, &sb);
            sb_offset = sb.offset;
        }
    }

    GhosttyRenderStateColors colors{};
    ghostty_sized_init(&colors, sizeof(colors));
    if( ghostty_render_state_get(m_RenderState, GHOSTTY_RENDER_STATE_DATA_COLORS, &colors) != GHOSTTY_SUCCESS )
        return std::nullopt;

    if( ghostty_render_state_get(m_RenderState,
                                 GHOSTTY_RENDER_STATE_DATA_ROW_ITERATOR,
                                 static_cast<void *>(&m_RowIterator)) != GHOSTTY_SUCCESS ) {
        return std::nullopt;
    }

    uint16_t current_row = 0;
    while( ghostty_render_state_row_iterator_next(m_RowIterator) ) {
        if( current_row == _row ) {
            if( ghostty_render_state_row_get(m_RowIterator,
                                             GHOSTTY_RENDER_STATE_ROW_DATA_CELLS,
                                             static_cast<void *>(&m_RowCells)) != GHOSTTY_SUCCESS ) {
                return std::nullopt;
            }
            if( ghostty_render_state_row_cells_select(m_RowCells, _col) != GHOSTTY_SUCCESS )
                return std::nullopt;

            CellSnapshot snap;
            snap.utf8 = ReadGrapheme(m_RowCells);
            snap.fg = colors.foreground;
            snap.bg = colors.background;
            GhosttyStyle style{};
            ghostty_render_state_row_cells_get(m_RowCells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_FG_COLOR, &snap.fg);
            ghostty_render_state_row_cells_get(m_RowCells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_BG_COLOR, &snap.bg);
            ghostty_render_state_row_cells_get(m_RowCells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_STYLE, &style);
            snap.flags = style.flags;
            snap.default_fg = (style.fg_color.tag == GHOSTTY_STYLE_COLOR_NONE);
            if( snap.default_fg && (style.flags & kStyleBold) != 0 && use_bold_fg )
                snap.fg = bold_fg;
            if( (style.flags & kStyleInverse) != 0 )
                std::swap(snap.fg, snap.bg);

            GhosttyCell raw = 0;
            if( ghostty_render_state_row_cells_get(m_RowCells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_RAW, &raw) ==
                GHOSTTY_SUCCESS ) {
                ghostty_cell_get(raw, GHOSTTY_CELL_DATA_WIDE, &snap.wide);
            }
            ghostty_render_state_row_cells_get(
                m_RowCells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_SELECTED, &snap.selected);
            if( select_all || (drag_sel.has_value() && IsCellInDragSelection(*drag_sel, sb_offset + _row, _col)) ) {
                snap.selected = true;
            }
            return snap;
        }
        ++current_row;
    }
    return std::nullopt;
}

bool GhosttyVTAdapter::RenderToContext(CGContextRef _ctx,
                                       CGRect _bounds,
                                       bool _is_focused,
                                       bool _cursor_blink_visible,
                                       bool _context_is_flipped)
{
    if( _ctx == nullptr || !IsValid() )
        return false;

    const std::lock_guard render_lock(m_RenderMutex);
    if( !UpdateRenderStateLocked(true) )
        return false;

    GhosttyRenderStateColors colors{};
    ghostty_sized_init(&colors, sizeof(colors));
    GhosttyRenderStateCursor cursor{};
    ghostty_sized_init(&cursor, sizeof(cursor));
    if( ghostty_render_state_get(m_RenderState, GHOSTTY_RENDER_STATE_DATA_COLORS, &colors) != GHOSTTY_SUCCESS ||
        ghostty_render_state_get(m_RenderState, GHOSTTY_RENDER_STATE_DATA_CURSOR, &cursor) != GHOSTTY_SUCCESS ||
        ghostty_render_state_get(m_RenderState,
                                 GHOSTTY_RENDER_STATE_DATA_ROW_ITERATOR,
                                 static_cast<void *>(&m_RowIterator)) != GHOSTTY_SUCCESS ) {
        return false;
    }

    // Snapshot font/theme/IME/selection fields under lock without touching m_Terminal again.
    std::array<NSFont *, 4> fonts;
    double cell_w = 8.0;
    double cell_h = 16.0;
    bool use_bold_fg = false;
    GhosttyColorRgb bold_fg{};
    GhosttyColorRgb sel_rgb{};
    std::string marked_text;
    std::optional<DragSelection> drag_sel;
    bool select_all = false;
    size_t sb_offset = 0;
    {
        const std::lock_guard lock(m_Mutex);
        fonts = m_StyledFonts;
        cell_w = m_CellWidthPt;
        cell_h = m_CellHeightPt;
        use_bold_fg = m_UseBoldFgOverride;
        bold_fg = m_BoldFg;
        sel_rgb = m_SelectionColor;
        marked_text = m_MarkedText;
        drag_sel = m_DragSelection;
        select_all = m_SelectAll;
        if( m_Terminal != nullptr ) {
            GhosttyTerminalScrollbar sb{};
            ghostty_terminal_get(m_Terminal, GHOSTTY_TERMINAL_DATA_SCROLLBAR, &sb);
            sb_offset = sb.offset;
        }
    }

    CGContextSaveGState(_ctx);

    // Establish top-down user coordinates (origin at _bounds top-left, +y downward).
    if( _context_is_flipped ) {
        CGContextTranslateCTM(_ctx, _bounds.origin.x, _bounds.origin.y);
    }
    else {
        CGContextTranslateCTM(_ctx, _bounds.origin.x, _bounds.origin.y + _bounds.size.height);
        CGContextScaleCTM(_ctx, 1.0, -1.0);
    }

    CGContextSetShouldAntialias(_ctx, true);
    CGContextSetShouldSmoothFonts(_ctx, true);

    const CGColorRef default_bg_cg = CreateCGColor(colors.background);
    CGContextSetFillColorWithColor(_ctx, default_bg_cg);
    CGContextFillRect(_ctx, CGRectMake(0.0, 0.0, _bounds.size.width, _bounds.size.height));
    CGColorRelease(default_bg_cg);

    const GhosttyColorRgb cursor_rgb = colors.cursor_has_value ? colors.cursor : colors.foreground;
    const CTFontRef base_ct_font = (__bridge CTFontRef)fonts[0];
    const double ascent = CTFontGetAscent(base_ct_font);
    const double descent = CTFontGetDescent(base_ct_font);
    const double baseline_offset = (cell_h >= (ascent + descent)) ? (cell_h - descent) : ascent;

    int row_idx = 0;
    while( ghostty_render_state_row_iterator_next(m_RowIterator) ) {
        if( ghostty_render_state_row_get(m_RowIterator,
                                         GHOSTTY_RENDER_STATE_ROW_DATA_CELLS,
                                         static_cast<void *>(&m_RowCells)) != GHOSTTY_SUCCESS ) {
            ++row_idx;
            continue;
        }

        const double top = static_cast<double>(row_idx) * cell_h;
        const double baseline = top + baseline_offset;
        const size_t abs_row = sb_offset + static_cast<size_t>(row_idx);

        // First pass: cell backgrounds & selection highlight.
        GhosttyRenderStateRowSelection row_sel{};
        ghostty_sized_init(&row_sel, sizeof(row_sel));
        const bool has_row_sel =
            ghostty_render_state_row_get(m_RowIterator, GHOSTTY_RENDER_STATE_ROW_DATA_SELECTION, &row_sel) ==
            GHOSTTY_SUCCESS;

        struct CellRenderItem {
            int col = 0;
            std::string utf8;
            GhosttyColorRgb fg{};
            GhosttyStyleFlags flags = 0;
            GhosttyCellWide wide = GHOSTTY_CELL_WIDE_NARROW;
        };
        std::vector<CellRenderItem> glyph_items;

        // The cursor covers both columns of a wide character; the end is extended once its cell is read.
        const bool cursor_on_row =
            cursor.visible && cursor.viewport_has_value && row_idx == static_cast<int>(cursor.viewport_y);
        const int cursor_first_col = static_cast<int>(cursor.viewport_x);
        int cursor_end_col = cursor_first_col + 1;

        int col = 0;
        while( ghostty_render_state_row_cells_next(m_RowCells) ) {
            GhosttyColorRgb fg = colors.foreground;
            GhosttyColorRgb bg = colors.background;
            GhosttyStyle style{};
            ghostty_render_state_row_cells_get(m_RowCells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_FG_COLOR, &fg);
            ghostty_render_state_row_cells_get(m_RowCells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_BG_COLOR, &bg);
            ghostty_render_state_row_cells_get(m_RowCells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_STYLE, &style);

            if( style.fg_color.tag == GHOSTTY_STYLE_COLOR_NONE && (style.flags & kStyleBold) != 0 && use_bold_fg )
                fg = bold_fg;
            if( (style.flags & kStyleInverse) != 0 )
                std::swap(fg, bg);

            if( cursor_on_row && col == cursor_first_col ) {
                GhosttyCell raw = 0;
                GhosttyCellWide wide = GHOSTTY_CELL_WIDE_NARROW;
                if( ghostty_render_state_row_cells_get(m_RowCells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_RAW, &raw) ==
                        GHOSTTY_SUCCESS &&
                    ghostty_cell_get(raw, GHOSTTY_CELL_DATA_WIDE, &wide) == GHOSTTY_SUCCESS &&
                    wide == GHOSTTY_CELL_WIDE_WIDE )
                    cursor_end_col = cursor_first_col + 2;
            }
            const bool is_cursor = cursor_on_row && col >= cursor_first_col && col < cursor_end_col;
            const bool draw_filled_block_cursor =
                is_cursor && _is_focused && _cursor_blink_visible && cursor.visual_style == GHOSTTY_CURSOR_STYLE_BLOCK;
            if( draw_filled_block_cursor ) {
                fg = bg;
                bg = cursor_rgb;
            }

            if( !ColorsEqual(bg, colors.background) ) {
                const CGColorRef bg_cg = CreateCGColor(bg);
                CGContextSetFillColorWithColor(_ctx, bg_cg);
                CGContextFillRect(_ctx, CGRectMake(static_cast<double>(col) * cell_w, top, cell_w, cell_h));
                CGColorRelease(bg_cg);
            }

            const bool native_selected =
                has_row_sel && col >= static_cast<int>(row_sel.start_x) && col <= static_cast<int>(row_sel.end_x);
            const bool drag_selected =
                select_all ||
                (drag_sel.has_value() && IsCellInDragSelection(*drag_sel, abs_row, static_cast<uint16_t>(col)));
            if( native_selected || drag_selected ) {
                const CGColorRef sel_cg = CreateCGColor(sel_rgb, 0.35);
                CGContextSetFillColorWithColor(_ctx, sel_cg);
                CGContextFillRect(_ctx, CGRectMake(static_cast<double>(col) * cell_w, top, cell_w, cell_h));
                CGColorRelease(sel_cg);
            }

            if( (style.flags & kStyleInvisible) == 0 ) {
                std::string text = ReadGrapheme(m_RowCells);
                if( !text.empty() && text != " " ) {
                    GhosttyCell raw = 0;
                    GhosttyCellWide wide = GHOSTTY_CELL_WIDE_NARROW;
                    if( ghostty_render_state_row_cells_get(m_RowCells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_RAW, &raw) ==
                        GHOSTTY_SUCCESS ) {
                        ghostty_cell_get(raw, GHOSTTY_CELL_DATA_WIDE, &wide);
                    }
                    glyph_items.push_back(CellRenderItem{
                        .col = col,
                        .utf8 = std::move(text),
                        .fg = fg,
                        .flags = style.flags,
                        .wide = wide,
                    });
                }
            }
            ++col;
        }

        // Second pass: text & decorations.
        CGContextSetTextMatrix(_ctx, CGAffineTransformMakeScale(1.0, -1.0));
        for( const auto &item : glyph_items ) {
            const size_t font_idx =
                ((item.flags & kStyleBold) != 0 ? 1u : 0u) | ((item.flags & kStyleItalic) != 0 ? 2u : 0u);
            NSFont *const ns_font = fonts[font_idx];
            const double alpha = (item.flags & kStyleFaint) != 0 ? kFaintAlpha : 1.0;
            const CGColorRef fg_cg = CreateCGColor(item.fg, alpha);

            const double x = static_cast<double>(item.col) * cell_w;
            NSString *const str = [[NSString alloc] initWithBytes:item.utf8.data()
                                                           length:item.utf8.size()
                                                         encoding:NSUTF8StringEncoding];
            if( str != nil ) {
                // Fast path for single UTF-16 BMP narrow glyph present in primary font.
                bool drew_fast = false;
                if( str.length == 1 && item.wide == GHOSTTY_CELL_WIDE_NARROW ) {
                    UniChar ch = [str characterAtIndex:0];
                    CGGlyph glyph = 0;
                    const CTFontRef ct_font = (__bridge CTFontRef)ns_font;
                    if( CTFontGetGlyphsForCharacters(ct_font, &ch, &glyph, 1) && glyph != 0 ) {
                        const CGPoint pos = CGPointMake(x, -baseline);
                        CGContextSetFillColorWithColor(_ctx, fg_cg);
                        CTFontDrawGlyphs(ct_font, &glyph, &pos, 1, _ctx);
                        drew_fast = true;
                    }
                }
                if( !drew_fast ) {
                    NSDictionary<NSAttributedStringKey, id> *const attrs = @{
                        NSFontAttributeName: ns_font,
                        (__bridge NSString *)kCTForegroundColorAttributeName: (__bridge id)fg_cg,
                    };
                    NSAttributedString *const attr_str = [[NSAttributedString alloc] initWithString:str
                                                                                         attributes:attrs];
                    const CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)attr_str);
                    if( line != nullptr ) {
                        CGContextSetTextPosition(_ctx, x, baseline);
                        CTLineDraw(line, _ctx);
                        CGContextSetTextMatrix(_ctx, CGAffineTransformMakeScale(1.0, -1.0));
                        CFRelease(line);
                    }
                }
            }

            if( (item.flags & kStyleUnderlineMask) != 0 ) {
                const double span_w = item.wide == GHOSTTY_CELL_WIDE_WIDE ? (cell_w * 2.0) : cell_w;
                CGContextSetFillColorWithColor(_ctx, fg_cg);
                CGContextFillRect(_ctx, CGRectMake(x, (top + cell_h) - 1.5, span_w, 1.0));
            }
            if( (item.flags & kStyleStrikethrough) != 0 ) {
                const double span_w = item.wide == GHOSTTY_CELL_WIDE_WIDE ? (cell_w * 2.0) : cell_w;
                CGContextSetFillColorWithColor(_ctx, fg_cg);
                CGContextFillRect(_ctx, CGRectMake(x, top + (cell_h * 0.5), span_w, 1.0));
            }
            CGColorRelease(fg_cg);
        }

        // Third pass: non-block or unfocused cursor overlay.
        if( cursor_on_row ) {
            const double cursor_w = static_cast<double>(cursor_end_col - cursor_first_col) * cell_w;
            const CGRect cursor_rect =
                CGRectMake(static_cast<double>(cursor_first_col) * cell_w, top, cursor_w, cell_h);
            const CGColorRef cursor_cg = CreateCGColor(cursor_rgb);
            if( !_is_focused ) {
                CGContextSetStrokeColorWithColor(_ctx, cursor_cg);
                CGContextSetLineWidth(_ctx, 1.0);
                CGContextStrokeRect(_ctx, CGRectInset(cursor_rect, 0.5, 0.5));
            }
            else if( _cursor_blink_visible && cursor.visual_style != GHOSTTY_CURSOR_STYLE_BLOCK ) {
                CGContextSetFillColorWithColor(_ctx, cursor_cg);
                switch( cursor.visual_style ) {
                    case GHOSTTY_CURSOR_STYLE_BAR:
                        CGContextFillRect(_ctx, CGRectMake(cursor_rect.origin.x, cursor_rect.origin.y, 1.5, cell_h));
                        break;
                    case GHOSTTY_CURSOR_STYLE_UNDERLINE:
                        CGContextFillRect(
                            _ctx,
                            CGRectMake(cursor_rect.origin.x, (cursor_rect.origin.y + cell_h) - 2.0, cursor_w, 2.0));
                        break;
                    case GHOSTTY_CURSOR_STYLE_BLOCK_HOLLOW:
                    default:
                        CGContextSetStrokeColorWithColor(_ctx, cursor_cg);
                        CGContextStrokeRect(_ctx, CGRectInset(cursor_rect, 0.5, 0.5));
                        break;
                }
            }
            CGColorRelease(cursor_cg);
        }

        ++row_idx;
    }

    // Fourth pass: IME preedit overlay anchored at the viewport cursor cell.
    if( !marked_text.empty() && cursor.viewport_has_value ) {
        const double preedit_x = static_cast<double>(cursor.viewport_x) * cell_w;
        const double preedit_y = static_cast<double>(cursor.viewport_y) * cell_h;
        NSString *const marked_ns = [[NSString alloc] initWithBytes:marked_text.data()
                                                             length:marked_text.size()
                                                           encoding:NSUTF8StringEncoding];
        if( marked_ns != nil ) {
            const CGColorRef fg_cg = CreateCGColor(colors.foreground);
            const CGColorRef bg_cg = CreateCGColor(colors.background);
            NSDictionary<NSAttributedStringKey, id> *const attrs = @{
                NSFontAttributeName: fonts[0],
                (__bridge NSString *)kCTForegroundColorAttributeName: (__bridge id)fg_cg,
            };
            NSAttributedString *const attr_str = [[NSAttributedString alloc] initWithString:marked_ns attributes:attrs];
            const CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)attr_str);
            if( line != nullptr ) {
                const double width = std::max(cell_w, CTLineGetTypographicBounds(line, nullptr, nullptr, nullptr));
                CGContextSetFillColorWithColor(_ctx, bg_cg);
                CGContextFillRect(_ctx, CGRectMake(preedit_x, preedit_y, width, cell_h));
                CGContextSetTextMatrix(_ctx, CGAffineTransformMakeScale(1.0, -1.0));
                CGContextSetTextPosition(_ctx, preedit_x, preedit_y + baseline_offset);
                CTLineDraw(line, _ctx);
                CGContextSetFillColorWithColor(_ctx, fg_cg);
                CGContextFillRect(_ctx, CGRectMake(preedit_x, (preedit_y + cell_h) - 1.5, width, 1.5));
                CFRelease(line);
            }
            CGColorRelease(fg_cg);
            CGColorRelease(bg_cg);
        }
    }

    CGContextRestoreGState(_ctx);
    ghostty_render_state_clean(m_RenderState);
    return true;
}

void GhosttyVTAdapter::OnWritePtyTrampoline([[maybe_unused]] GhosttyTerminal _terminal,
                                            void *_userdata,
                                            const uint8_t *_data,
                                            size_t _len)
{
    if( _userdata == nullptr || _data == nullptr || _len == 0 )
        return;
    // Called from libghostty-vt's Zig code: an exception (std::bad_alloc) must not unwind through it.
    try {
        auto *self = static_cast<GhosttyVTAdapter *>(_userdata);
        if( self->m_HasPendingWritePtyUserRoute ) {
            self->m_PendingPasteOutput.append(reinterpret_cast<const char *>(_data), _len);
            return;
        }
        if( g_ActiveFeedEvents != nullptr ) {
            g_ActiveFeedEvents->terminal_replies.emplace_back(reinterpret_cast<const char *>(_data), _len);
        }
    } catch( ... ) {
    }
}

void GhosttyVTAdapter::OnBellTrampoline([[maybe_unused]] GhosttyTerminal _terminal, [[maybe_unused]] void *_userdata)
{
    if( g_ActiveFeedEvents != nullptr )
        ++g_ActiveFeedEvents->bell_count;
}

void GhosttyVTAdapter::OnTitleChangedTrampoline(GhosttyTerminal _terminal, [[maybe_unused]] void *_userdata)
{
    if( g_ActiveFeedEvents == nullptr )
        return;
    // Called from libghostty-vt's Zig code: an exception (std::bad_alloc) must not unwind through it.
    try {
        GhosttyString title{};
        if( ghostty_terminal_get(_terminal, GHOSTTY_TERMINAL_DATA_TITLE, &title) == GHOSTTY_SUCCESS &&
            title.ptr != nullptr ) {
            g_ActiveFeedEvents->title.emplace(reinterpret_cast<const char *>(title.ptr), title.len);
        }
        else {
            g_ActiveFeedEvents->title.emplace();
        }
    } catch( ... ) {
    }
}

void GhosttyVTAdapter::OnRenderHoldTrampoline([[maybe_unused]] GhosttyTerminal _terminal, void *_userdata, bool _held)
{
    if( auto *self = static_cast<GhosttyVTAdapter *>(_userdata); self != nullptr )
        self->m_RenderHeld = _held;
    if( g_ActiveFeedEvents != nullptr )
        g_ActiveFeedEvents->render_hold = _held;
}

bool GhosttyVTAdapter::OnSizeTrampoline([[maybe_unused]] GhosttyTerminal _terminal,
                                        void *_userdata,
                                        GhosttySizeReportSize *_out_size)
{
    if( _userdata == nullptr || _out_size == nullptr )
        return false;
    const auto *self = static_cast<const GhosttyVTAdapter *>(_userdata);
    _out_size->rows = self->m_Rows;
    _out_size->columns = self->m_Cols;
    _out_size->cell_width = PixelDimension(self->m_CellWidthPt, self->m_BackingScale);
    _out_size->cell_height = PixelDimension(self->m_CellHeightPt, self->m_BackingScale);
    return true;
}

void GhosttyVTAdapter::EmitUserInputUnlocked(std::string_view _bytes)
{
    if( _bytes.empty() )
        return;
    std::function<void(std::span<const std::byte>)> cb;
    {
        const std::lock_guard lock(m_Mutex);
        if( m_Terminal != nullptr ) {
            GhosttyTerminalScrollViewport req{};
            req.tag = GHOSTTY_TERMINAL_SCROLL_VIEWPORT_BOTTOM;
            ghostty_terminal_scroll_viewport(m_Terminal, req);
        }
        cb = m_Callbacks.on_user_input;
    }
    if( cb )
        cb({reinterpret_cast<const std::byte *>(_bytes.data()), _bytes.size()});
}

bool GhosttyVTAdapter::UpdateRenderStateLocked(bool _respect_hold)
{
    bool begin_ok = false;
    {
        const std::lock_guard lock(m_Mutex);
        if( m_Terminal == nullptr || m_RenderState == nullptr )
            return false;
        if( _respect_hold && m_RenderHeld )
            return true;
        begin_ok = ghostty_render_state_begin_update(m_RenderState, m_Terminal) == GHOSTTY_SUCCESS;
    }
    if( !begin_ok )
        return false;
    return ghostty_render_state_end_update(m_RenderState) == GHOSTTY_SUCCESS;
}

std::string GhosttyVTAdapter::ReadGrapheme(GhosttyRenderStateRowCells _cells)
{
    uint32_t len = 0;
    if( ghostty_render_state_row_cells_get(_cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_GRAPHEMES_LEN, &len) !=
            GHOSTTY_SUCCESS ||
        len == 0 ) {
        return {};
    }

    uint8_t stack_buf[64];
    GhosttyBuffer buf = {.ptr = stack_buf, .cap = sizeof(stack_buf), .len = 0};
    GhosttyResult rc =
        ghostty_render_state_row_cells_get(_cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_GRAPHEMES_UTF8, &buf);
    if( rc == GHOSTTY_OUT_OF_SPACE && buf.len > 0 ) {
        std::string heap(buf.len, '\0');
        GhosttyBuffer heap_buf = {
            .ptr = reinterpret_cast<uint8_t *>(heap.data()),
            .cap = heap.size(),
            .len = 0,
        };
        rc = ghostty_render_state_row_cells_get(_cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_GRAPHEMES_UTF8, &heap_buf);
        if( rc == GHOSTTY_SUCCESS ) {
            heap.resize(heap_buf.len);
            return heap;
        }
        return {};
    }
    if( rc != GHOSTTY_SUCCESS || buf.len == 0 )
        return {};
    return {reinterpret_cast<const char *>(stack_buf), buf.len};
}

void GhosttyVTAdapter::RebuildStyledFonts()
{
    NSFont *const base = m_Font != nil ? m_Font : [NSFont monospacedSystemFontOfSize:13.0 weight:NSFontWeightRegular];
    NSFontManager *const fm = NSFontManager.sharedFontManager;
    NSFont *const bold = [fm convertFont:base toHaveTrait:NSBoldFontMask];
    NSFont *const italic = [fm convertFont:base toHaveTrait:NSItalicFontMask];
    NSFont *const bold_italic = [fm convertFont:bold != nil ? bold : base toHaveTrait:NSItalicFontMask];
    m_StyledFonts = {
        base,
        bold != nil ? bold : base,
        italic != nil ? italic : base,
        bold_italic != nil ? bold_italic : base,
    };
}

} // namespace nc::term::ghostty

#endif // defined(DAS_ENABLE_GHOSTTY) && DAS_ENABLE_GHOSTTY
