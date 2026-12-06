// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "ColumnsLayoutSlot.h"
#include <Config/Config.h>
#include <Config/RapidJSON.h>
#include <algorithm>

namespace nc::panel {

static bool IsColumns(const std::shared_ptr<const PanelViewLayout> &_layout) noexcept
{
    return _layout && _layout->type() == PanelViewLayout::Type::FolderColumns;
}

// The first Columns slot among the ten, or -1.
static int FirstColumnsSlot(std::span<const std::shared_ptr<const PanelViewLayout>> _layouts)
{
    const auto slots = _layouts.first(std::min(_layouts.size(), static_cast<size_t>(LayoutSlotsCount)));
    const auto columns = std::ranges::find_if(slots, IsColumns);
    return columns == slots.end() ? -1 : static_cast<int>(std::distance(slots.begin(), columns));
}

int RestorableLayoutIndex(int _saved, std::span<const std::shared_ptr<const PanelViewLayout>> _layouts)
{
    if( _saved == LegacyColumnsLayoutIndex )
        return FirstColumnsSlot(_layouts);
    return _saved >= 0 && _saved < LayoutSlotsCount ? _saved : -1;
}

bool AddColumnsLayoutIfMissing(std::vector<std::shared_ptr<const PanelViewLayout>> &_layouts)
{
    if( static_cast<int>(_layouts.size()) <= DefaultColumnsLayoutIndex || FirstColumnsSlot(_layouts) >= 0 )
        return false;
    const auto &slot = _layouts[DefaultColumnsLayoutIndex];
    if( !slot || !slot->is_disabled() || slot->name != "Custom Layout VI" )
        return false;
    _layouts[DefaultColumnsLayoutIndex] = std::make_shared<const PanelViewLayout>(
        PanelViewLayout{.name = "Columns", .layout = PanelViewFolderColumnsLayout{}});
    return true;
}

std::string ColumnsLayoutAddedConfigPath(std::string_view _layouts_path)
{
    const auto dot = _layouts_path.rfind('.');
    const auto parent = dot == std::string_view::npos ? std::string_view{} : _layouts_path.substr(0, dot + 1);
    return std::string(parent) + "columnsLayoutAdded";
}

bool AddColumnsLayoutOnce(config::Config &_config, std::string_view _layouts_path)
{
    const auto done_path = ColumnsLayoutAddedConfigPath(_layouts_path);
    if( _config.GetBool(done_path) )
        return false;

    bool changed = false;
    config::Value saved = _config.Get(_layouts_path);
    if( saved.IsArray() ) {
        std::vector<std::shared_ptr<const PanelViewLayout>> layouts;
        for( auto i = saved.Begin(), e = saved.End(); i != e; ++i ) {
            auto layout = LoadLayout(*i);
            layouts.emplace_back(layout ? std::make_shared<const PanelViewLayout>(std::move(*layout)) : nullptr);
        }
        if( AddColumnsLayoutIfMissing(layouts) ) {
            saved[static_cast<rapidjson::SizeType>(DefaultColumnsLayoutIndex)] =
                SaveLayout(*layouts[DefaultColumnsLayoutIndex]);
            _config.Set(_layouts_path, saved);
            changed = true;
        }
    }
    _config.Set(done_path, true);
    return changed;
}

} // namespace nc::panel
