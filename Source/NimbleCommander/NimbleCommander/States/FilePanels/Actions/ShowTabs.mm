// Copyright (C) 2017-2019 Michael Kazakov. Subject to GNU General Public License version 3.
#include "ShowTabs.h"
#include "../MainWindowFilePanelState.h"
#include "../Views/FilePanelMainSplitView.h"
#include <NimbleCommander/Bootstrap/Config.h>

namespace nc::panel::actions {

static const auto g_ConfigGeneralShowTabs = "general.showTabs";
static const auto g_ShowTitle = NSLocalizedString(@"Show Tab Bar", "Menu item title for showing tab bar");
static const auto g_HideTitle = NSLocalizedString(@"Hide Tab Bar", "Menu item title for hiding tab bar");

bool ShowTabs::ValidateMenuItem(MainWindowFilePanelState *_target, NSMenuItem *_item) const
{
    _item.title = GlobalConfig().GetBool(g_ConfigGeneralShowTabs) ? g_HideTitle : g_ShowTitle;
    return Predicate(_target);
}

void ShowTabs::Perform([[maybe_unused]] MainWindowFilePanelState *_target, id /*_sender*/) const
{
    const auto shown = GlobalConfig().GetBool(g_ConfigGeneralShowTabs);
    GlobalConfig().Set(g_ConfigGeneralShowTabs, !shown);
}

static const auto g_ConfigGeneralShowVolumesBar = "general.showVolumesBar";

bool ShowVolumesBar::ValidateMenuItem(MainWindowFilePanelState *_target, NSMenuItem *_item) const
{
    static const auto show_title = NSLocalizedString(@"Show Volumes Bar", "Menu item title for showing volumes bar");
    static const auto hide_title = NSLocalizedString(@"Hide Volumes Bar", "Menu item title for hiding volumes bar");
    _item.title = GlobalConfig().GetBool(g_ConfigGeneralShowVolumesBar) ? hide_title : show_title;
    return Predicate(_target);
}

void ShowVolumesBar::Perform([[maybe_unused]] MainWindowFilePanelState *_target, id /*_sender*/) const
{
    const auto shown = GlobalConfig().GetBool(g_ConfigGeneralShowVolumesBar);
    GlobalConfig().Set(g_ConfigGeneralShowVolumesBar, !shown);
}

bool ShowFileCollector::Predicate(MainWindowFilePanelState *_target) const
{
    return [_target isFileCollectorVisible] ||
           (_target.activePanelController && !_target.splitView.anyCollapsedOrOverlayed);
}

bool ShowFileCollector::ValidateMenuItem(MainWindowFilePanelState *_target, NSMenuItem *_item) const
{
    _item.title = [_target isFileCollectorVisible] ? @"Hide File Collector" : @"Show File Collector";
    return Predicate(_target);
}

void ShowFileCollector::Perform(MainWindowFilePanelState *_target, id /*_sender*/) const
{
    [_target toggleFileCollector];
}

bool AddToFileCollector::Predicate(MainWindowFilePanelState *_target) const
{
    return _target.activePanelController != nil && ShowFileCollector{}.Predicate(_target);
}

void AddToFileCollector::Perform(MainWindowFilePanelState *_target, id /*_sender*/) const
{
    [_target addSelectionToFileCollector];
}

bool ShowNavigationSidebar::ValidateMenuItem(MainWindowFilePanelState *_target, NSMenuItem *_item) const
{
    _item.title = [_target isNavigationSidebarVisible] ? @"Hide Navigation Sidebar" : @"Show Navigation Sidebar";
    return Predicate(_target);
}

void ShowNavigationSidebar::Perform(MainWindowFilePanelState *_target, id /*_sender*/) const
{
    [_target toggleNavigationSidebar];
}

void SaveWorkspace::Perform(MainWindowFilePanelState *_target, id /*_sender*/) const
{
    [_target saveWorkspaceFromMenu];
}

} // namespace nc::panel::actions
