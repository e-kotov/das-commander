// Copyright (C) 2026 Michael Kazakov and Nimble Commander-Fork contributors. Subject to GNU General Public License
// version 3.
#include "OpenInTerminal.h"
#include "../PanelController.h"
#include "../PanelView.h"
#include <NimbleCommander/Core/ExternalTerminal.h>
#include <Panel/PanelData.h>
#include <VFS/VFS.h>

namespace nc::panel::actions {

OpenInTerminal::OpenInTerminal(const nc::config::Config &_config) : m_Config(_config)
{
}

bool OpenInTerminal::MayOpenItemInTerminal(const VFSListingItem &_item)
{
    return _item && !_item.IsDotDot() && _item.Host()->IsNativeFS() && _item.IsDir() &&
           !nc::core::HasPackageExtension(_item.Filename());
}

bool OpenInTerminal::CanOpenItemInTerminal(const VFSListingItem &_item)
{
    return MayOpenItemInTerminal(_item) && nc::core::IsOpenableTerminalFolderPath(_item.Path());
}

bool OpenInTerminal::MayHaveTargetDirectory(const TargetSelectionContext &_ctx)
{
    const auto is_native = [](const VFSListingItem &_item) { return _item && _item.Host()->IsNativeFS(); };
    return (_ctx.is_uniform_or_flat && _ctx.has_native_panel_vfs && !_ctx.current_directory_path.empty()) ||
           (_ctx.selected_count == 1 && is_native(_ctx.single_selected_item)) || is_native(_ctx.focused_item);
}

std::optional<std::string> OpenInTerminal::ResolveTargetDirectory(const TargetSelectionContext &_ctx)
{
    if( _ctx.selected_count == 1 ) {
        if( CanOpenItemInTerminal(_ctx.single_selected_item) )
            return _ctx.single_selected_item.Path();
    }
    else if( _ctx.selected_count == 0 ) {
        if( CanOpenItemInTerminal(_ctx.focused_item) )
            return _ctx.focused_item.Path();
    }

    if( _ctx.is_uniform_or_flat && _ctx.has_native_panel_vfs ) {
        if( !_ctx.current_directory_path.empty() &&
            nc::core::IsExistingLocalDirectoryPath(_ctx.current_directory_path) )
            return _ctx.current_directory_path;
    }

    if( _ctx.selected_count == 1 && _ctx.single_selected_item && _ctx.single_selected_item.Host()->IsNativeFS() ) {
        const std::string &dir = _ctx.single_selected_item.Directory();
        if( !dir.empty() && nc::core::IsExistingLocalDirectoryPath(dir) )
            return dir;
    }

    if( _ctx.focused_item && _ctx.focused_item.Host()->IsNativeFS() ) {
        const std::string &dir = _ctx.focused_item.Directory();
        if( !dir.empty() && nc::core::IsExistingLocalDirectoryPath(dir) )
            return dir;
    }

    return std::nullopt;
}

static OpenInTerminal::TargetSelectionContext MakeContext(PanelController *_target)
{
    OpenInTerminal::TargetSelectionContext ctx;
    if( _target == nil )
        return ctx;
    ctx.selected_count = _target.data.Stats().selected_entries_amount;
    if( ctx.selected_count == 1 ) {
        const auto selected = _target.data.SelectedEntriesSorted();
        if( selected.size() == 1 )
            ctx.single_selected_item = selected.front();
    }
    if( PanelView *const view = _target.view )
        ctx.focused_item = view.item;
    ctx.is_uniform_or_flat = _target.isUniform || _target.isFlatView;
    ctx.has_native_panel_vfs = _target.vfs && _target.vfs->IsNativeFS();
    if( ctx.is_uniform_or_flat && ctx.has_native_panel_vfs )
        ctx.current_directory_path = _target.currentDirectoryPath;
    return ctx;
}

std::optional<std::string> OpenInTerminal::TargetDirectoryForPanel(PanelController *_target)
{
    return ResolveTargetDirectory(MakeContext(_target));
}

bool OpenInTerminal::Predicate(PanelController *_target) const
{
    return MayHaveTargetDirectory(MakeContext(_target));
}

bool OpenInTerminal::ValidateMenuItem(PanelController *_target, NSMenuItem *_item) const
{
    _item.title = nc::core::OpenInExternalTerminalMenuTitle(m_Config);
    return Predicate(_target);
}

void OpenInTerminal::Perform(PanelController *_target, [[maybe_unused]] id _sender) const
{
    const auto dir = TargetDirectoryForPanel(_target);
    if( !dir ) {
        NSBeep();
        return;
    }
    nc::core::OpenDirectoryInExternalTerminal(*dir, m_Config, _target.window);
}

} // namespace nc::panel::actions
