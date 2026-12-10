// Copyright (C) 2026 Nimble Commander-Fork contributors. Subject to GNU General Public License version 3.
#pragma once

#include <AppKit/AppKit.h>
#include <VFS/VFSListing.h>

@interface NCFolderBriefInfoView : NSView
- (void)previewFolder:(const VFSListingItem &)_item showHidden:(bool)_show_hidden;
@end
