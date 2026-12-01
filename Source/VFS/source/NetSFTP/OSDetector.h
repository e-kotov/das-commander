// Copyright (C) 2017-2026 Michael Kazakov. Subject to GNU General Public License version 3.
#pragma once

#include "OSType.h"
#include <string_view>

namespace nc::vfs::sftp {

class Session;

class OSDetector
{
public:
    OSDetector(Session &_session);

    OSType Detect();

    // Maps the output of "uname -s" to the OS type.
    static OSType FromUname(std::string_view _uname_output) noexcept;

private:
    Session &m_Session;
};

} // namespace nc::vfs::sftp
