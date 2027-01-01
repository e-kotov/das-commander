// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "Tests.h"
#include <Viewer/PreviewTiming.h>
#include <Config/ConfigImpl.h>
#include <Config/NonPersistentOverwritesStorage.h>
#include <Viewer/QuickLookMountRelease.h>
#include <future>
#include <memory>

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

static nc::config::ConfigImpl LoadingConfig(std::string_view _defaults)
{
    return nc::config::ConfigImpl{_defaults, std::make_shared<nc::config::NonPersistentOverwritesStorage>("{}")};
}

static qos_class_t QOSOfLoading(const nc::config::Config &_config)
{
    const auto qos = std::make_shared<std::promise<qos_class_t>>();
    auto result = qos->get_future();
    DispatchLoading(_config, [qos] { qos->set_value(qos_class_self()); });
    // Background work can be held back for a long time on a busy Mac.
    REQUIRE(result.wait_for(120s) == std::future_status::ready);
    return result.get();
}

TEST_CASE("Files the user waits for load above background priority unless low priority is chosen")
{
    const auto missing = LoadingConfig("{}");
    CHECK(QOSOfLoading(missing) == QOS_CLASS_USER_INITIATED);

    auto config = LoadingConfig(R"({"viewer":{"lowPriorityLoading":false}})");
    CHECK(QOSOfLoading(config) == QOS_CLASS_USER_INITIATED);
    config.Set(LowPriorityLoadingKey, true);
    CHECK(QOSOfLoading(config) == QOS_CLASS_BACKGROUND);
    config.Set(LowPriorityLoadingKey, false);
    CHECK(QOSOfLoading(config) == QOS_CLASS_USER_INITIATED);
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
