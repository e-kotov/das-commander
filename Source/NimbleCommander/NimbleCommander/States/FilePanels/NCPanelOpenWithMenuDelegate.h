// Copyright (C) 2017-2024 Michael Kazakov. Subject to GNU General Public License version 3.
#pragma once

#include <VFS/VFS.h>
#include <Cocoa/Cocoa.h>
#include <functional>
#include <memory>
#include <span>
#include <string>
#include <string_view>
#include <vector>

@class PanelController;

namespace nc::utility {
class UTIDB;
}

namespace nc::panel {
class FileOpener;

// Returns the app the Open With menu may mark as the default for _items, or empty if there is none.
// _sampled_default is the default merged from the representative items. Above
// LauchServicesHandlers::kDeduplicateThreshold those cover only one local file per extension, so
// every local item (and the local parent of a ".." row) is checked with _resolve_native first; a
// file with its own default app clears the mark.
std::string ConfirmOpenWithDefaultHandler(std::span<const VFSListingItem> _items,
                                          std::string _sampled_default,
                                          const std::function<std::string(std::string_view)> &_resolve_native);
} // namespace nc::panel

@interface NCPanelOpenWithMenuDelegate : NSObject <NSMenuDelegate>

- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithFileOpener:(nc::panel::FileOpener &)_file_opener utiDB:(const nc::utility::UTIDB &)_uti_db;

- (void)setContextSource:(const std::vector<VFSListingItem> &)_items;
- (void)setSharedContextSource:(std::shared_ptr<const std::vector<VFSListingItem>>)_items;
- (void)addManagedMenu:(NSMenu *)_menu;

@property(weak, nonatomic) PanelController *target;

@property(class, readonly, nonatomic) NSString *regularMenuIdentifier;
@property(class, readonly, nonatomic) NSString *alwaysOpenWithMenuIdentifier;

@end
