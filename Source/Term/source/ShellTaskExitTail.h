// Copyright (C) 2026 Das Commander contributors. Subject to GNU General Public License version 3.
#pragma once

#include <algorithm>
#include <atomic>
#include <cerrno>
#include <chrono>
#include <cstdint>
#include <fcntl.h>
#include <functional>
#include <mutex>
#include <optional>
#include <unistd.h>
#include <vector>

namespace nc::term::detail {

struct ExitDrainRetryHooks {
    static constexpr int64_t DefaultDelayNs = 2'000'000;
    std::atomic<int64_t> delay_ns{DefaultDelayNs};
    std::atomic<unsigned> force_contention_attempts{0};
    std::atomic<bool> has_callback{false};
    std::mutex callback_mutex;
    std::function<void()> on_scheduled;

    static ExitDrainRetryHooks &Instance() noexcept
    {
        static auto *const hooks = new ExitDrainRetryHooks{};
        return *hooks;
    }
};

[[nodiscard]] inline bool ConsumeForcedExitDrainContention() noexcept
{
    auto &attempts = ExitDrainRetryHooks::Instance().force_contention_attempts;
    unsigned current = attempts.load(std::memory_order_relaxed);
    while( current > 0 ) {
        if( attempts.compare_exchange_weak(
                current, current - 1, std::memory_order_acq_rel, std::memory_order_relaxed) )
            return true;
    }
    return false;
}

inline int64_t ExitDrainRetryDelayNs() noexcept
{
    return ExitDrainRetryHooks::Instance().delay_ns.load(std::memory_order_relaxed);
}

inline void NotifyExitDrainRetryScheduled()
{
    auto &hooks = ExitDrainRetryHooks::Instance();
    if( !hooks.has_callback.load(std::memory_order_acquire) )
        return;
    std::function<void()> callback;
    {
        const std::lock_guard lock{hooks.callback_mutex};
        callback = hooks.on_scheduled;
    }
    if( callback )
        callback();
}

class ScopedExitDrainRetryHooks
{
public:
    ScopedExitDrainRetryHooks(std::chrono::nanoseconds _delay,
                              std::function<void()> _on_scheduled,
                              unsigned _force_contention_attempts = 0)
        : m_Hooks(ExitDrainRetryHooks::Instance()),
          m_PrevDelayNs(m_Hooks.delay_ns.exchange(static_cast<int64_t>(_delay.count()), std::memory_order_relaxed)),
          m_PrevForceContention(
              m_Hooks.force_contention_attempts.exchange(_force_contention_attempts, std::memory_order_acq_rel))
    {
        const std::lock_guard lock{m_Hooks.callback_mutex};
        m_Hooks.on_scheduled = std::move(_on_scheduled);
        m_Hooks.has_callback.store(static_cast<bool>(m_Hooks.on_scheduled), std::memory_order_release);
    }

    ScopedExitDrainRetryHooks(const ScopedExitDrainRetryHooks &) = delete;
    ScopedExitDrainRetryHooks &operator=(const ScopedExitDrainRetryHooks &) = delete;

    ~ScopedExitDrainRetryHooks()
    {
        m_Hooks.delay_ns.store(m_PrevDelayNs, std::memory_order_relaxed);
        m_Hooks.force_contention_attempts.store(m_PrevForceContention, std::memory_order_release);
        {
            const std::lock_guard lock{m_Hooks.callback_mutex};
            m_Hooks.on_scheduled = {};
            m_Hooks.has_callback.store(false, std::memory_order_release);
        }
    }

private:
    ExitDrainRetryHooks &m_Hooks;
    int64_t m_PrevDelayNs;
    unsigned m_PrevForceContention;
};

template <class WriteLock>
std::optional<std::vector<char>> TryReadShellExitTail(int _fd, WriteLock &_write_lock)
{
    if( _fd < 0 )
        return std::vector<char>{};
    if( ConsumeForcedExitDrainContention() )
        return std::nullopt;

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
