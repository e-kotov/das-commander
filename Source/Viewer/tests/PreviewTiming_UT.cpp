// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "Tests.h"
#include <Viewer/PreviewTiming.h>

namespace ViewerPreviewTimingTests {
using namespace nc::viewer;
using namespace std::chrono_literals;

TEST_CASE("The following Viewer opens a local file at once after the cursor rests")
{
    CHECK(FollowOpenDelay({.native_host = true, .key_repeat = false, .since_previous_step = {}}) == 0ns);
    CHECK(FollowOpenDelay({.native_host = true, .key_repeat = false, .since_previous_step = 150ms}) == 0ns);
    CHECK(FollowOpenDelay({.native_host = true, .key_repeat = false, .since_previous_step = 2s}) == 0ns);
}

TEST_CASE("The following Viewer waits while the cursor keeps moving")
{
    // Quick presses.
    CHECK(FollowOpenDelay({.native_host = true, .key_repeat = false, .since_previous_step = 149ms}) == FollowDebounce);
    // A held arrow key: the first auto-repeat comes after a long initial delay, so the pause alone
    // would let it open at once.
    CHECK(FollowOpenDelay({.native_host = true, .key_repeat = true, .since_previous_step = 500ms}) == FollowDebounce);
    // Remote and archive files always wait.
    CHECK(FollowOpenDelay({.native_host = false, .key_repeat = false, .since_previous_step = 5s}) == FollowDebounce);
    CHECK(FollowOpenDelay({.native_host = false, .key_repeat = false, .since_previous_step = {}}) == FollowDebounce);
}

TEST_CASE("A stale open hands over to the newest file without an extra wait")
{
    CHECK(FollowRetryDelay(true, 10ms) == 0ns);
    CHECK(FollowRetryDelay(false, 30ms) == 70ms);
    CHECK(FollowRetryDelay(false, 100ms) == 0ns);
    CHECK(FollowRetryDelay(false, 1s) == 0ns);
}

TEST_CASE("Office files share one previewer engine")
{
    CHECK(PreviewEngineForPath("/a/report.docx") == PreviewEngine::Office);
    CHECK(PreviewEngineForPath("/a/REPORT.DOCX") == PreviewEngine::Office);
    CHECK(PreviewEngineForPath("/a/sheet.xlsx") == PreviewEngine::Office);
    CHECK(PreviewEngineForPath("/a/slides.pptx") == PreviewEngine::Office);
    CHECK(PreviewEngineForPath("/a/old.doc") == PreviewEngine::Office);
    CHECK(PreviewEngineForPath("/a/paper.pdf") == PreviewEngine::None);
    CHECK(PreviewEngineForPath("/a/notes.md") == PreviewEngine::None);
    CHECK(PreviewEngineForPath("/a.docx/file") == PreviewEngine::None);
    CHECK(PreviewEngineForPath("/a/docx") == PreviewEngine::None);
}

TEST_CASE("Preview warm-up runs only when it can help and has no side effects")
{
    const WarmupCheck ok{.enabled = true,
                         .low_power = false,
                         .native_host = true,
                         .user_initiated = true,
                         .engine = PreviewEngine::Office,
                         .mode = ViewMode::Preview,
                         .since_last_warmup = {}};
    CHECK(ShouldWarmPreview(ok));
    CHECK(ShouldWarmPreview([&] {
        auto c = ok;
        c.since_last_warmup = WarmupInterval;
        return c;
    }()));

    auto off = ok;
    off.enabled = false;
    CHECK(!ShouldWarmPreview(off));

    auto low_power = ok;
    low_power.low_power = true;
    CHECK(!ShouldWarmPreview(low_power));

    auto remote = ok;
    remote.native_host = false;
    CHECK(!ShouldWarmPreview(remote));

    // The cursor placed by launching the app or opening a folder.
    auto automatic = ok;
    automatic.user_initiated = false;
    CHECK(!ShouldWarmPreview(automatic));

    auto other_kind = ok;
    other_kind.engine = PreviewEngine::None;
    CHECK(!ShouldWarmPreview(other_kind));

    // A Word file set to open as Text or Hex never needs Quick Look.
    auto text = ok;
    text.mode = ViewMode::Text;
    CHECK(!ShouldWarmPreview(text));
    auto undecided = ok;
    undecided.mode = std::nullopt;
    CHECK(!ShouldWarmPreview(undecided));

    auto recent = ok;
    recent.since_last_warmup = WarmupInterval - 1s;
    CHECK(!ShouldWarmPreview(recent));
}

} // namespace ViewerPreviewTimingTests
