// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#pragma once

#include "GhosttyBackend.h"

#if defined(DAS_ENABLE_GHOSTTY) && DAS_ENABLE_GHOSTTY

#include "CursorMode.h"
#include "Settings.h"

#include <Cocoa/Cocoa.h>
#include <CoreGraphics/CoreGraphics.h>
#include <ghostty/vt.h>

#include <array>
#include <cstddef>
#include <cstdint>
#include <functional>
#include <mutex>
#include <optional>
#include <span>
#include <string>
#include <string_view>
#include <vector>

namespace nc::term::ghostty {

struct KeyInput {
    GhosttyKeyAction action = GHOSTTY_KEY_ACTION_PRESS;
    uint16_t mac_key_code = 0;
    NSEventModifierFlags modifier_flags = 0;
    NSEventModifierFlags consumed_modifier_flags = 0;
    std::string utf8;
    uint32_t unshifted_codepoint = 0;
};

struct CursorSnapshot {
    bool visible = false;
    bool blinking = false;
    bool in_viewport = false;
    bool wide_tail = false;
    uint16_t x = 0;
    uint16_t y = 0;
    GhosttyCursorStyle style = GHOSTTY_CURSOR_STYLE_BLOCK;
};

struct CellSnapshot {
    std::string utf8;
    GhosttyColorRgb fg{};
    GhosttyColorRgb bg{};
    GhosttyStyleFlags flags = 0;
    GhosttyCellWide wide = GHOSTTY_CELL_WIDE_NARROW;
    bool selected = false;
    bool default_fg = true;
};

struct PromptLineSnapshot {
    bool valid = false;
    int cursor_x = 0;
    int cursor_y = 0;
    std::vector<std::string> tail_cells;
};

struct AdapterCallbacks {
    // User-initiated bytes (keyboard, IME commit, paste, mouse, alt-screen scroll arrows).
    // Routes to ShellTask::WriteChildInput AND marks TypedAtPrompt in ShellState.
    std::function<void(std::span<const std::byte>)> on_user_input;

    // Terminal-generated VT replies (DA, DSR, XTWINOPS, mode 2048).
    // Routes directly to ShellTask::WriteChildInput WITHOUT marking TypedAtPrompt or scrolling.
    std::function<void(std::span<const std::byte>)> on_terminal_reply;

    std::function<void()> on_bell;
    std::function<void(std::string_view)> on_title_changed;
    std::function<void(bool)> on_render_hold_changed;
};

// Native libghostty-vt adapter bridging libghostty-vt 1.0.2 with Das Commander's
// AppKit/CoreText rendering, Settings/CursorMode types, macOS key/IME events, and ShellTask PTY
// separation.
class GhosttyVTAdapter
{
public:
    GhosttyVTAdapter(uint16_t _cols,
                     uint16_t _rows,
                     double _cell_width_pt = 8.0,
                     double _cell_height_pt = 16.0,
                     double _backing_scale = 2.0);
    GhosttyVTAdapter(const GhosttyVTAdapter &) = delete;
    ~GhosttyVTAdapter();

    GhosttyVTAdapter &operator=(const GhosttyVTAdapter &) = delete;

    [[nodiscard]] bool IsValid() const noexcept;

    void SetCallbacks(AdapterCallbacks _callbacks);
    void ApplySettings(const nc::term::Settings &_settings);
    void ApplyCursorMode(nc::term::CursorMode _mode);
    void SetFont(NSFont *_font);
    void SetScrollbackMaxBytes(size_t _max_bytes);
    void SetResizePullScrollback(bool _pull);

    // VT stream ingestion (safe to call from ShellTask's background I/O queue).
    void FeedOutput(std::span<const std::byte> _bytes);
    void FeedOutput(std::string_view _bytes);

    // Geometry & resize.
    bool Resize(uint16_t _cols, uint16_t _rows, double _cell_width_pt, double _cell_height_pt, double _backing_scale);
    [[nodiscard]] uint16_t Cols() const;
    [[nodiscard]] uint16_t Rows() const;

    // Scrollback & screen state.
    [[nodiscard]] GhosttyTerminalScrollbar Scrollbar() const;
    [[nodiscard]] bool IsAlternateScreen() const;
    [[nodiscard]] bool IsViewportAtBottom() const;
    [[nodiscard]] bool IsModeEnabled(GhosttyMode _mode) const;
    [[nodiscard]] bool IsMouseTrackingEnabled() const;
    [[nodiscard]] bool IsRenderHeld() const;
    [[nodiscard]] std::string Title() const;

    void ScrollTop();
    void ScrollBottom();
    void ScrollDelta(intptr_t _rows);
    void ScrollToRow(size_t _row);

    // Wheel routing: mouse-tracked wheel -> alternate screen arrows (DEC 1007) -> primary scrollback.
    // Returns true if bytes were emitted to the PTY, false if the local viewport scrolled instead.
    bool HandleScrollWheel(int _delta_rows, CGPoint _point_pt);

    // Keyboard & IME seam (macOS Carbon keyCodes + NSEventModifierFlags + NSTextInputClient preedit).
    [[nodiscard]] static GhosttyKey GhosttyKeyFromMacKeyCode(uint16_t _mac_key_code) noexcept;
    [[nodiscard]] static GhosttyMods GhosttyModsFromNSEventFlags(NSEventModifierFlags _flags) noexcept;
    [[nodiscard]] static GhosttyColorRgb ColorFromNSColor(NSColor *_color);

    bool EncodeKeyEvent(const KeyInput &_input, GhosttyOptionAsAlt _option_as_alt = GHOSTTY_OPTION_AS_ALT_FALSE);

    void SetMarkedText(std::string_view _utf8, NSRange _selected_range);
    void UnmarkText();
    bool CommitText(std::string_view _utf8);
    [[nodiscard]] bool HasMarkedText() const;
    [[nodiscard]] std::string MarkedText() const;
    [[nodiscard]] CGRect MarkedTextRect(CGPoint _view_origin_pt) const;

    // Clipboard paste (uses ghostty_terminal_paste; respects mode 2004 and unsafe-paste checks).
    GhosttyResult Paste(std::string_view _utf8, bool _allow_unsafe = true);

    // Mouse reporting (uses GhosttyMouseEncoder synced from terminal state).
    bool HandleMouseEvent(GhosttyMouseAction _action,
                          std::optional<GhosttyMouseButton> _button,
                          GhosttyMods _mods,
                          CGPoint _point_pt,
                          bool _any_button_pressed);

    // Selection & text formatting.
    bool SelectWordAtViewport(uint16_t _col, uint32_t _row);
    bool SelectLineAtViewport(uint32_t _row);
    void SetDragSelection(size_t _anchor_abs_row, uint16_t _anchor_col, size_t _active_abs_row, uint16_t _active_col);
    void SelectAll();
    void ClearSelection();
    [[nodiscard]] bool HasSelection() const;
    [[nodiscard]] std::optional<std::string> SelectedText();
    [[nodiscard]] std::string ViewportText();

    // Render-state inspection & CoreGraphics/CoreText rendering.
    [[nodiscard]] int OccupiedViewportRows(bool _respect_hold = false);
    [[nodiscard]] PromptLineSnapshot CapturePromptLine();
    [[nodiscard]] static bool IsPromptLineClean(const PromptLineSnapshot &_captured,
                                                const PromptLineSnapshot &_current) noexcept;
    [[nodiscard]] CursorSnapshot CaptureCursor();
    [[nodiscard]] std::optional<CellSnapshot> CaptureCell(uint16_t _col, uint16_t _row);
    bool RenderToContext(CGContextRef _ctx,
                         CGRect _bounds,
                         bool _is_focused,
                         bool _cursor_blink_visible,
                         bool _context_is_flipped = false);

private:
    struct DragSelection {
        size_t anchor_row = 0;
        uint16_t anchor_col = 0;
        size_t active_row = 0;
        uint16_t active_col = 0;
        bool line_mode = false;
    };

    static void OnWritePtyTrampoline(GhosttyTerminal _terminal, void *_userdata, const uint8_t *_data, size_t _len);
    static void OnBellTrampoline(GhosttyTerminal _terminal, void *_userdata);
    static void OnTitleChangedTrampoline(GhosttyTerminal _terminal, void *_userdata);
    static void OnRenderHoldTrampoline(GhosttyTerminal _terminal, void *_userdata, bool _held);
    static bool OnSizeTrampoline(GhosttyTerminal _terminal, void *_userdata, GhosttySizeReportSize *_out_size);

    void EmitUserInputUnlocked(std::string_view _bytes);
    bool UpdateRenderStateLocked(bool _respect_hold);
    [[nodiscard]] static std::string ReadGrapheme(GhosttyRenderStateRowCells _cells);
    [[nodiscard]] std::optional<std::string> FormatTerminalPlainLocked(const GhosttySelection *_selection) const;
    [[nodiscard]] static bool IsCellInDragSelection(const DragSelection &_sel, size_t _abs_row, uint16_t _col) noexcept;
    void RebuildStyledFonts();

    // Lock ordering: m_RenderMutex (if needed) must always be acquired before m_Mutex.
    mutable std::mutex m_RenderMutex;
    mutable std::mutex m_Mutex;

    GhosttyTerminal m_Terminal = nullptr;
    GhosttyRenderState m_RenderState = nullptr;
    GhosttyRenderStateRowIterator m_RowIterator = nullptr;
    GhosttyRenderStateRowCells m_RowCells = nullptr;
    GhosttyKeyEncoder m_KeyEncoder = nullptr;
    GhosttyKeyEvent m_KeyEvent = nullptr;
    GhosttyMouseEncoder m_MouseEncoder = nullptr;
    GhosttyMouseEvent m_MouseEvent = nullptr;

    AdapterCallbacks m_Callbacks;
    uint16_t m_Cols = 80;
    uint16_t m_Rows = 24;
    double m_CellWidthPt = 8.0;
    double m_CellHeightPt = 16.0;
    double m_BackingScale = 2.0;
    bool m_RenderHeld = false;
    bool m_HasPendingWritePtyUserRoute = false;
    std::string m_PendingPasteOutput;

    // Theme extras not stored inside Ghostty's 256-color palette.
    GhosttyColorRgb m_DefaultFg{.r = 255, .g = 255, .b = 255};
    GhosttyColorRgb m_BoldFg{.r = 255, .g = 255, .b = 255};
    GhosttyColorRgb m_SelectionColor{.r = 229, .g = 229, .b = 229};
    bool m_UseBoldFgOverride = false;
    std::array<GhosttyColorRgb, 256> m_DefaultPalette{};

    // AppKit fonts (0=regular, 1=bold, 2=italic, 3=bold+italic).
    NSFont *m_Font = nil;
    std::array<NSFont *, 4> m_StyledFonts = {nil, nil, nil, nil};

    // IME preedit state.
    std::string m_MarkedText;
    NSRange m_MarkedSelectedRange = NSMakeRange(0, 0);

    // Local drag / line / select-all selection overlay (independent of native word selection).
    std::optional<DragSelection> m_DragSelection;
    bool m_SelectAll = false;
};

} // namespace nc::term::ghostty

#endif // defined(DAS_ENABLE_GHOSTTY) && DAS_ENABLE_GHOSTTY
