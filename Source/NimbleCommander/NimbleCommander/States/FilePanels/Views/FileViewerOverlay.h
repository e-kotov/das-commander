// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#pragma once

#include <Cocoa/Cocoa.h>
#include <VFS/VFSListing.h>

@class PanelController;

@interface NCFileViewerOverlay : NSView

- (instancetype)initWithPanel:(PanelController *)_panel;
@property(nonatomic, readonly, weak) PanelController *sourcePanel;
- (void)previewItem:(const VFSListingItem &)_item;

@end
