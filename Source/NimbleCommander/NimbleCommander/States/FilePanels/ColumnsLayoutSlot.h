// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#pragma once

#include "PanelViewLayoutSupport.h"
#include <memory>
#include <span>
#include <vector>

// Columns is a layout type that any of the ten View Mode slots can use; by default slot 6 (Ctrl-6).
// Builds before that had it as a fixed eleventh layout outside the slots. These helpers carry the
// layouts and panel states saved by those builds over.
namespace nc::panel {

// The index under which those builds saved a panel that showed Columns.
inline constexpr int LegacyColumnsLayoutIndex = 10;

// The slot the default layouts give to Columns: the sixth, Ctrl-6.
inline constexpr int DefaultColumnsLayoutIndex = 5;

// The slot a saved panel state should switch to. That is _saved itself, except for the legacy
// Columns index when no such slot exists: then the first Columns slot, or -1 when there is none,
// which leaves the panel in the default layout.
[[nodiscard]] int RestorableLayoutIndex(int _saved, std::span<const std::shared_ptr<const PanelViewLayout>> _layouts);

// Puts a Columns layout into slot 6 of layouts saved before Columns became a layout type: only if
// none of them is Columns and slot 6 is still the untouched default, the disabled "Custom Layout VI".
// Returns whether it changed the layouts.
bool AddColumnsLayoutIfMissing(std::vector<std::shared_ptr<const PanelViewLayout>> &_layouts);

} // namespace nc::panel
