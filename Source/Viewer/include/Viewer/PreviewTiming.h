// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#pragma once

#include "Modes.h"
#include <chrono>
#include <optional>
#include <string_view>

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

// Quick Look draws some kinds in a helper that takes a while to start on first use. Resting the cursor on
// such a file warms that helper with a tiny stand-in file of our own, so the first real preview is fast.
// The user's file is never read.
enum class PreviewEngine : uint8_t {
    None,
    Office // Word, Excel and PowerPoint share one previewer.
};
inline constexpr std::chrono::milliseconds WarmupRestDelay{250};
// Helpers cool down after a few idle minutes; warm again at most this often.
inline constexpr std::chrono::seconds WarmupInterval{90};
inline constexpr auto PrepareOfficePreviewsKey = "viewer.prepareOfficePreviews";

[[nodiscard]] PreviewEngine PreviewEngineForPath(std::string_view _path) noexcept;

struct WarmupCheck {
    bool enabled = false;
    bool low_power = false;
    bool native_host = false;
    // The cursor was moved by a key press or a click, not by opening a folder or launching.
    bool user_initiated = false;
    PreviewEngine engine = PreviewEngine::None;
    // The mode the Viewer would open the file in.
    std::optional<ViewMode> mode;
    // Time since this engine was last warmed; empty if never.
    std::optional<std::chrono::nanoseconds> since_last_warmup;
};
[[nodiscard]] bool ShouldWarmPreview(const WarmupCheck &_check) noexcept;

} // namespace nc::viewer
