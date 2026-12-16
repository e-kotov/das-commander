// Copyright (C) 2026 Michael Kazakov and Nimble Commander-Fork contributors. Subject to GNU General Public License
// version 3.
// Adapted for Das Commander from Nimble Commander-Fork (cfanmaoli) commit 01d64a154: turning a switch off puts back
// the exact earlier state, and nothing is changed when another app has taken over in the meantime.
#pragma once

#include <Cocoa/Cocoa.h>
#include <functional>

namespace nc::core {

// Manages macOS System Integration for Das Commander:
// 1) Default folder handler (public.folder via com.apple.LaunchServices/com.apple.launchservices.secure LSHandlers).
//    Modern macOS rejects public.folder in NSWorkspace.setDefaultApplicationAtURL and
//    LSSetDefaultRoleHandlerForContentType with OSStatus -50 (paramErr), so writing LSHandlers directly
//    (the same mechanism used by ForkLift / Path Finder) is the supported non-sandboxed approach.
//    It also allows an exact undo, which those APIs cannot do: they have no way to unset a handler.
// 2) Global NSFileViewer preference for "Reveal / Show in Finder" requests from other apps.
//
// Enabling records what was set before; disabling restores exactly that, or removes the setting when nothing was
// set. Both do nothing to a setting that another app has changed since.
class SystemIntegration
{
public:
    using HandlersReader = std::function<NSArray<NSDictionary<NSString *, id> *> *()>;
    using HandlersWriter = std::function<bool(NSArray<NSDictionary<NSString *, id> *> *)>;
    using FileViewerReader = std::function<NSString *()>;
    using FileViewerWriter = std::function<bool(NSString *)>;

    // The public.folder LSHandlers entries found before enabling, stored verbatim. An empty array means that
    // there were none, a missing key that nothing was recorded.
    static constexpr const char *g_FolderHandlerSnapshotKey = "nc.integration.folderHandler.snapshot";
    // The NSFileViewer value found before enabling; missing when it was not set.
    static constexpr const char *g_PreviousFileViewerKey = "nc.integration.fileViewer.previous";
    // NSFileViewer in Das Commander's own defaults domain, which takes precedence over NSGlobalDomain in this
    // process, so that its own "Reveal in Finder" commands keep going to Finder.
    static constexpr const char *g_FileViewerKey = "NSFileViewer";
    static constexpr const char *g_FinderBundleID = "com.apple.finder";

    // --- Default folder handler (public.folder) ---
    [[nodiscard]] static NSString *CurrentFolderHandlerBundleID();
    [[nodiscard]] static bool IsDefaultFolderHandler(NSString *_self_bundle_id = NSBundle.mainBundle.bundleIdentifier);

    // The bundle ID of the public.folder handler in an LSHandlers array, or nil.
    [[nodiscard]] static NSString *FolderHandlerInHandlers(NSArray<NSDictionary<NSString *, id> *> *_handlers);

    [[nodiscard]] static NSArray<NSDictionary<NSString *, id> *> *
    StoredFolderHandlerSnapshot(NSUserDefaults *_defaults = NSUserDefaults.standardUserDefaults);

    static void RegisterCurrentBundleWithLaunchServices();
    [[nodiscard]] static bool SetDefaultFolderHandler(bool _enable);

    // Testable overload for LSHandlers array manipulation without touching user LaunchServices plist.
    [[nodiscard]] static bool SetDefaultFolderHandler(bool _enable,
                                                      NSString *_self_bundle_id,
                                                      NSUserDefaults *_defaults,
                                                      const HandlersReader &_read_handlers,
                                                      const HandlersWriter &_write_handlers);

    // --- Global NSFileViewer ("Reveal in Finder") ---
    [[nodiscard]] static NSString *CurrentFileViewerBundleID();
    [[nodiscard]] static bool IsDefaultFileViewer(NSString *_self_bundle_id = NSBundle.mainBundle.bundleIdentifier);

    [[nodiscard]] static NSString *
    StoredPreviousFileViewer(NSUserDefaults *_defaults = NSUserDefaults.standardUserDefaults);

    [[nodiscard]] static bool SetDefaultFileViewer(bool _enable);

    // Testable overload for NSFileViewer state transitions without touching NSGlobalDomain.
    [[nodiscard]] static bool SetDefaultFileViewer(bool _enable,
                                                   NSString *_self_bundle_id,
                                                   NSUserDefaults *_defaults,
                                                   const FileViewerReader &_read_global,
                                                   const FileViewerWriter &_write_global);
};

} // namespace nc::core
