// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include <Viewer/PreviewTiming.h>
#include <algorithm>

namespace nc::viewer {

std::chrono::nanoseconds FollowOpenDelay(const FollowStep &_step) noexcept
{
    const bool rested = !_step.since_previous_step || *_step.since_previous_step >= FollowQuietPeriod;
    if( _step.native_host && !_step.key_repeat && rested )
        return std::chrono::nanoseconds{0};
    return FollowDebounce;
}

std::chrono::nanoseconds FollowRetryDelay(bool _step_was_immediate, std::chrono::nanoseconds _since_last_step) noexcept
{
    if( _step_was_immediate )
        return std::chrono::nanoseconds{0};
    return std::max(std::chrono::nanoseconds{0}, std::chrono::nanoseconds{FollowDebounce} - _since_last_step);
}

} // namespace nc::viewer
