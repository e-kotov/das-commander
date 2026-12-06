// Copyright (C) 2016-2025 Michael Kazakov. Subject to GNU General Public License version 3.
#include <NimbleCommander/Bootstrap/AppDelegate.h>
#include "PreferencesWindowGeneralTab.h"
#include "PreferencesWindowPanelsTab.h"
#include "PreferencesWindowViewerTab.h"
#include "PreferencesWindowViewerModesTab.h"
#include "PreferencesWindowUltraViewerTab.h"
#include "PreferencesWindowExternalEditorsTab.h"
#include "PreferencesWindowTerminalTab.h"
#include "PreferencesWindowCompressionTab.h"
#include "PreferencesWindowHotkeysTab.h"
#include "PreferencesWindowToolsTab.h"
#include "PreferencesWindowThemesTab.h"
#include "PreferencesWindowLanguageTab.h"
#include "Preferences.h"

static NCSettingsWindowController *CreatePrefWindow()
{
    const auto tools_storage = []() -> nc::panel::ExternalToolsStorage & { return NCAppDelegate.me.externalTools; };
    const auto app_del = NCAppDelegate.me;
    const auto tabs = @[
        [PreferencesWindowGeneralTab new],
        [PreferencesWindowThemesTab new],
        [PreferencesWindowPanelsTab new],
        [[PreferencesWindowViewerTab alloc] initWithHistory:app_del.internalViewerHistory],
        [PreferencesWindowViewerModesTab new],
        [PreferencesWindowUltraViewerTab new],
        [[PreferencesWindowExternalEditorsTab alloc] initWithEditorsStorage:app_del.externalEditorsStorage],
        [PreferencesWindowTerminalTab new],
        [PreferencesWindowCompressionTab new],
        [[PreferencesWindowHotkeysTab alloc] initWithToolsStorage:tools_storage
                                          actionsShortcutsManager:app_del.actionsShortcutsManager],
        [[PreferencesWindowToolsTab alloc] initWithToolsStorage:tools_storage],
        [PreferencesWindowLanguageTab new]
    ];
    return [[NCSettingsWindowController alloc] initWithControllers:tabs];
}

void ShowPreferencesWindow()
{
    static const auto preferences = CreatePrefWindow();
    [preferences showWindow:nil];
}
