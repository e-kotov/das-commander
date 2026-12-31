// Copyright (C) 2014-2017 Michael Kazakov. Subject to GNU General Public License version 3.
#pragma once
#include "MainWindowFilePanelState.h"

@class FilePanelsTabbedHolder;

@interface MainWindowFilePanelState (TabsSupport)

- (void)addNewTabToTabView:(NSTabView *)aTabView; // will actually call spawnNewTabInTabView
- (PanelController *)spawnNewTabInTabView:(NSTabView *)aTabView
                     autoDirectoryLoading:(bool)_load
                         activateNewPanel:(bool)_activate;

- (PanelController *)openUnlockedTabFromController:(PanelController *)_controller;
- (PanelController *)openUnlockedTabFromController:(PanelController *)_controller activate:(bool)_activate;
- (void)updateTabNameForController:(PanelController *)_controller;
- (void)closeTabForController:(PanelController *)_controller;
- (void)closeOtherTabsForController:(PanelController *)_controller;
- (void)updateTabBarsVisibility;
- (void)respawnRecentlyClosedCallout:(id)sender;

// Volumes bars above the file panels: show/hide them, hook up their buttons and mark the volume each side is on.
- (void)setupVolumesBars;
- (void)updateVolumesBarsVisibility;
- (void)updateVolumesBarsHighlight;

/**
 * if file panel is not active - return 0, otherwise return amount of tabs on active side
 */
- (unsigned)currentSideTabsCount;

- (void)selectPreviousFilePanelTab;
- (void)selectNextFilePanelTab;

@property(nonatomic, readonly) FilePanelsTabbedHolder *leftTabbedHolder;
@property(nonatomic, readonly) FilePanelsTabbedHolder *rightTabbedHolder;

@end
