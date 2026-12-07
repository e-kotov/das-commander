// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#pragma once

namespace nc::panel {

// Space shows a preview (Quick Look) or, if the user gives it the panel key "Internal Viewer", the
// Internal Viewer. Neither shows anything useful for a folder, so on a folder the same key calculates
// the folder's size instead ("filePanel.general.spaceCalculatesFolderSize"). While the preview or the
// Viewer is shown, the key keeps closing it.
struct FolderSizeKeyState {
    bool enabled = false;       // the setting is on
    bool folder = false;        // the item under the cursor is a folder, not ".."
    bool package = false;       // a bundle such as an .app, previewed like a file
    bool showing = false;       // the preview or the Viewer this key opens is on screen
    bool can_calculate = false; // calculating sizes is possible here
};

[[nodiscard]] constexpr bool KeyCalculatesFolderSize(const FolderSizeKeyState &_state) noexcept
{
    return _state.enabled && _state.folder && !_state.package && !_state.showing && _state.can_calculate;
}

} // namespace nc::panel
