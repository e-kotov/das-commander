// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#pragma once
#include <cstdint>
#include <memory>

// Where Das Commander shows folders and items that other apps send to it: the "Reveal in Das Commander" and
// "Open Folder in Das Commander" services, files dropped on the Dock icon and `open -a "Das Commander" <path>`.

namespace nc::panel {
struct DirectoryChangeRequest;
}

namespace nc::core {

// Values of g_ConfigExternalRevealTarget, matching the tags of the popup in Settings > General.
enum class ExternalRevealTarget : std::uint8_t {
    NewTab = 0,     // a new tab in the last active pane of the frontmost window
    CurrentTab = 1, // the current tab of that pane
    NewWindow = 2   // a new window
};

inline constexpr const char *g_ConfigExternalRevealTarget = "filePanel.general.externalRevealTarget";

// Unknown values fall back to the default, a new tab.
inline ExternalRevealTarget ExternalRevealTargetFromConfigValue(int _value) noexcept
{
    switch( _value ) {
        case static_cast<int>(ExternalRevealTarget::CurrentTab):
            return ExternalRevealTarget::CurrentTab;
        case static_cast<int>(ExternalRevealTarget::NewWindow):
            return ExternalRevealTarget::NewWindow;
        default:
            return ExternalRevealTarget::NewTab;
    }
}

struct ExternalRevealPlan {
    // Use the frontmost file panels window; otherwise open a new window.
    bool use_frontmost_window = false;
    // Open a new tab in that window's last active pane; otherwise navigate its current tab.
    bool open_new_tab = false;

    bool operator==(const ExternalRevealPlan &) const noexcept = default;
};

// A new window already shows the request in its first tab, so it never gets an extra tab.
inline ExternalRevealPlan PlanExternalReveal(ExternalRevealTarget _target, bool _has_file_panels_window) noexcept
{
    if( !_has_file_panels_window || _target == ExternalRevealTarget::NewWindow )
        return {.use_frontmost_window = false, .open_new_tab = false};
    return {.use_frontmost_window = true, .open_new_tab = _target == ExternalRevealTarget::NewTab};
}

// Shows the request in the window and pane chosen by the setting. Main thread only.
void RevealExternally(const std::shared_ptr<panel::DirectoryChangeRequest> &_request);

} // namespace nc::core
