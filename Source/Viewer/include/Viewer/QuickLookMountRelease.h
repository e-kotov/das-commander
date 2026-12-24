// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#pragma once

#include <cstdint>
#include <optional>
#include <string_view>

namespace nc::viewer {

enum class QuickLookMountRelease : std::uint8_t {
    Keep,
    DisplayedOnly,
    PendingAndDisplayed
};

constexpr bool QuickLookPathUnderMount(std::string_view _path, std::string_view _mount) noexcept
{
    if( _path.empty() || _mount.empty() )
        return false;
    while( _mount.size() > 1 && _mount.back() == '/' )
        _mount.remove_suffix(1);
    if( _mount == "/" )
        return _path.starts_with('/');
    return _path == _mount ||
           (_path.size() > _mount.size() && _path.starts_with(_mount) && _path[_mount.size()] == '/');
}

// A debounced request may point elsewhere while Quick Look still holds the displayed file.
// Preserve an unrelated pending request, but cancel any request aimed at the departing volume.
constexpr QuickLookMountRelease QuickLookReleaseForMount(std::string_view _displayed,
                                                         std::string_view _pending_native,
                                                         std::string_view _mount) noexcept
{
    if( QuickLookPathUnderMount(_pending_native, _mount) )
        return QuickLookMountRelease::PendingAndDisplayed;
    if( QuickLookPathUnderMount(_displayed, _mount) )
        return QuickLookMountRelease::DisplayedOnly;
    return QuickLookMountRelease::Keep;
}

// Gallery tabs retain a cursor when detached. Replay it on attach even if it did not move.
constexpr std::optional<int> QuickLookGalleryReplayCursor(bool _attached, bool _has_model, int _cursor) noexcept
{
    if( _attached && _has_model && _cursor >= 0 )
        return _cursor;
    return std::nullopt;
}

} // namespace nc::viewer
