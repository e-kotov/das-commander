// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "ColumnsLayoutSlot.h"
#include <algorithm>

namespace nc::panel {

static bool IsColumns(const std::shared_ptr<const PanelViewLayout> &_layout) noexcept
{
    return _layout && _layout->type() == PanelViewLayout::Type::FolderColumns;
}

int RestorableLayoutIndex(int _saved, std::span<const std::shared_ptr<const PanelViewLayout>> _layouts)
{
    if( _saved != LegacyColumnsLayoutIndex || _saved < static_cast<int>(_layouts.size()) )
        return _saved;
    const auto columns = std::ranges::find_if(_layouts, IsColumns);
    return columns == _layouts.end() ? -1 : static_cast<int>(std::distance(_layouts.begin(), columns));
}

bool AddColumnsLayoutIfMissing(std::vector<std::shared_ptr<const PanelViewLayout>> &_layouts)
{
    if( static_cast<int>(_layouts.size()) <= DefaultColumnsLayoutIndex || std::ranges::any_of(_layouts, IsColumns) )
        return false;
    const auto &slot = _layouts[DefaultColumnsLayoutIndex];
    if( !slot || !slot->is_disabled() || slot->name != "Custom Layout VI" )
        return false;
    _layouts[DefaultColumnsLayoutIndex] = std::make_shared<const PanelViewLayout>(
        PanelViewLayout{.name = "Columns", .layout = PanelViewFolderColumnsLayout{}});
    return true;
}

} // namespace nc::panel
