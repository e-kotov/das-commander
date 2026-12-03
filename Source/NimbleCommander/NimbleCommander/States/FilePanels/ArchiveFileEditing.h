// Copyright (C) 2013-2026 Michael Kazakov. Subject to GNU General Public License version 3.
#pragma once
#include <VFS/VFS.h>
#include <chrono>

@class PanelController;

namespace nc::panel {

void RegisterArchiveFileEditing(const std::string &_entry_path,
                                const VFSHostPtr &_host,
                                const std::string &_native_path,
                                PanelController *_origin_controller,
                                std::chrono::milliseconds (*_check_delay)(),
                                std::chrono::milliseconds (*_drop_delay)());

} // namespace nc::panel
