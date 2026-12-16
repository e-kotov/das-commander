// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#pragma once

#include <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

// Owns the System Integration switches of Settings > General: "Open folders in Das Commander" (the public.folder
// handler) and "Handle Show in Finder from other apps" (NSFileViewer). The switches show the current macOS state and
// change it through nc::core::SystemIntegration. Only for the non-sandboxed build.
@interface NCSettingsSystemIntegration : NSObject

@property(nonatomic, readonly) NSSwitch *folderHandlerSwitch;
@property(nonatomic, readonly) NSSwitch *fileViewerSwitch;

// Reads the current macOS settings into the switches.
- (void)refresh;

@end

NS_ASSUME_NONNULL_END
