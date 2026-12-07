// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#pragma once

#include <Cocoa/Cocoa.h>
#include <Panel/PanelViewKeystrokeSink.h>
#include <Panel/PanelDataTree.h>

@class PanelController;

namespace nc::panel {
inline constexpr auto ExpandableFoldersConfigKey = "filePanel.presentation.expandableFolders";
}

// Expandable folders of a List presentation: the keys, the disclosure triangles, the background
// listing of the expanded folders and the watching of their changes. The model side lives in
// Panel/PanelDataTree.h.
@interface NCPanelTreeController : NSObject <NCPanelViewKeystrokeSink>

- (instancetype)initWithPanel:(PanelController *)_panel;

// Applies the global setting to this panel's model.
- (void)setEnabled:(bool)_enabled;

// True when the folders can be expanded right now: enabled, a List presentation, a directory.
@property(nonatomic, readonly) bool isActive;

- (void)performCommand:(const nc::panel::data::TreeCommand &)_command;
- (void)toggleItemAtSortPosition:(int)_position all:(bool)_all;

// Called by the panel controller.
- (void)refreshDiscardingCaches:(bool)_force;
- (void)panelPathChanged;
- (void)presentationChanged;

@end
