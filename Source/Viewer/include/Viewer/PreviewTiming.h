// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#pragma once

#include "Modes.h"
#include <Base/dispatch_cpp.h>
#include <chrono>
#include <optional>
#include <sys/qos.h>
#include <utility>

namespace nc::config {
class Config;
}

namespace nc::viewer {

// The Viewer in the opposite panel follows the file cursor. A file on the native file system (including
// mounted network shares) opens at once when the cursor has rested. Opening waits until the cursor has
// been still for FollowDebounce while it keeps moving (a held arrow key, quick presses) and for files on
// remote connections and in archives.
inline constexpr std::chrono::milliseconds FollowDebounce{100};
inline constexpr std::chrono::milliseconds FollowQuietPeriod{150};

struct FollowStep {
    // The file is on the native file system, not on a remote connection or in an archive.
    bool native_host = false;
    // The step came from an auto-repeated key press.
    bool key_repeat = false;
    // Time since the previous cursor step; empty for the first step.
    std::optional<std::chrono::nanoseconds> since_previous_step;
};

// Zero to open at once, otherwise how long to wait for further steps.
[[nodiscard]] std::chrono::nanoseconds FollowOpenDelay(const FollowStep &_step) noexcept;

// When an open finishes after the cursor has moved on, the delay before opening the newest file.
// An immediate step opens at once; a debounced one waits for the rest of its debounce.
[[nodiscard]] std::chrono::nanoseconds FollowRetryDelay(bool _step_was_immediate,
                                                        std::chrono::nanoseconds _since_last_step) noexcept;

// Files the user is waiting to see load at normal priority. macOS can hold low-priority work back for many
// seconds while the Mac is busy, so loading at low priority is only an option.
inline constexpr auto LowPriorityLoadingKey = "viewer.lowPriorityLoading";
[[nodiscard]] qos_class_t LoadingQOS(const nc::config::Config &_config);

// Runs _block off the main thread at the priority the user has chosen for loading files.
template <class T>
void DispatchLoading(const nc::config::Config &_config, T _block)
{
    dispatch_async(dispatch_get_global_queue(LoadingQOS(_config), 0), std::move(_block));
}

} // namespace nc::viewer
