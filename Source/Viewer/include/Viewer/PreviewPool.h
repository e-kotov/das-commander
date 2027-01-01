// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#pragma once

#include <Cocoa/Cocoa.h>
#include <Quartz/Quartz.h>
#include <VFS/VFSListing.h>
#include <Viewer/UltraViewer.h>
#include <optional>

namespace nc::config {
class Config;
}

// UltraViewer's previews (see UltraViewer.h): Quick Look views of slow kinds of files, kept after a
// Viewer stops showing them or loaded in the background while the file cursor rests on a file.
// - Kept views wait, still loading or drawn, in a window that is never shown. A Viewer takes the view
//   of the file it is about to show, so a view is in one place at a time.
// - Views are closed while they are still in a window: Quick Look aborts on a view closed outside one.
// - Kept views are dropped when they haven't been used for a while, when macOS reports memory
//   pressure, when their volume is about to be ejected, and in Low Power Mode unless allowed. A view of
//   a file that has changed since is never handed out.
// All methods are for the main queue.
@interface NCViewerPreviewPool : NSObject

@property(class, readonly, nonatomic) NCViewerPreviewPool *shared;

// The app's settings. Until they are set, nothing is kept or preloaded.
- (void)useConfig:(nc::config::Config &)_config;

// The priority for reading a file the user is waiting to see.
@property(readonly, nonatomic) qos_class_t loadingQOS;

// Whether a preview of this file could be kept, so its identity is worth reading.
- (bool)mayKeep:(NSURL *)_file;

// Hands out the kept view of this version of a file, drawn or still loading, or nil. The caller owns
// it from now on.
- (QLPreviewView *)takePreviewOf:(const nc::viewer::ultra::FileIdentity &)_file;

// Takes back a view whose Viewer no longer shows it. Call while the view is still in the Viewer's
// window: it is either moved to the pool's window or closed there.
- (void)keepPreview:(QLPreviewView *)_view of:(const nc::viewer::ultra::FileIdentity &)_file;

// A Viewer started loading this file's preview itself. Book loads count towards their spacing.
- (void)loadStartedFor:(const nc::viewer::ultra::FileIdentity &)_file;

// Call whenever a panel's cursor moves while no Viewer follows it: a slow preview is loaded in the
// background once the cursor rests.
- (void)cursorMovedTo:(const VFSListingItem &)_item config:(nc::config::Config &)_config;

// Drops a background load that hasn't started yet, for example when a Viewer opens and takes over.
// Every Viewer showing a file calls it, and so does closing a window or ejecting a volume.
- (void)cancelPending;

@end

// The identity of a file on disk, or nothing if it can't be read. Blocks on the file system.
std::optional<nc::viewer::ultra::FileIdentity> NCViewerFileIdentity(NSURL *_file);
