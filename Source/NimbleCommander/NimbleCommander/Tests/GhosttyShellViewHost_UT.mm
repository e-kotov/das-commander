// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "Tests.h"

#include <NimbleCommander/States/Terminal/GhosttyShellViewHost.h>
#include <Term/GhosttyBackend.h>
#include <Term/Settings.h>

#if defined(DAS_ENABLE_GHOSTTY) && DAS_ENABLE_GHOSTTY
#include <cstddef>
#include <string_view>
#endif

#pragma clang diagnostic ignored "-Wframe-larger-than="

#define PREFIX "NCGhosttyShellViewHost "

#if defined(DAS_ENABLE_GHOSTTY) && DAS_ENABLE_GHOSTTY

namespace {

void FeedText(NCGhosttyShellViewHost *_host, std::string_view _text)
{
    [_host feedChildOutput:{reinterpret_cast<const std::byte *>(_text.data()), _text.size()}];
}

} // namespace

TEST_CASE(PREFIX "Bottom-gap sizing, overlapped tracking, prompt checks, resize, and callback teardown")
{
    @autoreleasepool {
        [NSApplication sharedApplication];

        int resized_cols = 0;
        int resized_rows = 0;
        int reply_count = 0;

        nc::term::GhosttyShellCallbacks cbs = {
            .on_user_input = {},
            .on_terminal_reply = [&](std::span<const std::byte> /*_bytes*/) { ++reply_count; },
            .on_title_changed = {},
            .on_screen_resized =
                [&](int _sx, int _sy) {
                    resized_cols = _sx;
                    resized_rows = _sy;
                },
        };

        NCGhosttyShellViewHost *const host =
            [NCGhosttyShellViewHost createWithFrame:NSMakeRect(0.0, 0.0, 480.0, 240.0)
                                           settings:nc::term::DefaultSettings::SharedDefaultSettings()
                                          callbacks:std::move(cbs)];
        REQUIRE(host != nil);
        REQUIRE(host.view != nil);
        CHECK(host.font != nil);
        CHECK(host.cols > 20);
        CHECK(host.rows >= 6);
        CHECK(host.charHeight > 0.0);

        // Bottom-anchored gap calculations match container height minus top offset and inset.
        host.attachToBottom = true;
        CHECK(host.attachToBottom);
        CHECK([host bottomGapForLines:0 inContainerHeight:240.0] == Catch::Approx(0.0));
        const double expected_one_line_gap =
            240.0 - (static_cast<double>(host.rows - 1) * host.charHeight) - host.contentInsets.top;
        CHECK([host bottomGapForLines:1 inContainerHeight:240.0] == Catch::Approx(expected_one_line_gap));
        CHECK([host bottomGapForLines:(host.rows + 5)
                    inContainerHeight:240.0] == Catch::Approx(host.view.bounds.size.height));

        // Overlapped cursor tracking area updates cleanly.
        host.overlapped = true;
        host.nonOverlappedHeight = 0.0;
        CHECK(host.view.trackingAreas.count == 0);
        host.nonOverlappedHeight = expected_one_line_gap;
        REQUIRE(host.view.trackingAreas.count == 1);
        CHECK(host.view.trackingAreas.firstObject.rect.size.height == Catch::Approx(expected_one_line_gap));

        // Prompt-line snapshot detects partial edits, restores on erase, and catches text right of cursor.
        FeedText(host, "DC> ");
        [host capturePromptSnapshot];
        CHECK([host isPromptLineClean]);
        FeedText(host, "ls");
        CHECK(![host isPromptLineClean]);
        FeedText(host, "\b \b\b \b");
        CHECK([host isPromptLineClean]);
        FeedText(host, "abc\x1b[3D");
        CHECK(![host isPromptLineClean]);

        // Terminal replies and resize notifications fire before teardown.
        FeedText(host, "\x1b[5n");
        CHECK(reply_count >= 1);
        [host.view setFrameSize:NSMakeSize(640.0, 360.0)];
        CHECK(resized_cols == host.cols);
        CHECK(resized_rows == host.rows);

        // Clearing callbacks suppresses all further host notifications during teardown.
        const int replies_before_clear = reply_count;
        const int cols_before_clear = resized_cols;
        const int rows_before_clear = resized_rows;
        [host clearCallbacks];
        FeedText(host, "\x1b[5n");
        [host.view setFrameSize:NSMakeSize(400.0, 200.0)];
        CHECK(reply_count == replies_before_clear);
        CHECK(resized_cols == cols_before_clear);
        CHECK(resized_rows == rows_before_clear);
    }
}

#else

TEST_CASE(PREFIX "Returns nil when built without libghostty-vt so callers fall back to legacy")
{
    @autoreleasepool {
        NCGhosttyShellViewHost *const host =
            [NCGhosttyShellViewHost createWithFrame:NSMakeRect(0.0, 0.0, 480.0, 240.0)
                                           settings:nc::term::DefaultSettings::SharedDefaultSettings()
                                          callbacks:{}];
        CHECK(host == nil);
    }
}

#endif // defined(DAS_ENABLE_GHOSTTY) && DAS_ENABLE_GHOSTTY
