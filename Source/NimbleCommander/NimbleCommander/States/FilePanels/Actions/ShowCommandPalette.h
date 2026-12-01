// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#pragma once

#include "DefaultAction.h"

namespace nc::utility {
class ActionsShortcutsManager;
}

namespace nc::panel::actions {

// Shows a searchable list of the main menu commands and runs the chosen one the same way the menu would.
// Invoking it again while the palette is shown closes the palette.
struct ShowCommandPalette final : StateAction {
    explicit ShowCommandPalette(const nc::utility::ActionsShortcutsManager &_shortcuts_manager);
    void Perform(MainWindowFilePanelState *_target, id _sender) const override;

private:
    const nc::utility::ActionsShortcutsManager &m_ShortcutsManager;
};

} // namespace nc::panel::actions
