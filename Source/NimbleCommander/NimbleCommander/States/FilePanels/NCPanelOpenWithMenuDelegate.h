// Copyright (C) 2017-2024 Michael Kazakov. Subject to GNU General Public License version 3.
#pragma once

#include <NimbleCommander/Core/LaunchServices.h>
#include <VFS/VFS.h>
#include <Cocoa/Cocoa.h>
#include <functional>
#include <memory>
#include <span>
#include <vector>

@class PanelController;

namespace nc::utility {
class UTIDB;
}

namespace nc::panel {
class FileOpener;

// Looks up and merges the apps the Open With menu offers for _items, on its background queue. macOS
// reports compatible and default apps per file, so every local item (and the local parent of a ".."
// row) is looked up with _lookup and the results are intersected. Above
// LauchServicesHandlers::kDeduplicateThreshold, non-local items are sampled one per kind and
// extension, which is exact for them.
nc::core::LauchServicesHandlers
MergeOpenWithHandlers(std::span<const VFSListingItem> _items,
                      const std::function<nc::core::LauchServicesHandlers(const VFSListingItem &)> &_lookup);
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
