// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#pragma once

#include "DefaultAction.h"

namespace nc::panel {
class NetworkConnectionsManager;
}

namespace nc::panel::actions {

// Searches a snapshot of already known folders. No path is accessed until a result is chosen.
struct ShowGoToPalette final : StateAction {
    explicit ShowGoToPalette(NetworkConnectionsManager &_network_manager);
    [[nodiscard]] bool Predicate(MainWindowFilePanelState *_target) const override;
    void Perform(MainWindowFilePanelState *_target, id _sender) const override;

private:
    NetworkConnectionsManager &m_NetworkManager;
};

} // namespace nc::panel::actions
