// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "ToggleExpandableFolders.h"
#include "../PanelTreeController.h"
#include <NimbleCommander/Bootstrap/Config.h>

namespace nc::panel::actions {

bool ToggleExpandableFolders::ValidateMenuItem([[maybe_unused]] PanelController *_target, NSMenuItem *_item) const
{
    _item.state = GlobalConfig().GetBool(ExpandableFoldersConfigKey) ? NSControlStateValueOn : NSControlStateValueOff;
    return true;
}

void ToggleExpandableFolders::Perform([[maybe_unused]] PanelController *_target, [[maybe_unused]] id _sender) const
{
    auto &config = GlobalConfig();
    config.Set(ExpandableFoldersConfigKey, !config.GetBool(ExpandableFoldersConfigKey));
}

} // namespace nc::panel::actions
