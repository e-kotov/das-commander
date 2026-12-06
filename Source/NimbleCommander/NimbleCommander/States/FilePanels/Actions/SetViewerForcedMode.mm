// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "SetViewerForcedMode.h"
#include <NimbleCommander/Bootstrap/Config.h>
#include <Viewer/FileTypeMode.h>
#include <utility>

namespace nc::panel::actions {

SetViewerForcedMode::SetViewerForcedMode(int _mode) noexcept : m_Mode(_mode)
{
}

bool SetViewerForcedMode::ValidateMenuItem([[maybe_unused]] PanelController *_target, NSMenuItem *_item) const
{
    const auto forced = viewer::ForcedViewerMode(GlobalConfig());
    const int current = forced ? std::to_underlying(*forced) : viewer::AutomaticFileTypeMode;
    _item.state = current == m_Mode ? NSControlStateValueOn : NSControlStateValueOff;
    return true;
}

void SetViewerForcedMode::Perform([[maybe_unused]] PanelController *_target, [[maybe_unused]] id _sender) const
{
    GlobalConfig().Set(viewer::ForcedViewerModeKey, m_Mode);
}

} // namespace nc::panel::actions
