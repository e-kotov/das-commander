// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include <Viewer/PreviewTiming.h>
#include <Utility/PathManip.h>
#include <algorithm>
#include <array>
#include <cctype>
#include <string>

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

PreviewEngine PreviewEngineForPath(std::string_view _path) noexcept
{
    // Apple's Office previewer draws these. Warming it with a Word file measurably sped up the first
    // .docx, .doc and .xlsx preview; the other extensions are assumed to share it.
    static constexpr std::array<std::string_view, 12> office = {
        "doc", "docm", "docx", "dotx", "ppsx", "ppt", "pptm", "pptx", "xls", "xlsb", "xlsm", "xlsx"};
    std::string ext{utility::PathManip::Extension(utility::PathManip::Filename(_path))};
    std::ranges::transform(ext, ext.begin(), [](unsigned char _c) { return static_cast<char>(std::tolower(_c)); });
    if( std::ranges::binary_search(office, ext) )
        return PreviewEngine::Office;
    return PreviewEngine::None;
}

bool ShouldWarmPreview(const WarmupCheck &_check) noexcept
{
    if( !_check.enabled || _check.low_power || !_check.native_host || !_check.user_initiated )
        return false;
    if( _check.engine == PreviewEngine::None || _check.mode != ViewMode::Preview )
        return false;
    return !_check.since_last_warmup || *_check.since_last_warmup >= WarmupInterval;
}

} // namespace nc::viewer
