// Copyright (C) 2026 Das Commander contributors. Subject to GNU General Public License version 3.
#pragma once
#import <AppKit/AppKit.h>

@class MainWindowFilePanelState;

@interface NCNavigationSidebar : NSView
- (instancetype)initWithOwner:(MainWindowFilePanelState *)_owner;
- (void)reloadLocations;
- (void)saveWorkspace:(id)_sender;
@end
