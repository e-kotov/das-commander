// Copyright (C) 2026 Das Commander contributors. Subject to GNU General Public License version 3.
#pragma once

#include <algorithm>
#include <cerrno>
#include <fcntl.h>
#include <mutex>
#include <optional>
#include <unistd.h>
#include <vector>

namespace nc::term::detail {

template <class WriteLock>
std::optional<std::vector<char>> TryReadShellExitTail(int _fd, WriteLock &_write_lock)
{
    if( _fd < 0 )
        return std::vector<char>{};

    constexpr size_t limit = 256uz * 1024;
    constexpr size_t chunk = 8192;
    size_t used = 0;
    std::vector<char> tail;
    {
        const auto writer = std::unique_lock{_write_lock, std::try_to_lock};
        if( !writer.owns_lock() )
            return std::nullopt;

        const int flags = fcntl(_fd, F_GETFL);
        if( flags < 0 )
            return std::vector<char>{};
        tail.resize(limit);
        if( (flags & O_NONBLOCK) == 0 && fcntl(_fd, F_SETFL, flags | O_NONBLOCK) != 0 )
            return std::vector<char>{};

        // Cap attempts as well as bytes: EOF, EAGAIN or repeated EINTR must not delay exit indefinitely.
        for( unsigned attempt = 0; attempt < 64 && used < limit; ++attempt ) {
            const ssize_t read_size = read(_fd, tail.data() + used, std::min(chunk, limit - used));
            if( read_size > 0 )
                used += static_cast<size_t>(read_size);
            else if( read_size == 0 || errno != EINTR )
                break;
        }
        if( (flags & O_NONBLOCK) == 0 )
            fcntl(_fd, F_SETFL, flags);
    }

    tail.resize(used);
    return tail;
}

} // namespace nc::term::detail
