// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#pragma once

#include <atomic>
#include <mutex>
#include <utility>

namespace nc::config::detail {

// Dirty and scheduled ownership must change atomically: a writer may relinquish ownership only
// when no dirty bit is set. Claim, TakeDirty, TryRelease and RetryLater run under the writer mutex.
class ConfigWriteSchedule
{
public:
    bool MarkDirtyAndClaim() noexcept { return (m_State.fetch_or(Dirty | Scheduled) & Scheduled) == 0; }

    template <typename Submit>
    void MarkDirtyAndSubmit(std::mutex &_write_mutex, Submit &&_submit)
    {
        if( !MarkDirtyAndClaim() )
            return;
        try {
            std::forward<Submit>(_submit)();
        } catch( ... ) {
            // Submission itself can fail. Serialize recovery with any forced or queued writer.
            const auto lock = std::lock_guard{_write_mutex};
            RetryLater();
            throw;
        }
    }

    void MarkDirty() noexcept { m_State.fetch_or(Dirty); }

    void Claim() noexcept { m_State.fetch_or(Scheduled); }

    bool TakeDirty() noexcept { return (m_State.fetch_and(~Dirty) & Dirty) != 0; }

    bool TryRelease() noexcept
    {
        unsigned expected = Scheduled;
        return m_State.compare_exchange_strong(expected, 0);
    }

    bool TakeDirtyOrRelease() noexcept
    {
        for( ;; ) {
            if( TakeDirty() )
                return true;
            if( TryRelease() )
                return false;
        }
    }

    // A failed write may have consumed the dirty bit. Preserve it for a subsequent Commit or
    // mutation, including concurrent dirty updates; relinquish scheduling in the same operation.
    void RetryLater() noexcept { m_State.store(Dirty); }

private:
    static constexpr unsigned Dirty = 1u;
    static constexpr unsigned Scheduled = 2u;
    std::atomic_uint m_State{0};
};

} // namespace nc::config::detail
