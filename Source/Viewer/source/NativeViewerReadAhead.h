// Copyright (C) 2026 Das Commander contributors. Subject to GNU General Public License version 3.
#pragma once

#include <algorithm>
#include <cstdint>

namespace nc::viewer {

struct NativeViewerReadAhead {
    uint64_t offset;
    int count;
};

inline NativeViewerReadAhead
NativeViewerReadAheadRange(uint64_t _offset, uint64_t _bytes_read, uint64_t _file_size, bool _backward) noexcept
{
    constexpr uint64_t limit = uint64_t{2} * 1024 * 1024;
    if( _bytes_read == 0 || _offset >= _file_size )
        return {.offset = _offset, .count = 0};
    if( _backward ) {
        const auto count = std::min({_offset, _bytes_read, limit});
        return {.offset = _offset - count, .count = static_cast<int>(count)};
    }
    const auto end = _offset + std::min(_bytes_read, _file_size - _offset);
    const auto count = std::min({_file_size - end, _bytes_read, limit});
    return {.offset = end, .count = static_cast<int>(count)};
}

} // namespace nc::viewer
