// Copyright (C) 2017-2026 Michael Kazakov. Subject to GNU General Public License version 3.
#pragma once

#include "DefaultAction.h"
#include "GoToFolder.h"
#include <VFS/VFS.h>
#include <functional>

namespace nc::panel {
class FileOpener;
}

namespace nc::panel::actions {

struct Enter final : PanelAction {
    using SingleItemOpener = std::function<void(const VFSListingItem &, PanelController *)>;

    Enter(const PanelAction &_open_files_action, FileOpener &_file_opener);
    Enter(const PanelAction &_open_files_action,
          SingleItemOpener _single_item_opener,
          const nc::config::Config &_config);
    [[nodiscard]] bool Predicate(PanelController *_target) const override;
    [[nodiscard]] bool ValidateMenuItem(PanelController *_target, NSMenuItem *_item) const override;
    void Perform(PanelController *_target, id _sender) const override;

private:
    const PanelAction &m_OpenFilesAction;
    FileOpener *m_FileOpener = nullptr;
    SingleItemOpener m_SingleItemOpener;
    const nc::config::Config *m_Config = nullptr;
    GoIntoFolder m_GoIntoFolder;
};

} // namespace nc::panel::actions
