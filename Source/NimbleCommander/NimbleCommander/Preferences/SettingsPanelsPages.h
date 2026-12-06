// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#pragma once

#include <Cocoa/Cocoa.h>
#include <swiftToCxx/_SwiftCxxInteroperability.h>
#include <NimbleCommanderCommon-Swift.h>

namespace nc::panel {
struct PanelViewLayout;
}

// The Panels settings were one pane with five tabs. The Settings window shows them as five pages of
// their own in the File Panels group: the pages show the tabs' views, which stay wired to the Panels
// pane controller that loads them, so every setting is read and saved exactly as before.

using NCSettingsPane = NSViewController<PreferencesViewControllerProtocol>;

// The Panels pane's parts the pages are built from.
struct NCPanelsSettingsParts {
    // The five sections, in this order: Behaviour, Layout, Presentation, Quick Search, Tags.
    NSTabView *sections;
    NSTableView *layouts;
    NSTextField *layoutTitle;
    NSSegmentedControl *layoutType;
    NSTabView *layoutDetails;
};

// Takes the sections out of the pane's tab view and returns them as pages. The Layouts page is laid
// out anew as cards: the list of the ten View Mode slots, then the selected slot's title, type and
// options. Each page keeps the pane controller alive, as its controls' target and its tables'
// data source.
NSArray<NCSettingsPane *> *NCMakePanelsSettingsPages(NSViewController *_pane, const NCPanelsSettingsParts &_parts);

// A cell of the Layouts page's slot list: the slot's shortcut, title or type, by column.
NSView *NCLayoutSlotCellView(NSTableColumn *_column, NSInteger _row, const nc::panel::PanelViewLayout *_layout);
