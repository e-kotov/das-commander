// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "Tests.h"
#include <Viewer/PreviewTiming.h>
#include <Viewer/QuickLookMountRelease.h>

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

TEST_CASE("Unmount releases displayed Quick Look content without cancelling a different request")
{
    using Release = QuickLookMountRelease;
    CHECK(QuickLookReleaseForMount("/Volumes/Sample/a.pdf", "/tmp/b.pdf", "/Volumes/Sample") ==
          Release::DisplayedOnly);
    CHECK(QuickLookReleaseForMount("/Volumes/Sample/a.pdf", "", "/Volumes/Sample/") == Release::DisplayedOnly);
    CHECK(QuickLookReleaseForMount("/tmp/b.pdf", "/Volumes/Sample/a.pdf", "/Volumes/Sample") ==
          Release::PendingAndDisplayed);
    CHECK(QuickLookReleaseForMount("/Volumes/Sample/a.pdf", "/Volumes/Sample/c.pdf", "/Volumes/Sample") ==
          Release::PendingAndDisplayed);
    CHECK(QuickLookReleaseForMount("/Volumes/Sample Other/a.pdf", "/tmp/b.pdf", "/Volumes/Sample") == Release::Keep);
    CHECK(QuickLookReleaseForMount("", "", "/Volumes/Sample") == Release::Keep);
}

} // namespace ViewerPreviewTimingTests
