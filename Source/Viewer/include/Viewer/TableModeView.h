// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#pragma once

#include "ViewerImplementationProtocol.h"
#include "Theme.h"
#include <Cocoa/Cocoa.h>
#include <VFS/VFS.h>

namespace nc::routedio {
class PosixIOInterface;
}

#include <chrono>
#include <filesystem>

@class NCViewerTableModeHost;

// The Table mode of the Viewer: CSV and TSV files as a table, read on demand (see TableModeHost.swift).
@interface NCViewerTableModeView : NSView <NCViewerImplementationProtocol>

- (instancetype)initWithFrame:(NSRect)_frame NS_UNAVAILABLE;
// Shows a local file, read directly.
- (instancetype)initWithFrame:(NSRect)_frame
                         path:(const std::filesystem::path &)_path
                        theme:(const nc::viewer::Theme &)_theme;

// Shows the Viewer's opened file. A local file is read directly. A file staged for random access (from
// an archive or a sequential connection) is read from the staged copy the Viewer already has, and any
// other file (e.g. on SFTP) through a second handle of its own. Nothing is copied, and leaving the file
// or the mode stops the reading.
- (instancetype)initWithFrame:(NSRect)_frame file:(VFSFilePtr)_file theme:(const nc::viewer::Theme &)_theme;

// Shows another file, e.g. after the Viewer refreshed a changed one.
- (void)attachToFile:(VFSFilePtr)_file;

// Shows another local file.
- (void)openPath:(const std::filesystem::path &)_path;

// For tests: read local files through the virtual file system as well, count the opens and reads
// there, and make the reads small, slow or failing as they can be on a server.
@property(class, nonatomic) bool readsLocalFilesThroughVFS;
@property(class, nonatomic, readonly) long vfsOpens;
// For tests: the I/O route for local files instead of RoutedIO::Default, or nullptr.
+ (void)setLocalFileIOForTests:(nc::routedio::PosixIOInterface *)_io;
@property(class, nonatomic, readonly) long vfsReads;
+ (void)setVFSReadLimit:(long)_bytes delay:(std::chrono::microseconds)_delay failing:(bool)_failing;

// The responder that receives the keyboard in this mode: the table's web view.
@property(nonatomic, readonly) NSResponder *keyboardResponder;

// Puts the keyboard focus into the table's filter field.
- (void)focusFilter;

@property(nonatomic, readonly) NCViewerTableModeHost *host;

// Called when the table cannot show the file at all (a UTF-16 file too large to convert), so that the
// Viewer shows it in another mode instead.
@property(nonatomic, copy) void (^cannotShow)(NSString *_reason);

@end
