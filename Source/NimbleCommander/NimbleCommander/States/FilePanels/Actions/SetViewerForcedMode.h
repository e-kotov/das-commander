// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#pragma once

#include "DefaultAction.h"

namespace nc::panel::actions {

// View ▸ Viewer Opens Files As: every file opens in one Viewer mode (Text, Hex or Preview), or each
// in the mode set for its type in Settings ▸ Viewer Modes. See Viewer/FileTypeMode.h.
struct SetViewerForcedMode final : PanelAction {
    explicit SetViewerForcedMode(int _mode) noexcept;
    [[nodiscard]] bool ValidateMenuItem(PanelController *_target, NSMenuItem *_item) const override;
    void Perform(PanelController *_target, id _sender) const override;

private:
    int m_Mode; // nc::viewer::AutomaticFileTypeMode follows the file type
};

} // namespace nc::panel::actions
