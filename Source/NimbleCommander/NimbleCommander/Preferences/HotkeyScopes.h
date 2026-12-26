// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#pragma once

#include <Utility/ActionShortcut.h>
#include <cstdint>
#include <string>
#include <string_view>
#include <vector>

namespace nc::preferences {

// Execution scopes for Das Commander hotkeys. Two actions conflict iff their scopes can be active
// at the same time and they share a non-empty shortcut.
enum class HotkeyScope : uint8_t {
    // Active in main windows whenever a file panel or menu command can run (menu.*, panel.*, tools).
    Global,
    // Active whenever a Viewer is visible, including opposite-panel Viewer while focus stays in a panel.
    ViewerVisible,
    // Active only when keyboard focus is inside a Viewer (e.g. Go To, Refresh).
    ViewerFocused,
    // Active only while the modal Command Palette popup is open (palette.*).
    CommandPalette,
};

struct HotkeyEntry {
    // Unique identifier within the table (action name such as "viewer.toggle_text", or "tool:<idx>").
    std::string id;
    // Human-readable action label shown in Hotkeys settings and conflict alerts.
    std::string label;
    HotkeyScope scope = HotkeyScope::Global;
    std::vector<nc::utility::ActionShortcut> shortcuts;
};

struct HotkeyConflict {
    std::string id;
    std::string label;
    HotkeyScope scope = HotkeyScope::Global;
    nc::utility::ActionShortcut shortcut;
};

// Classifies an action name (e.g. "viewer.toggle_text", "palette.next_section", "menu.file.open")
// into its runtime scope. External tools always use HotkeyScope::Global.
[[nodiscard]] HotkeyScope ScopeForAction(std::string_view _action_name) noexcept;

// Short human-readable label for the Scope column and conflict messages.
[[nodiscard]] std::string_view ScopeDisplayName(HotkeyScope _scope) noexcept;

// Longer explanation shown as the Scope cell tooltip.
[[nodiscard]] std::string_view ScopeDescription(HotkeyScope _scope) noexcept;

// True iff shortcuts in _a and _b can be active simultaneously and therefore conflict.
[[nodiscard]] bool ScopesOverlap(HotkeyScope _a, HotkeyScope _b) noexcept;

// True iff two specific actions can conflict (includes Command Palette toggle actions such as
// Cmd-P / Ctrl-Cmd-P / Ctrl-Cmd-G which are matched inside an open Command Palette).
[[nodiscard]] bool
ActionsCanConflict(std::string_view _a_id, HotkeyScope _a_scope, std::string_view _b_id, HotkeyScope _b_scope) noexcept;

// Finds every entry in _entries (other than _candidate_id) whose scope overlaps _candidate_scope
// and that currently holds _shortcut. Empty shortcuts never conflict.
[[nodiscard]] std::vector<HotkeyConflict> FindConflictingEntries(const std::vector<HotkeyEntry> &_entries,
                                                                 std::string_view _candidate_id,
                                                                 HotkeyScope _candidate_scope,
                                                                 nc::utility::ActionShortcut _shortcut);

// Finds every conflict involving any non-empty shortcut currently assigned to _entry.
[[nodiscard]] std::vector<HotkeyConflict> FindAllConflictsForEntry(const std::vector<HotkeyEntry> &_entries,
                                                                   const HotkeyEntry &_entry);

// Removes all occurrences of _shortcut from _shortcuts, returning true if anything was removed.
[[nodiscard]] bool RemoveShortcut(std::vector<nc::utility::ActionShortcut> &_shortcuts,
                                  nc::utility::ActionShortcut _shortcut);

// True iff _shortcut is reserved by the Settings window (Cmd+W always closes Settings) and
// cannot be assigned to Settings navigation actions (Find, Back, Forward).
[[nodiscard]] bool IsReservedInSettingsWindow(std::string_view _action_name,
                                              nc::utility::ActionShortcut _shortcut) noexcept;

} // namespace nc::preferences
