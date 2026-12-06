// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#pragma once

#include <Cocoa/Cocoa.h>
#include <VFS/VFSListing.h>

namespace nc::config {
class Config;
}

// Gets a slow-starting Quick Look previewer ready while the file cursor rests on a file it draws, so the
// first preview of that kind opens quickly. It previews a tiny stand-in file of its own in a view that
// is in no window: the file under the cursor is never read, and nothing appears on screen.
@interface NCViewerPreviewWarmer : NSObject

@property(class, readonly, nonatomic) NCViewerPreviewWarmer *shared;

// Call on the main queue whenever a panel's cursor moves.
- (void)cursorMovedTo:(const VFSListingItem &)_item config:(const nc::config::Config &)_config;

// Drops a warm-up that hasn't started yet, for example when the Viewer opens and takes over.
- (void)cancelPending;

@end
