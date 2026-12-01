// Copyright (C) 2026 Michael Kazakov. Subject to GNU General Public License version 3.
#include "Session.h"

namespace nc::vfs::sftp {

Session::~Session() = default;

size_t Session::PreferredIOSize() const noexcept
{
    return 0;
}

void Session::SetCancelChecker(const VFSCancelChecker *_checker) noexcept
{
    m_CancelChecker = _checker;
}

bool Session::IsCancelled() const
{
    return m_CancelChecker != nullptr && *m_CancelChecker && (*m_CancelChecker)();
}

CancelScope::CancelScope(Session &_session, const VFSCancelChecker &_checker) noexcept : m_Session(_session)
{
    m_Session.SetCancelChecker(&_checker);
}

CancelScope::~CancelScope()
{
    m_Session.SetCancelChecker(nullptr);
}

} // namespace nc::vfs::sftp
