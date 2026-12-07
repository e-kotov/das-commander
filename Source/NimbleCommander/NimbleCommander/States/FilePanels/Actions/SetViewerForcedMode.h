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

// Command ▸ Next Viewer Mode (Shift-F3): switches the Viewer shown in the opposite panel of this window
// to the next of Text, Hex and Preview while the keyboard stays in the panel, as Cmd-1/2/3 do in the
// Viewer. Disabled while no Viewer with a file is on screen in this window.
struct NextViewerMode final : PanelAction {
    [[nodiscard]] bool Predicate(PanelController *_target) const override;
    void Perform(PanelController *_target, id _sender) const override;
};

// Whether a Viewer is on screen in the opposite panel of this window, whatever it shows.
[[nodiscard]] bool FileViewerShown(PanelController *_target);

} // namespace nc::panel::actions
