// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
// Adapted from Nimble Commander-wl by lidwt721 (e93cd2a24..6ac28745f).
#pragma once

#include <Cocoa/Cocoa.h>

namespace nc::core {

// The user-defaults bookkeeping of the "Open folders in Das Commander" switch from Das Commander 2.8, which asked
// NSWorkspace to change the public.folder handler. SystemIntegration now changes the handler; it reads the bundle ID
// recorded here to restore a handler that was replaced by 2.8, and keeps the enabled flag in step.
class FolderHandler
{
public:
    static constexpr const char *g_EnabledKey = "nc.integration.handleFolders";
    static constexpr const char *g_PreviousKey = "nc.integration.folderHandler.previous";
    static constexpr const char *g_DefaultFallbackBundleID = "com.apple.finder";

    [[nodiscard]] static bool IsEnabled(NSUserDefaults *_defaults = NSUserDefaults.standardUserDefaults);
    static void SetEnabled(bool _on, NSUserDefaults *_defaults = NSUserDefaults.standardUserDefaults);

    // Bundle ID of the app that handled folders before this switch was enabled, or nil.
    [[nodiscard]] static NSString *
    StoredPreviousBundleID(NSUserDefaults *_defaults = NSUserDefaults.standardUserDefaults);
    // Bundle ID to restore when turning the switch off (stored previous, or com.apple.finder).
    [[nodiscard]] static NSString *
    RestoreTargetBundleID(NSUserDefaults *_defaults = NSUserDefaults.standardUserDefaults);

    // Records _bundle_id unless it is empty or matches _self_bundle_id.
    static void RememberPrevious(NSString *_bundle_id,
                                 NSString *_self_bundle_id = NSBundle.mainBundle.bundleIdentifier,
                                 NSUserDefaults *_defaults = NSUserDefaults.standardUserDefaults);
    static void ForgetPrevious(NSUserDefaults *_defaults = NSUserDefaults.standardUserDefaults);
};

} // namespace nc::core
