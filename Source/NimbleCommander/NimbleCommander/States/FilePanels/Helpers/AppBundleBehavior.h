// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
// Adapted from dajkim76/nimble-commander-ex commit f6245db91cda5d2aef443bb7e851495b97f14d4b.
#pragma once

#include <Cocoa/Cocoa.h>
#include <Config/Config.h>
#include <VFS/VFS.h>
#include <span>

@class PanelController;

NS_ASSUME_NONNULL_BEGIN

namespace nc::panel {

inline constexpr const char *kConfigLaunchAppBundlesOnEnter = "filePanel.general.launchAppBundlesOnEnter";

// Returns true when _item is a native-filesystem directory ending with ".app" (case-insensitive)
// and is not the ".." entry.
[[nodiscard]] bool IsAppBundle(const VFSListingItem &_item) noexcept;

// Reads the opt-in "filePanel.general.launchAppBundlesOnEnter" setting (defaults to false).
[[nodiscard]] bool ShouldLaunchAppBundlesOnEnterFromConfig(const nc::config::Config &_config) noexcept;

// Returns true when Enter/double-click should launch _item instead of entering it as a folder.
[[nodiscard]] bool
ShouldLaunchAppBundleOnEnter(const VFSListingItem &_item, bool _launch_setting_enabled, bool _force_enter) noexcept;

// Returns true when the context menu should offer "Show Package Contents".
[[nodiscard]] bool ShouldShowPackageContentsMenuItem(std::span<const VFSListingItem> _items) noexcept;

// Appends "Show Package Contents" (English UI) to _menu when _items is eligible.
// Returns true if an item was added.
bool AddShowPackageContentsMenuItemIfEligible(NSMenu *_menu,
                                              std::span<const VFSListingItem> _items,
                                              id _target,
                                              SEL _action);

// Enters a native .app bundle as a directory in _panel.
void ShowPackageContentsInPanel(PanelController *_panel, const VFSListingItem &_item);

} // namespace nc::panel

// Owns the Settings -> General switch for "Open .app bundles on Enter".
@interface NCAppBundleLaunchSwitch : NSObject

@property(nonatomic, readonly) NSSwitch *launchSwitch;

- (instancetype)initWithConfig:(nc::config::Config &)_config;
- (void)refresh;
- (void)invalidate;

@end

NS_ASSUME_NONNULL_END
