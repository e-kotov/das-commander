// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#pragma once

#include "PanelViewLayoutSupport.h"
#include <memory>
#include <span>
#include <string>
#include <string_view>
#include <vector>

namespace nc::config {
class Config;
}

// Columns is a layout type that any of the ten View Mode slots can use; by default slot 6 (Ctrl-6).
// Builds before that had it as a fixed eleventh layout outside the slots. These helpers carry the
// layouts and panel states saved by those builds over.
namespace nc::panel {

// The View Mode slots, Ctrl-1 to Ctrl-0. A saved layouts array may have more entries, which no panel
// can switch to.
inline constexpr int LayoutSlotsCount = 10;

// Whether _index is one of the ten slots, the only layouts a panel may switch to (and so save).
[[nodiscard]] constexpr bool IsLayoutSlot(int _index) noexcept
{
    return _index >= 0 && _index < LayoutSlotsCount;
}

// How many of the saved layouts Settings lists: the slots, not the entries after them.
[[nodiscard]] constexpr int ShownLayoutSlots(int _layouts_count) noexcept
{
    return _layouts_count < LayoutSlotsCount ? _layouts_count : LayoutSlotsCount;
}

// The index under which those builds saved a panel that showed Columns. Panels now only switch to the
// ten slots (Ctrl-1 to Ctrl-0, indices 0 to 9) or the default layout, so a saved 10 always comes
// from those builds, also when the layouts array has an eleventh entry.
inline constexpr int LegacyColumnsLayoutIndex = 10;

// The slot the default layouts give to Columns: the sixth, Ctrl-6.
inline constexpr int DefaultColumnsLayoutIndex = 5;

// The slot a saved panel state should switch to: _saved itself when it is one of the ten slots. The
// legacy Columns index goes to the first Columns slot among the ten. Anything else gives -1, which
// leaves the panel in the default layout, so a restored panel never gets an index beyond the slots
// and never saves one either.
[[nodiscard]] int RestorableLayoutIndex(int _saved, std::span<const std::shared_ptr<const PanelViewLayout>> _layouts);

// Puts a Columns layout into slot 6 of layouts saved before Columns became a layout type: only if
// none of the ten slots is Columns and slot 6 is still the untouched default, the disabled
// "Custom Layout VI".
// Returns whether it changed the layouts.
bool AddColumnsLayoutIfMissing(std::vector<std::shared_ptr<const PanelViewLayout>> &_layouts);

// The config key, next to the layouts at _layouts_path, that records that the layouts were checked
// for Columns. It is not in the defaults, so configs of earlier builds don't have it.
[[nodiscard]] std::string ColumnsLayoutAddedConfigPath(std::string_view _layouts_path);

// Runs AddColumnsLayoutIfMissing() once per config, on the layouts at _layouts_path, and records
// that it ran, also when it changed nothing. Later changes, such as turning slot 6 off again, then
// survive a restart. Only slot 6 is written; the other saved entries are left as they are.
// Returns whether it changed the layouts.
bool AddColumnsLayoutOnce(config::Config &_config, std::string_view _layouts_path);

} // namespace nc::panel
