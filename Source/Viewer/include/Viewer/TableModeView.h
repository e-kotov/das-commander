// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#pragma once

#include "ViewerImplementationProtocol.h"
#include "Theme.h"
#include <Cocoa/Cocoa.h>

#include <filesystem>

@class NCViewerTableModeHost;

// The Table mode of the Viewer: CSV and TSV files as a table, read on demand (see TableModeHost.swift).
@interface NCViewerTableModeView : NSView <NCViewerImplementationProtocol>

- (instancetype)initWithFrame:(NSRect)_frame NS_UNAVAILABLE;
- (instancetype)initWithFrame:(NSRect)_frame
                         path:(const std::filesystem::path &)_path
                        theme:(const nc::viewer::Theme &)_theme;

// The responder that receives the keyboard in this mode: the table's web view.
@property(nonatomic, readonly) NSResponder *keyboardResponder;

// Puts the keyboard focus into the table's filter field.
- (void)focusFilter;

@property(nonatomic, readonly) NCViewerTableModeHost *host;

@end
