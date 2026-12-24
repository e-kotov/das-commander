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
    constexpr std::string_view mount = "/Volumes/Sample";
    constexpr std::string_view on_volume = "/Volumes/Sample/a.pdf";
    constexpr std::string_view other = "/tmp/b.pdf";
    CHECK(QuickLookReleaseForMount(on_volume, other, mount) == Release::DisplayedOnly);
    CHECK(QuickLookReleaseForMount(on_volume, "", "/Volumes/Sample/") == Release::DisplayedOnly);
    CHECK(QuickLookReleaseForMount(other, on_volume, mount) == Release::PendingAndDisplayed);
    CHECK(QuickLookReleaseForMount(on_volume, "/Volumes/Sample/c.pdf", mount) == Release::PendingAndDisplayed);
    CHECK(QuickLookReleaseForMount("/Volumes/Sample Other/a.pdf", other, mount) == Release::Keep);
    CHECK(QuickLookReleaseForMount("", "", mount) == Release::Keep);
}

TEST_CASE("Gallery reattachment replays unchanged selection and ignores detached or empty panels")
{
    CHECK(QuickLookGalleryReplayCursor(true, true, 3) == 3);
    CHECK_FALSE(QuickLookGalleryReplayCursor(false, true, 3).has_value());
    CHECK(QuickLookGalleryReplayCursor(true, true, 3) == 3);
    CHECK_FALSE(QuickLookGalleryReplayCursor(true, false, 3).has_value());
    CHECK_FALSE(QuickLookGalleryReplayCursor(true, true, -1).has_value());
}

} // namespace ViewerPreviewTimingTests
