// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "Tests.h"
#include <NimbleCommander/Bootstrap/Actions.h>
#include <NimbleCommander/Preferences/HotkeyScopes.h>
#include <unordered_map>

using namespace nc::preferences;
using nc::utility::ActionShortcut;

#define PREFIX "HotkeyScopes "

TEST_CASE(PREFIX "classifies actions into the four runtime scopes")
{
    CHECK(ScopeForAction("menu.file.open") == HotkeyScope::Global);
    CHECK(ScopeForAction("panel.show_internal_viewer") == HotkeyScope::Global);
    CHECK(ScopeForAction("panel.show_preview") == HotkeyScope::Global);
    CHECK(ScopeForAction("menu.go.quick_lists.parent_folders") == HotkeyScope::Global);

    CHECK(ScopeForAction("viewer.toggle_text") == HotkeyScope::ViewerVisible);
    CHECK(ScopeForAction("viewer.toggle_hex") == HotkeyScope::ViewerVisible);
    CHECK(ScopeForAction("viewer.toggle_preview") == HotkeyScope::ViewerVisible);
    CHECK(ScopeForAction("viewer.toggle_table") == HotkeyScope::ViewerVisible);
    CHECK(ScopeForAction("viewer.toggle_archive") == HotkeyScope::ViewerVisible);
    CHECK(ScopeForAction("menu.command.next_viewer_mode") == HotkeyScope::ViewerVisible);

    CHECK(ScopeForAction("viewer.show_goto") == HotkeyScope::ViewerFocused);
    CHECK(ScopeForAction("viewer.refresh") == HotkeyScope::ViewerFocused);

    CHECK(ScopeForAction("palette.next_section") == HotkeyScope::CommandPalette);
    CHECK(ScopeForAction("palette.target_selection") == HotkeyScope::CommandPalette);
}

TEST_CASE(PREFIX "scope overlap matrix is symmetric and isolates non-overlapping modes")
{
    const HotkeyScope scopes[] = {
        HotkeyScope::Global,
        HotkeyScope::ViewerVisible,
        HotkeyScope::ViewerFocused,
        HotkeyScope::CommandPalette,
    };
    for( const auto a : scopes )
        for( const auto b : scopes )
            CHECK(ScopesOverlap(a, b) == ScopesOverlap(b, a));

    // Global collides with Global and ViewerVisible, but not ViewerFocused or CommandPalette.
    CHECK(ScopesOverlap(HotkeyScope::Global, HotkeyScope::Global));
    CHECK(ScopesOverlap(HotkeyScope::Global, HotkeyScope::ViewerVisible));
    CHECK_FALSE(ScopesOverlap(HotkeyScope::Global, HotkeyScope::ViewerFocused));
    CHECK_FALSE(ScopesOverlap(HotkeyScope::Global, HotkeyScope::CommandPalette));

    // ViewerVisible collides with Global, ViewerVisible, and ViewerFocused, but not CommandPalette.
    CHECK(ScopesOverlap(HotkeyScope::ViewerVisible, HotkeyScope::ViewerVisible));
    CHECK(ScopesOverlap(HotkeyScope::ViewerVisible, HotkeyScope::ViewerFocused));
    CHECK_FALSE(ScopesOverlap(HotkeyScope::ViewerVisible, HotkeyScope::CommandPalette));

    // ViewerFocused collides with itself and ViewerVisible, not Global or CommandPalette.
    CHECK(ScopesOverlap(HotkeyScope::ViewerFocused, HotkeyScope::ViewerFocused));
    CHECK_FALSE(ScopesOverlap(HotkeyScope::ViewerFocused, HotkeyScope::CommandPalette));

    // CommandPalette collides only with itself.
    CHECK(ScopesOverlap(HotkeyScope::CommandPalette, HotkeyScope::CommandPalette));
}

TEST_CASE(PREFIX "detects cross-scope conflicts for ViewerVisible against Global and ignores non-overlapping scopes")
{
    const std::vector<HotkeyEntry> entries = {
        {.id = "menu.go.quick_lists.parent_folders",
         .label = "Go ▶ Quick Lists ▶ Parent Folders",
         .scope = HotkeyScope::Global,
         .shortcuts = {ActionShortcut{"⌘1"}}},
        {.id = "menu.view.refresh",
         .label = "View ▶ Refresh",
         .scope = HotkeyScope::Global,
         .shortcuts = {ActionShortcut{"⌘r"}}},
        {.id = "viewer.toggle_text",
         .label = "Viewer ▶ Text",
         .scope = HotkeyScope::ViewerVisible,
         .shortcuts = {ActionShortcut{"⌥⌘1"}}},
        {.id = "viewer.refresh",
         .label = "Viewer ▶ Refresh",
         .scope = HotkeyScope::ViewerFocused,
         .shortcuts = {ActionShortcut{"⌘r"}}},
        {.id = "palette.next_section",
         .label = "Command Palette ▶ Next Section",
         .scope = HotkeyScope::CommandPalette,
         .shortcuts = {ActionShortcut{"⌘1"}}},
    };

    // Trying to assign Cmd-1 to Viewer ▶ Text collides with Go ▶ Quick Lists ▶ Parent Folders (Global),
    // not with Command Palette ▶ Next Section (CommandPalette).
    const auto cmd1_conflicts =
        FindConflictingEntries(entries, "viewer.toggle_text", HotkeyScope::ViewerVisible, ActionShortcut{"⌘1"});
    REQUIRE(cmd1_conflicts.size() == 1);
    CHECK(cmd1_conflicts[0].id == "menu.go.quick_lists.parent_folders");
    CHECK(cmd1_conflicts[0].scope == HotkeyScope::Global);

    // Trying to assign Cmd-R to Viewer ▶ Text collides with both View ▶ Refresh (Global) and
    // Viewer ▶ Refresh (ViewerFocused).
    const auto cmdr_conflicts =
        FindConflictingEntries(entries, "viewer.toggle_text", HotkeyScope::ViewerVisible, ActionShortcut{"⌘r"});
    CHECK(cmdr_conflicts.size() == 2);

    // Viewer ▶ Refresh (ViewerFocused) with Cmd-R does NOT conflict with View ▶ Refresh (Global).
    CHECK(FindAllConflictsForEntry(entries, entries[3]).empty());

    // Empty shortcuts never conflict.
    CHECK(FindConflictingEntries(entries, "viewer.toggle_text", HotkeyScope::ViewerVisible, ActionShortcut{}).empty());
}

TEST_CASE(PREFIX "Command Palette toggle actions conflict with palette.* actions")
{
    const std::vector<HotkeyEntry> entries = {
        {.id = "menu.command.command_palette",
         .label = "Command ▶ Command Palette",
         .scope = HotkeyScope::Global,
         .shortcuts = {ActionShortcut{"⌘p"}}},
        {.id = "menu.command.panel_folder_palette",
         .label = "Command ▶ Panel Folder Actions",
         .scope = HotkeyScope::Global,
         .shortcuts = {ActionShortcut{"^⌘p"}}},
        {.id = "menu.go.go_to_palette",
         .label = "Go ▶ Go To…",
         .scope = HotkeyScope::Global,
         .shortcuts = {ActionShortcut{"^⌘g"}}},
        {.id = "palette.next_section",
         .label = "Command Palette ▶ Next Section",
         .scope = HotkeyScope::CommandPalette,
         .shortcuts = {ActionShortcut{"⌘\uF701"}}},
    };

    const auto cmdp =
        FindConflictingEntries(entries, "palette.next_section", HotkeyScope::CommandPalette, ActionShortcut{"⌘p"});
    REQUIRE(cmdp.size() == 1);
    CHECK(cmdp[0].id == "menu.command.command_palette");

    const auto ctrl_cmdp =
        FindConflictingEntries(entries, "palette.next_section", HotkeyScope::CommandPalette, ActionShortcut{"^⌘p"});
    REQUIRE(ctrl_cmdp.size() == 1);
    CHECK(ctrl_cmdp[0].id == "menu.command.panel_folder_palette");

    const auto ctrl_cmdg =
        FindConflictingEntries(entries, "palette.next_section", HotkeyScope::CommandPalette, ActionShortcut{"^⌘g"});
    REQUIRE(ctrl_cmdg.size() == 1);
    CHECK(ctrl_cmdg[0].id == "menu.go.go_to_palette");

    // Symmetric: assigning a palette key to Command Palette toggle is also detected.
    const auto reverse =
        FindConflictingEntries(entries, "menu.command.command_palette", HotkeyScope::Global, ActionShortcut{"⌘\uF701"});
    REQUIRE(reverse.size() == 1);
    CHECK(reverse[0].id == "palette.next_section");
}

TEST_CASE(PREFIX "RemoveShortcut strips matching shortcut without disturbing others")
{
    std::vector<ActionShortcut> shortcuts = {ActionShortcut{"⌘1"}, ActionShortcut{"⌥⌘1"}};
    CHECK(RemoveShortcut(shortcuts, ActionShortcut{"⌘1"}));
    REQUIRE(shortcuts.size() == 1);
    CHECK(shortcuts[0] == ActionShortcut{"⌥⌘1"});
    CHECK_FALSE(RemoveShortcut(shortcuts, ActionShortcut{"⌘2"}));
    CHECK_FALSE(RemoveShortcut(shortcuts, ActionShortcut{}));
}

TEST_CASE(PREFIX "shipped default action shortcuts have zero overlapping-scope conflicts")
{
    std::unordered_map<std::string_view, std::vector<ActionShortcut>> by_action;
    for( const auto &[name, raw] : nc::bootstrap::g_DefaultActionShortcuts ) {
        const ActionShortcut sc{raw};
        if( sc )
            by_action[name].push_back(sc);
    }

    std::vector<HotkeyEntry> entries;
    for( const auto &[name, tag] : nc::bootstrap::g_ActionsTags ) {
        (void)tag;
        auto it = by_action.find(name);
        entries.push_back(HotkeyEntry{
            .id = name,
            .label = name,
            .scope = ScopeForAction(name),
            .shortcuts = it != by_action.end() ? it->second : std::vector<ActionShortcut>{},
        });
    }

    // Also verify the key Viewer/Quick Look defaults explicitly.
    CHECK(by_action["panel.show_internal_viewer"] == std::vector<ActionShortcut>{ActionShortcut{" "}});
    CHECK(by_action["panel.show_preview"].empty());
    CHECK(by_action["menu.command.quick_look"] == std::vector<ActionShortcut>{ActionShortcut{"⌘y"}});
    CHECK(by_action["viewer.toggle_text"] == std::vector<ActionShortcut>{ActionShortcut{"⌥⌘1"}});
    CHECK(by_action["viewer.toggle_hex"] == std::vector<ActionShortcut>{ActionShortcut{"⌥⌘2"}});
    CHECK(by_action["viewer.toggle_preview"] == std::vector<ActionShortcut>{ActionShortcut{"⌥⌘3"}});
    CHECK(by_action["viewer.toggle_table"] == std::vector<ActionShortcut>{ActionShortcut{"⌥⌘4"}});
    CHECK(by_action["viewer.toggle_archive"] == std::vector<ActionShortcut>{ActionShortcut{"⌥⌘5"}});

    for( const auto &entry : entries ) {
        // Legacy intentional menu duplicates already present in upstream (Shift-Cmd-P on Page Setup +
        // Switch Dual/Single Mode, where Page Setup is hidden from the main menu).
        if( entry.id == "menu.file.page_setup" || entry.id == "menu.view.switch_dual_single_mode" )
            continue;
        const auto conflicts = FindAllConflictsForEntry(entries, entry);
        INFO("Action: " << entry.id << (conflicts.empty() ? "" : (" conflicts with " + conflicts[0].id)));
        CHECK(conflicts.empty());
    }
}

TEST_CASE(PREFIX "reserves Cmd+W for Settings window navigation actions")
{
    CHECK(IsReservedInSettingsWindow("menu.file.find", ActionShortcut{"⌘w"}));
    CHECK(IsReservedInSettingsWindow("menu.go.back", ActionShortcut{"⌘w"}));
    CHECK(IsReservedInSettingsWindow("menu.go.forward", ActionShortcut{"⌘w"}));

    CHECK_FALSE(IsReservedInSettingsWindow("menu.file.find", ActionShortcut{"⌥⌘w"}));
    CHECK_FALSE(IsReservedInSettingsWindow("menu.file.find", ActionShortcut{"⌘f"}));
    CHECK_FALSE(IsReservedInSettingsWindow("menu.file.find", ActionShortcut{}));
    CHECK_FALSE(IsReservedInSettingsWindow("menu.file.close", ActionShortcut{"⌘w"}));
}
