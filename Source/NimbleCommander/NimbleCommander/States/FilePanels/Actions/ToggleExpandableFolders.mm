// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "ToggleExpandableFolders.h"
#include "../PanelController.h"
#include "../PanelTreeController.h"
#include "../PanelView.h"
#include "../PanelViewLayoutSupport.h"
#include <variant>

namespace nc::panel::actions {

bool ToggleExpandableFolders::Predicate(PanelController *_target) const
{
    // the folders expand only in a List presentation, the Brief and Gallery ones have no room for it
    return std::holds_alternative<PanelListViewColumnsLayout>(_target.view.presentationLayout);
}

bool ToggleExpandableFolders::ValidateMenuItem(PanelController *_target, NSMenuItem *_item) const
{
    _item.state = _target.tree.enabled ? NSControlStateValueOn : NSControlStateValueOff;
    return Predicate(_target);
}

void ToggleExpandableFolders::Perform(PanelController *_target, id /*_sender*/) const
{
    [_target.tree setEnabled:!_target.tree.enabled];
}

} // namespace nc::panel::actions
