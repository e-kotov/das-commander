// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "Tests.h"

#include <GhosttyBackend.h>

#if defined(DAS_ENABLE_GHOSTTY) && DAS_ENABLE_GHOSTTY
#include <GhosttyVTAdapter.h>
#include <GhosttyView.h>
#include <Settings.h>

#include <Carbon/Carbon.h>
#include <IOKit/hidsystem/IOLLEvent.h>
#endif

#include <algorithm>
#include <cstddef>
#include <cstdint>
#include <cstdlib>
#include <memory>
#include <optional>
#include <span>
#include <string>
#include <string_view>
#include <vector>

#pragma clang diagnostic ignored "-Wframe-larger-than="

using namespace nc::term;

#define PREFIX "nc::term::GhosttyBackend "

TEST_CASE(PREFIX "ResolveTerminalBackendForBuild honors compile flag, env override, config, and default")
{
    // Clean builds without DAS_ENABLE_GHOSTTY always stay on Legacy regardless of config or env.
    CHECK(ResolveTerminalBackendForBuild("ghostty", std::nullopt, false, false) == TerminalBackend::Legacy);
    CHECK(ResolveTerminalBackendForBuild("ghostty", "ghostty", false, true) == TerminalBackend::Legacy);
    CHECK(ResolveTerminalBackendForBuild("default", "1", false, true) == TerminalBackend::Legacy);

    // Compiled in with default OFF: opt-in via config or env.
    CHECK(ResolveTerminalBackendForBuild("default", std::nullopt, true, false) == TerminalBackend::Legacy);
    CHECK(ResolveTerminalBackendForBuild("", std::nullopt, true, false) == TerminalBackend::Legacy);
    CHECK(ResolveTerminalBackendForBuild("legacy", std::nullopt, true, false) == TerminalBackend::Legacy);
    CHECK(ResolveTerminalBackendForBuild("ghostty", std::nullopt, true, false) == TerminalBackend::Ghostty);
    CHECK(ResolveTerminalBackendForBuild("  GHOSTTY ", std::nullopt, true, false) == TerminalBackend::Ghostty);
    CHECK(ResolveTerminalBackendForBuild("legacy", "ghostty", true, false) == TerminalBackend::Ghostty);
    CHECK(ResolveTerminalBackendForBuild("legacy", "1", true, false) == TerminalBackend::Ghostty);
    CHECK(ResolveTerminalBackendForBuild("ghostty", "0", true, false) == TerminalBackend::Legacy);
    CHECK(ResolveTerminalBackendForBuild("ghostty", "legacy", true, false) == TerminalBackend::Legacy);

    // Compiled in with default ON (e.g. CI testing build): Ghostty by default, still switchable to Legacy.
    CHECK(ResolveTerminalBackendForBuild("default", std::nullopt, true, true) == TerminalBackend::Ghostty);
    CHECK(ResolveTerminalBackendForBuild("", std::nullopt, true, true) == TerminalBackend::Ghostty);
    CHECK(ResolveTerminalBackendForBuild("legacy", std::nullopt, true, true) == TerminalBackend::Legacy);
    CHECK(ResolveTerminalBackendForBuild("default", "legacy", true, true) == TerminalBackend::Legacy);
    CHECK(ResolveTerminalBackendForBuild("legacy", "invalid-token", true, true) == TerminalBackend::Legacy);
    CHECK(ResolveTerminalBackendForBuild("unknown-value", std::nullopt, true, true) == TerminalBackend::Ghostty);
}

TEST_CASE(PREFIX "Compile-time backend availability matches build flag")
{
    if( const char *enabled = std::getenv("DAS_ENABLE_GHOSTTY") )
        CHECK(IsGhosttyBackendCompiledIn() == (std::string_view{enabled} == "1"));
    if( const char *enabled = std::getenv("DAS_GHOSTTY_DEFAULT_BACKEND") )
        CHECK(IsGhosttyBackendDefault() == (std::string_view{enabled} == "1"));
    CHECK(ResolveTerminalBackend("default", std::nullopt) ==
          (IsGhosttyBackendDefault() ? TerminalBackend::Ghostty : TerminalBackend::Legacy));
#if defined(DAS_ENABLE_GHOSTTY) && DAS_ENABLE_GHOSTTY
    CHECK(IsGhosttyBackendCompiledIn());
    CHECK(ResolveTerminalBackend("ghostty", std::nullopt) == TerminalBackend::Ghostty);
    CHECK(ResolveTerminalBackend("legacy", std::nullopt) == TerminalBackend::Legacy);
#else
    CHECK(!IsGhosttyBackendCompiledIn());
    CHECK(!IsGhosttyBackendDefault());
    CHECK(ResolveTerminalBackend("ghostty", "ghostty") == TerminalBackend::Legacy);
#endif
}

#if defined(DAS_ENABLE_GHOSTTY) && DAS_ENABLE_GHOSTTY

namespace {

using namespace nc::term::ghostty;

class TestSettings final : public Settings
{
public:
    TestSettings()
    {
        font = [NSFont fontWithName:@"Menlo-Regular" size:13.0];
        if( font == nil )
            font = [NSFont monospacedSystemFontOfSize:13.0 weight:NSFontWeightRegular];
        fg = [NSColor colorWithSRGBRed:0.80 green:0.84 blue:0.88 alpha:1.0];
        bold_fg = [NSColor colorWithSRGBRed:0.95 green:0.97 blue:1.0 alpha:1.0];
        bg = [NSColor colorWithSRGBRed:0.05 green:0.07 blue:0.09 alpha:1.0];
        selection = [NSColor colorWithSRGBRed:0.12 green:0.23 blue:0.37 alpha:1.0];
        cursor = [NSColor colorWithSRGBRed:0.35 green:0.65 blue:1.0 alpha:1.0];
        ansi[0] = NSColor.blackColor;
        ansi[1] = [NSColor colorWithSRGBRed:0.90 green:0.20 blue:0.20 alpha:1.0];
        ansi[2] = [NSColor colorWithSRGBRed:0.20 green:0.80 blue:0.30 alpha:1.0];
        ansi[3] = [NSColor colorWithSRGBRed:0.85 green:0.75 blue:0.15 alpha:1.0];
        ansi[4] = [NSColor colorWithSRGBRed:0.25 green:0.50 blue:0.95 alpha:1.0];
        ansi[5] = [NSColor colorWithSRGBRed:0.75 green:0.35 blue:0.85 alpha:1.0];
        ansi[6] = [NSColor colorWithSRGBRed:0.20 green:0.75 blue:0.80 alpha:1.0];
        ansi[7] = NSColor.whiteColor;
        ansi[8] = [NSColor colorWithWhite:0.40 alpha:1.0];
        ansi[9] = [NSColor colorWithSRGBRed:1.0 green:0.40 blue:0.40 alpha:1.0];
        ansi[10] = [NSColor colorWithSRGBRed:0.40 green:1.0 blue:0.50 alpha:1.0];
        ansi[11] = [NSColor colorWithSRGBRed:1.0 green:0.90 blue:0.35 alpha:1.0];
        ansi[12] = [NSColor colorWithSRGBRed:0.45 green:0.70 blue:1.0 alpha:1.0];
        ansi[13] = [NSColor colorWithSRGBRed:0.90 green:0.55 blue:1.0 alpha:1.0];
        ansi[14] = [NSColor colorWithSRGBRed:0.45 green:0.90 blue:0.95 alpha:1.0];
        ansi[15] = [NSColor colorWithWhite:0.95 alpha:1.0];
    }

    [[nodiscard]] NSFont *Font() const override { return font; }
    [[nodiscard]] NSColor *ForegroundColor() const override { return fg; }
    [[nodiscard]] NSColor *BoldForegroundColor() const override { return bold_fg; }
    [[nodiscard]] NSColor *BackgroundColor() const override { return bg; }
    [[nodiscard]] NSColor *SelectionColor() const override { return selection; }
    [[nodiscard]] NSColor *CursorColor() const override { return cursor; }
    [[nodiscard]] NSColor *AnsiColor0() const override { return ansi[0]; }
    [[nodiscard]] NSColor *AnsiColor1() const override { return ansi[1]; }
    [[nodiscard]] NSColor *AnsiColor2() const override { return ansi[2]; }
    [[nodiscard]] NSColor *AnsiColor3() const override { return ansi[3]; }
    [[nodiscard]] NSColor *AnsiColor4() const override { return ansi[4]; }
    [[nodiscard]] NSColor *AnsiColor5() const override { return ansi[5]; }
    [[nodiscard]] NSColor *AnsiColor6() const override { return ansi[6]; }
    [[nodiscard]] NSColor *AnsiColor7() const override { return ansi[7]; }
    [[nodiscard]] NSColor *AnsiColor8() const override { return ansi[8]; }
    [[nodiscard]] NSColor *AnsiColor9() const override { return ansi[9]; }
    [[nodiscard]] NSColor *AnsiColorA() const override { return ansi[10]; }
    [[nodiscard]] NSColor *AnsiColorB() const override { return ansi[11]; }
    [[nodiscard]] NSColor *AnsiColorC() const override { return ansi[12]; }
    [[nodiscard]] NSColor *AnsiColorD() const override { return ansi[13]; }
    [[nodiscard]] NSColor *AnsiColorE() const override { return ansi[14]; }
    [[nodiscard]] NSColor *AnsiColorF() const override { return ansi[15]; }
    [[nodiscard]] int MaxFPS() const override { return 60; }
    [[nodiscard]] nc::term::CursorMode CursorMode() const override { return cursor_mode; }
    [[nodiscard]] bool HideScrollbar() const override { return false; }
    int StartChangesObserving(std::function<void()> /*_callback*/) override { return 0; }
    void StopChangesObserving(int /*_ticket*/) override {}

    NSFont *font = nil;
    NSColor *fg = nil;
    NSColor *bold_fg = nil;
    NSColor *bg = nil;
    NSColor *selection = nil;
    NSColor *cursor = nil;
    NSColor *ansi[16] = {};
    nc::term::CursorMode cursor_mode = nc::term::CursorMode::SteadyBar;
};

} // namespace

TEST_CASE(PREFIX "GhosttyVTAdapter colors, cursor modes, scrollback, alt-screen, and resize")
{
    @autoreleasepool {
        GhosttyVTAdapter adapter(20, 4, 8.0, 16.0, 2.0);
        REQUIRE(adapter.IsValid());

        TestSettings settings;
        settings.cursor_mode = nc::term::CursorMode::SteadyUnderline;
        adapter.ApplySettings(settings);

        // DECSCUSR reset restores Settings default cursor style & blink.
        adapter.FeedOutput("\x1b[0 q\x1b[2;5H");
        const auto cur = adapter.CaptureCursor();
        CHECK(cur.visible);
        CHECK(cur.in_viewport);
        CHECK(cur.x == 4);
        CHECK(cur.y == 1);
        CHECK(cur.style == GHOSTTY_CURSOR_STYLE_UNDERLINE);
        CHECK(!cur.blinking);

        // Scrollback + user-input vs terminal-reply separation.
        std::string user_input;
        std::string terminal_reply;
        adapter.SetCallbacks({
            .on_user_input =
                [&](std::span<const std::byte> _b) {
                    user_input.append(reinterpret_cast<const char *>(_b.data()), _b.size());
                },
            .on_terminal_reply =
                [&](std::span<const std::byte> _b) {
                    terminal_reply.append(reinterpret_cast<const char *>(_b.data()), _b.size());
                },
        });

        adapter.FeedOutput("\x1b[2J\x1b[H");
        for( int i = 1; i <= 10; ++i )
            adapter.FeedOutput("row-" + std::to_string(i) + (i < 10 ? "\r\n" : ""));

        CHECK(adapter.Scrollbar().total == 10);
        CHECK(adapter.IsViewportAtBottom());
        CHECK(!adapter.HandleScrollWheel(-4, CGPointMake(10.0, 10.0)));
        CHECK(!adapter.IsViewportAtBottom());

        // DSR emits terminal reply without scrolling or marking user input.
        adapter.FeedOutput("\x1b[6n");
        CHECK(!adapter.IsViewportAtBottom());
        CHECK(user_input.empty());
        CHECK(!terminal_reply.empty());

        // User keypress scrolls back to bottom and emits on_user_input.
        CHECK(adapter.EncodeKeyEvent({
            .action = GHOSTTY_KEY_ACTION_PRESS,
            .mac_key_code = kVK_ANSI_A,
            .utf8 = "a",
            .unshifted_codepoint = 'a',
        }));
        CHECK(adapter.IsViewportAtBottom());
        CHECK(user_input == "a");

        // Alternate screen DEC 1007 wheel -> arrow keys, primary buffer intact after exit.
        user_input.clear();
        adapter.FeedOutput("\x1b[?1049hALT");
        CHECK(adapter.IsAlternateScreen());
        CHECK(adapter.HandleScrollWheel(-2, CGPointMake(10.0, 10.0)));
        CHECK(user_input == "\x1b[A\x1b[A");
        adapter.FeedOutput("\x1b[?1049l");
        CHECK(!adapter.IsAlternateScreen());
        CHECK(adapter.ViewportText().find("row-10") != std::string::npos);

        // Resize + XTWINOPS / mode 2048 size report.
        terminal_reply.clear();
        adapter.FeedOutput("\x1b[?2048h");
        CHECK(terminal_reply == "\x1b[48;4;20;128;320t");
        terminal_reply.clear();
        CHECK(adapter.Resize(30, 8, 8.0, 16.0, 2.0));
        CHECK(adapter.Cols() == 30);
        CHECK(adapter.Rows() == 8);
        CHECK(terminal_reply == "\x1b[48;8;30;256;480t");
    }
}

TEST_CASE(PREFIX "GhosttyVTAdapter selection modes, IME, paste, and flipped/unflipped rendering")
{
    @autoreleasepool {
        GhosttyVTAdapter adapter(30, 6, 8.0, 16.0, 1.0);
        REQUIRE(adapter.IsValid());

        TestSettings settings;
        adapter.ApplySettings(settings);

        std::string user_input;
        adapter.SetCallbacks({
            .on_user_input =
                [&](std::span<const std::byte> _b) {
                    user_input.append(reinterpret_cast<const char *>(_b.data()), _b.size());
                },
        });

        adapter.FeedOutput("alpha beta_word gamma\r\nsecond line here");

        // Word selection.
        REQUIRE(adapter.SelectWordAtViewport(8, 0));
        CHECK(adapter.HasSelection());
        const auto word_sel = adapter.SelectedText();
        REQUIRE(word_sel.has_value());
        CHECK(*word_sel == "beta_word");

        // Drag selection across two rows.
        adapter.SetDragSelection(0, 6, 1, 5);
        CHECK(adapter.HasSelection());
        const auto drag_sel = adapter.SelectedText();
        REQUIRE(drag_sel.has_value());
        CHECK(*drag_sel == "beta_word gamma\nsecond");

        // Line selection.
        REQUIRE(adapter.SelectLineAtViewport(1));
        const auto line_sel = adapter.SelectedText();
        REQUIRE(line_sel.has_value());
        CHECK(*line_sel == "second line here");

        // Select all.
        adapter.SelectAll();
        const auto all_sel = adapter.SelectedText();
        REQUIRE(all_sel.has_value());
        CHECK(all_sel->find("alpha beta_word gamma") != std::string::npos);
        CHECK(all_sel->find("second line here") != std::string::npos);

        adapter.ClearSelection();
        CHECK(!adapter.HasSelection());

        // Unsafe paste rejected when unbracketed, and allowed when bracketed (?2004h).
        user_input.clear();
        CHECK(adapter.Paste("line1\nline2", false) == GHOSTTY_REJECTED);
        CHECK(user_input.empty());
        adapter.FeedOutput("\x1b[?2004h");
        CHECK(adapter.IsModeEnabled(GHOSTTY_MODE_BRACKETED_PASTE));
        CHECK(adapter.Paste("hello\nworld", false) == GHOSTTY_SUCCESS);
        CHECK(user_input == "\x1b[200~hello\nworld\x1b[201~");

        // Committing preedit remains keyboard input even while bracketed paste is enabled.
        adapter.SetMarkedText("かな", NSMakeRange(0, 2));
        CHECK(adapter.HasMarkedText());
        user_input.clear();
        CHECK(adapter.CommitText("仮名"));
        CHECK(!adapter.HasMarkedText());
        CHECK(user_input == "仮名");
        CHECK(adapter.IsModeEnabled(GHOSTTY_MODE_BRACKETED_PASTE));

        // Offscreen render works in both unflipped (CGBitmapContext) and flipped (NSView) modes.
        adapter.FeedOutput("\x1b[2J\x1b[H\x1b[48;2;240;10;20m \x1b[0mX");
        const size_t width_px = size_t{30} * 8;
        const size_t height_px = size_t{6} * 16;
        std::vector<uint8_t> pixels(width_px * height_px * 4, 0);
        const CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        const CGContextRef ctx = CGBitmapContextCreate(
            pixels.data(), width_px, height_px, 8, width_px * 4, cs, kCGImageAlphaPremultipliedLast);
        REQUIRE(ctx != nullptr);

        CHECK(adapter.RenderToContext(
            ctx, CGRectMake(0.0, 0.0, static_cast<CGFloat>(width_px), static_cast<CGFloat>(height_px)), true, true));
        const size_t top_cell_offset = ((size_t{8} * width_px) + 4) * 4;
        CHECK(pixels[top_cell_offset + 0] >= 235);
        CHECK(pixels[top_cell_offset + 1] <= 15);
        CHECK(pixels[top_cell_offset + 2] <= 25);

        // Pre-flip the bitmap context like a flipped NSView and verify row 0 still lands at the top of the bitmap.
        std::ranges::fill(pixels, uint8_t{0});
        CGContextSaveGState(ctx);
        CGContextTranslateCTM(ctx, 0.0, static_cast<CGFloat>(height_px));
        CGContextScaleCTM(ctx, 1.0, -1.0);
        CHECK(adapter.RenderToContext(
            ctx,
            CGRectMake(0.0, 0.0, static_cast<CGFloat>(width_px), static_cast<CGFloat>(height_px)),
            true,
            true,
            true));
        CGContextRestoreGState(ctx);
        CHECK(pixels[top_cell_offset + 0] >= 235);
        CHECK(pixels[top_cell_offset + 1] <= 15);
        CHECK(pixels[top_cell_offset + 2] <= 25);

        CGContextRelease(ctx);
        CGColorSpaceRelease(cs);
    }
}

TEST_CASE(PREFIX "NCGhosttyTermView resizes, tracks IME preedit, and copies selection")
{
    @autoreleasepool {
        [NSApplication sharedApplication];

        auto settings = std::make_shared<TestSettings>();
        NCGhosttyTermView *const view = [[NCGhosttyTermView alloc] initWithFrame:NSMakeRect(0.0, 0.0, 640.0, 320.0)
                                                                        settings:settings];
        REQUIRE(view != nil);
        REQUIRE(view.adapter.IsValid());
        CHECK(view.cols > 20);
        CHECK(view.rows > 5);
        CHECK(view.isFlipped == YES);
        CHECK(view.acceptsFirstResponder == YES);

        int resized_cols = 0;
        int resized_rows = 0;
        view.onScreenResized = [&](int _sx, int _sy) {
            resized_cols = _sx;
            resized_rows = _sy;
        };

        std::string user_bytes;
        [view setCallbacks:{
                               .on_user_input =
                                   [&](std::span<const std::byte> _b) {
                                       user_bytes.append(reinterpret_cast<const char *>(_b.data()), _b.size());
                                   },
                           }];

        [view setFrameSize:NSMakeSize(800.0, 480.0)];
        CHECK(resized_cols == view.cols);
        CHECK(resized_rows == view.rows);
        CHECK(resized_cols > 40);
        CHECK(resized_rows > 10);

        // NSTextInputClient marked text lifecycle and asynchronous text insertion.
        [view setMarkedText:@"にほん" selectedRange:NSMakeRange(0, 3) replacementRange:NSMakeRange(NSNotFound, 0)];
        CHECK(view.hasMarkedText == YES);
        CHECK(view.markedRange.length == 3);
        [view insertText:@"日本語" replacementRange:NSMakeRange(NSNotFound, 0)];
        CHECK(view.hasMarkedText == NO);
        CHECK(user_bytes == "日本語");

        // Output feed + Select All + Clear.
        const std::string_view sample = "ghostty-view-ok";
        [view feedOutput:{reinterpret_cast<const std::byte *>(sample.data()), sample.size()}];
        CHECK(view.adapter.ViewportText().find("ghostty-view-ok") != std::string::npos);

        [view selectAll:nil];
        CHECK(view.adapter.HasSelection());
        const auto selected = view.adapter.SelectedText();
        REQUIRE(selected.has_value());
        CHECK(selected->find("ghostty-view-ok") != std::string::npos);
        [view deselectAll:nil];
        CHECK(!view.adapter.HasSelection());

        [view clearCallbacks];
    }
}

TEST_CASE(PREFIX "GhosttyVTAdapter occupied viewport rows and prompt-line display checks")
{
    @autoreleasepool {
        GhosttyVTAdapter adapter(30, 8, 8.0, 16.0, 1.0);
        REQUIRE(adapter.IsValid());

        TestSettings settings;
        adapter.ApplySettings(settings);

        // Fresh single-line prompt: 1 occupied row, clean prompt snapshot.
        adapter.FeedOutput("DC> ");
        CHECK(adapter.OccupiedViewportRows() == 1);
        const PromptLineSnapshot prompt_snap = adapter.CapturePromptLine();
        REQUIRE(prompt_snap.valid);
        CHECK(prompt_snap.cursor_x == 4);
        CHECK(prompt_snap.cursor_y == 0);
        CHECK(GhosttyVTAdapter::IsPromptLineClean(prompt_snap, adapter.CapturePromptLine()));

        // Partial typing dirties the prompt; erasing restores clean state.
        adapter.FeedOutput("ls");
        CHECK(!GhosttyVTAdapter::IsPromptLineClean(prompt_snap, adapter.CapturePromptLine()));
        adapter.FeedOutput("\b \b\b \b");
        CHECK(GhosttyVTAdapter::IsPromptLineClean(prompt_snap, adapter.CapturePromptLine()));

        // Cursor returned to prompt start with text still to the right must remain dirty.
        adapter.FeedOutput("abc\x1b[3D");
        CHECK(!GhosttyVTAdapter::IsPromptLineClean(prompt_snap, adapter.CapturePromptLine()));
        adapter.FeedOutput("\x1b[K");
        CHECK(GhosttyVTAdapter::IsPromptLineClean(prompt_snap, adapter.CapturePromptLine()));

        // Right-aligned prompt tail (e.g. zsh RPROMPT) is preserved across type + erase.
        adapter.FeedOutput("\x1b[2J\x1b[HDC> \x1b[1;28HRPR\x1b[1;5H");
        const PromptLineSnapshot rprompt_snap = adapter.CapturePromptLine();
        REQUIRE(rprompt_snap.valid);
        CHECK(GhosttyVTAdapter::IsPromptLineClean(rprompt_snap, adapter.CapturePromptLine()));
        adapter.FeedOutput("x");
        CHECK(!GhosttyVTAdapter::IsPromptLineClean(rprompt_snap, adapter.CapturePromptLine()));
        adapter.FeedOutput("\b \b");
        CHECK(GhosttyVTAdapter::IsPromptLineClean(rprompt_snap, adapter.CapturePromptLine()));

        // Width change fallback: blank tail remains clean, non-blank tail is dirty.
        REQUIRE(adapter.Resize(40, 8, 8.0, 16.0, 1.0));
        adapter.FeedOutput("\x1b[2J\x1b[HDC> ");
        CHECK(GhosttyVTAdapter::IsPromptLineClean(prompt_snap, adapter.CapturePromptLine()));
        adapter.FeedOutput("x\x1b[1D");
        CHECK(!GhosttyVTAdapter::IsPromptLineClean(prompt_snap, adapter.CapturePromptLine()));

        // Occupied row sizing tracks text, cursor position, and non-default background rows.
        adapter.FeedOutput("\x1b[2J\x1b[Hline1\r\nline2\r\nline3");
        CHECK(adapter.OccupiedViewportRows() == 3);
        adapter.FeedOutput("\x1b[1;1H");
        CHECK(adapter.OccupiedViewportRows() == 3);
        adapter.FeedOutput("\x1b[5;1H\x1b[41m \x1b[0m\x1b[1;1H");
        CHECK(adapter.OccupiedViewportRows() == 5);
        adapter.FeedOutput("\x1b[2J\x1b[H");
        CHECK(adapter.OccupiedViewportRows() == 1);

        // Alternate screen always occupies the full viewport; leaving restores primary sizing.
        adapter.FeedOutput("\x1b[?1049hALT");
        CHECK(adapter.OccupiedViewportRows() == 8);
        adapter.FeedOutput("\x1b[?1049l");
        CHECK(adapter.OccupiedViewportRows() == 1);

        // Scrollback fills the full viewport and scrolling away invalidates prompt-line capture.
        for( int i = 1; i <= 12; ++i )
            adapter.FeedOutput("row-" + std::to_string(i) + (i < 12 ? "\r\n" : ""));
        CHECK(adapter.OccupiedViewportRows() == 8);
        adapter.ScrollTop();
        CHECK(!adapter.CapturePromptLine().valid);
        CHECK(!GhosttyVTAdapter::IsPromptLineClean(prompt_snap, adapter.CapturePromptLine()));
    }
}

TEST_CASE(PREFIX "NCGhosttyTermView bottom-anchored occupied rows and overlapped tracking areas")
{
    @autoreleasepool {
        [NSApplication sharedApplication];

        auto settings = std::make_shared<TestSettings>();
        NCGhosttyTermView *const view = [[NCGhosttyTermView alloc] initWithFrame:NSMakeRect(0.0, 0.0, 400.0, 200.0)
                                                                        settings:settings];
        REQUIRE(view != nil);
        REQUIRE(view.adapter.IsValid());
        REQUIRE(view.rows >= 6);

        // Top-attached by default.
        CHECK(!view.attachToBottom);
        CHECK(view.topPaddingRowsForContent == 0);
        CHECK(view.terminalRenderRect.origin.y == Catch::Approx(view.contentInsets.top));

        // Bottom-attached anchors occupied primary rows to the bottom of the grid.
        const std::string_view one_line = "\x1b[2J\x1b[H\x1b[48;2;240;10;20m \x1b[0m";
        [view feedOutput:{reinterpret_cast<const std::byte *>(one_line.data()), one_line.size()}];
        view.attachToBottom = true;
        CHECK(view.topPaddingRowsForContent == view.rows - 1);
        const double expected_y_1 = view.contentInsets.top + (static_cast<double>(view.rows - 1) * view.charHeight);
        CHECK(view.terminalRenderRect.origin.y == Catch::Approx(expected_y_1));

        // Additional occupied rows shift the origin upward row by row.
        const std::string_view two_more = "\r\nsecond\r\nthird";
        [view feedOutput:{reinterpret_cast<const std::byte *>(two_more.data()), two_more.size()}];
        CHECK(view.topPaddingRowsForContent == view.rows - 3);
        const double expected_y_3 = view.contentInsets.top + (static_cast<double>(view.rows - 3) * view.charHeight);
        CHECK(view.terminalRenderRect.origin.y == Catch::Approx(expected_y_3));

        // Overflowing into scrollback removes top padding so the full viewport is used.
        const std::string_view next_line = "\r\nscroll-line";
        for( int i = 0; i < view.rows + 4; ++i )
            [view feedOutput:{reinterpret_cast<const std::byte *>(next_line.data()), next_line.size()}];
        CHECK(view.topPaddingRowsForContent == 0);
        CHECK(view.terminalRenderRect.origin.y == Catch::Approx(view.contentInsets.top));

        // Overlapped mode restricts cursor tracking to the exposed bottom strip.
        CHECK(view.trackingAreas.count == 1);
        view.overlapped = true;
        view.nonOverlappedHeight = 0.0;
        CHECK(view.trackingAreas.count == 0);
        view.nonOverlappedHeight = 48.0;
        REQUIRE(view.trackingAreas.count == 1);
        const NSRect tracking_rect = view.trackingAreas.firstObject.rect;
        CHECK(tracking_rect.origin.y == Catch::Approx(view.bounds.size.height - 48.0));
        CHECK(tracking_rect.size.height == Catch::Approx(48.0));
        view.overlapped = false;
        CHECK(view.trackingAreas.count == 1);
    }
}

TEST_CASE(PREFIX "NCGhosttyTermView keeps mouse press and release reports balanced when Option changes mid-click")
{
    @autoreleasepool {
        [NSApplication sharedApplication];

        auto settings = std::make_shared<TestSettings>();
        NCGhosttyTermView *const view = [[NCGhosttyTermView alloc] initWithFrame:NSMakeRect(0.0, 0.0, 640.0, 320.0)
                                                                        settings:settings];
        REQUIRE(view != nil);
        std::string user_bytes;
        [view setCallbacks:{
                               .on_user_input =
                                   [&](std::span<const std::byte> _b) {
                                       user_bytes.append(reinterpret_cast<const char *>(_b.data()), _b.size());
                                   },
                           }];
        const std::string_view enable_sgr_tracking = "\x1b[?1002;1006h";
        [view feedOutput:{reinterpret_cast<const std::byte *>(enable_sgr_tracking.data()), enable_sgr_tracking.size()}];
        REQUIRE(view.adapter.IsMouseTrackingEnabled());

        const auto make_mouse = [](NSEventType _type, NSEventModifierFlags _mods) {
            return [NSEvent mouseEventWithType:_type
                                      location:NSMakePoint(40, 40)
                                 modifierFlags:_mods
                                     timestamp:0
                                  windowNumber:0
                                       context:nil
                                   eventNumber:1
                                    clickCount:1
                                      pressure:1.0f];
        };

        // A forwarded press must be followed by a forwarded release, even if Option is held by then.
        [view mouseDown:make_mouse(NSEventTypeLeftMouseDown, 0)];
        CHECK(user_bytes.starts_with("\x1b[<0;"));
        CHECK(user_bytes.ends_with('M'));
        user_bytes.clear();
        [view mouseUp:make_mouse(NSEventTypeLeftMouseUp, NSEventModifierFlagOption)];
        CHECK(user_bytes.starts_with("\x1b[<"));
        CHECK(user_bytes.ends_with('m'));

        // A press bypassed with Option must not produce an orphan release once Option is let go.
        user_bytes.clear();
        [view otherMouseDown:make_mouse(NSEventTypeOtherMouseDown, NSEventModifierFlagOption)];
        CHECK(user_bytes.empty());
        [view otherMouseUp:make_mouse(NSEventTypeOtherMouseUp, 0)];
        CHECK(user_bytes.empty());

        [view clearCallbacks];
    }
}

TEST_CASE(PREFIX "GhosttyVTAdapter draws a filled block cursor across both columns of a wide character")
{
    @autoreleasepool {
        GhosttyVTAdapter adapter(4, 2, 8.0, 16.0, 1.0);
        REQUIRE(adapter.IsValid());
        TestSettings settings;
        settings.cursor_mode = nc::term::CursorMode::SteadyBlock;
        adapter.ApplySettings(settings);
        adapter.ApplyCursorMode(nc::term::CursorMode::SteadyBlock);

        adapter.FeedOutput("\xE4\xB8\xAD\x1b[1;1H"); // U+4E2D, then put the cursor back on it.
        const CursorSnapshot cursor = adapter.CaptureCursor();
        REQUIRE(cursor.visible);
        REQUIRE(cursor.x == 0);
        REQUIRE(cursor.y == 0);

        const size_t width_px = size_t{4} * 8;
        const size_t height_px = size_t{2} * 16;
        std::vector<uint8_t> pixels(width_px * height_px * 4, 0);
        const CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        const CGContextRef ctx = CGBitmapContextCreate(
            pixels.data(), width_px, height_px, 8, width_px * 4, cs, kCGImageAlphaPremultipliedLast);
        REQUIRE(ctx != nullptr);
        CHECK(adapter.RenderToContext(
            ctx, CGRectMake(0.0, 0.0, static_cast<CGFloat>(width_px), static_cast<CGFloat>(height_px)), true, true));

        // TestSettings' cursor color is sRGB (0.35, 0.65, 1.0); sample the top corners of both columns.
        const auto is_cursor_color = [&](size_t _x, size_t _y) {
            const size_t offset = ((_y * width_px) + _x) * 4;
            return pixels[offset + 0] >= 80 && pixels[offset + 0] <= 100 && pixels[offset + 1] >= 155 &&
                   pixels[offset + 1] <= 175 && pixels[offset + 2] >= 245;
        };
        CHECK(is_cursor_color(1, 1));
        CHECK(is_cursor_color(14, 1));
        CHECK(!is_cursor_color(20, 1));

        CGContextRelease(ctx);
        CGColorSpaceRelease(cs);
    }
}

TEST_CASE(PREFIX "GhosttyVTAdapter reports the clicked cell with fractional cell widths")
{
    @autoreleasepool {
        // 7.8 pt cells at 2x are 15.6 px, which libghostty-vt's encoder rounds to 16 px per cell.
        GhosttyVTAdapter adapter(100, 4, 7.8, 16.0, 2.0);
        REQUIRE(adapter.IsValid());
        std::string user_input;
        adapter.SetCallbacks({
            .on_user_input =
                [&](std::span<const std::byte> _b) {
                    user_input.append(reinterpret_cast<const char *>(_b.data()), _b.size());
                },
        });
        adapter.FeedOutput("\x1b[?1000;1006h");
        REQUIRE(adapter.IsMouseTrackingEnabled());

        // The middle of column 50 (0-based), row 0.
        const CGPoint point = CGPointMake((50.0 * 7.8) + 3.9, 8.0);
        CHECK(adapter.HandleMouseEvent(GHOSTTY_MOUSE_ACTION_PRESS, GHOSTTY_MOUSE_BUTTON_LEFT, 0, point, true));
        CHECK(user_input == "\x1b[<0;51;1M");

        user_input.clear();
        CHECK(adapter.HandleScrollWheel(-1, point));
        CHECK(user_input == "\x1b[<64;51;1M");

        // Points past the grid still land on its last cell.
        user_input.clear();
        CHECK(adapter.HandleMouseEvent(
            GHOSTTY_MOUSE_ACTION_RELEASE, GHOSTTY_MOUSE_BUTTON_LEFT, 0, CGPointMake(5000.0, 5000.0), false));
        CHECK(user_input == "\x1b[<0;100;4m");
    }
}

TEST_CASE(PREFIX "GhosttyVTAdapter Option+Left/Right sends ESC b / ESC f for word movement")
{
    @autoreleasepool {
        GhosttyVTAdapter adapter(80, 24, 8.0, 16.0, 1.0);
        REQUIRE(adapter.IsValid());

        std::string user_input;
        adapter.SetCallbacks({
            .on_user_input =
                [&](std::span<const std::byte> _b) {
                    user_input.append(reinterpret_cast<const char *>(_b.data()), _b.size());
                },
        });

        auto send_arrow = [&](unsigned short _key_code,
                              NSEventModifierFlags _flags,
                              GhosttyOptionAsAlt _opt,
                              GhosttyKeyAction _action = GHOSTTY_KEY_ACTION_PRESS) {
            user_input.clear();
            CHECK(adapter.EncodeKeyEvent(
                {
                    .action = _action,
                    .mac_key_code = _key_code,
                    .modifier_flags = _flags,
                },
                _opt));
            return user_input;
        };

        CHECK(send_arrow(kVK_LeftArrow, 0, GHOSTTY_OPTION_AS_ALT_FALSE) == "\x1b[D");
        CHECK(send_arrow(kVK_RightArrow, 0, GHOSTTY_OPTION_AS_ALT_FALSE) == "\x1b[C");
        CHECK(send_arrow(kVK_LeftArrow, NSEventModifierFlagOption, GHOSTTY_OPTION_AS_ALT_FALSE) == "\033b");
        CHECK(send_arrow(kVK_RightArrow, NSEventModifierFlagOption, GHOSTTY_OPTION_AS_ALT_FALSE) == "\033f");
        CHECK(send_arrow(kVK_LeftArrow,
                         NSEventModifierFlagOption,
                         GHOSTTY_OPTION_AS_ALT_FALSE,
                         GHOSTTY_KEY_ACTION_REPEAT) == "\033b");
        CHECK(send_arrow(kVK_RightArrow,
                         NSEventModifierFlagOption,
                         GHOSTTY_OPTION_AS_ALT_FALSE,
                         GHOSTTY_KEY_ACTION_REPEAT) == "\033f");
        CHECK(send_arrow(kVK_LeftArrow, NSEventModifierFlagOption, GHOSTTY_OPTION_AS_ALT_TRUE) == "\033b");
        CHECK(send_arrow(kVK_RightArrow, NSEventModifierFlagOption, GHOSTTY_OPTION_AS_ALT_TRUE) == "\033f");
        CHECK(send_arrow(kVK_LeftArrow,
                         NSEventModifierFlagOption | NSEventModifierFlagShift,
                         GHOSTTY_OPTION_AS_ALT_FALSE) == "\x1b[1;4D");
        CHECK(send_arrow(kVK_RightArrow,
                         NSEventModifierFlagOption | NSEventModifierFlagShift,
                         GHOSTTY_OPTION_AS_ALT_FALSE) == "\x1b[1;4C");

        // Application cursor keys mode.
        adapter.FeedOutput("\x1b[?1h");
        CHECK(send_arrow(kVK_LeftArrow, 0, GHOSTTY_OPTION_AS_ALT_FALSE) == "\x1bOD");
        CHECK(send_arrow(kVK_RightArrow, 0, GHOSTTY_OPTION_AS_ALT_FALSE) == "\x1bOC");
        CHECK(send_arrow(kVK_LeftArrow, NSEventModifierFlagOption, GHOSTTY_OPTION_AS_ALT_FALSE) == "\033b");
        CHECK(send_arrow(kVK_RightArrow, NSEventModifierFlagOption, GHOSTTY_OPTION_AS_ALT_FALSE) == "\033f");

        // Kitty keyboard protocol active: Option+Left/Right must NOT be rewritten to ESC b / ESC f.
        adapter.FeedOutput("\x1b[>1u");
        const std::string kitty_left_press =
            send_arrow(kVK_LeftArrow, NSEventModifierFlagOption, GHOSTTY_OPTION_AS_ALT_FALSE, GHOSTTY_KEY_ACTION_PRESS);
        const std::string kitty_right_press = send_arrow(
            kVK_RightArrow, NSEventModifierFlagOption, GHOSTTY_OPTION_AS_ALT_FALSE, GHOSTTY_KEY_ACTION_PRESS);
        const std::string kitty_left_repeat = send_arrow(
            kVK_LeftArrow, NSEventModifierFlagOption, GHOSTTY_OPTION_AS_ALT_FALSE, GHOSTTY_KEY_ACTION_REPEAT);
        const std::string kitty_right_repeat = send_arrow(
            kVK_RightArrow, NSEventModifierFlagOption, GHOSTTY_OPTION_AS_ALT_FALSE, GHOSTTY_KEY_ACTION_REPEAT);
        CHECK(kitty_left_press != "\033b");
        CHECK(kitty_right_press != "\033f");
        CHECK(kitty_left_repeat != "\033b");
        CHECK(kitty_right_repeat != "\033f");

        // Popping Kitty keyboard protocol restores legacy ESC b / ESC f rewriting.
        adapter.FeedOutput("\x1b[<u");
        CHECK(send_arrow(kVK_LeftArrow, NSEventModifierFlagOption, GHOSTTY_OPTION_AS_ALT_FALSE) == "\033b");
        CHECK(send_arrow(kVK_RightArrow, NSEventModifierFlagOption, GHOSTTY_OPTION_AS_ALT_FALSE) == "\033f");
    }
}

#endif // defined(DAS_ENABLE_GHOSTTY) && DAS_ENABLE_GHOSTTY
