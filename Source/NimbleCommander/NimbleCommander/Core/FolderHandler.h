// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
// Adapted from Nimble Commander-wl by lidwt721 (e93cd2a24..6ac28745f).
#pragma once

#include <Cocoa/Cocoa.h>
#include <functional>

namespace nc::core {

// Manages the "Open folders in Das Commander" System Integration switch (public.folder handler).
// Keeps the user-defaults bookkeeping testable and separate from the async NSWorkspace UI prompt.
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

    // Bundle ID of the application currently handling public.folder, or nil.
    [[nodiscard]] static NSString *CurrentHandlerBundleID();

    // Forces Launch Services to re-index this app bundle so newly declared CFBundleDocumentTypes
    // (public.folder) are immediately visible to NSWorkspace.
    static void RegisterCurrentBundleWithLaunchServices();

    // Re-asserts the stored preference on launch, or clears any stale stored previous ID if disabled.
    static void ApplyStoredPreference();

    // Testable overload of ApplyStoredPreference with injectable handler query and request callback.
    static void ApplyStoredPreference(NSUserDefaults *_defaults,
                                      NSString *_self_bundle_id,
                                      const std::function<NSString *()> &_current_handler,
                                      const std::function<void()> &_request_self);
};

} // namespace nc::core
