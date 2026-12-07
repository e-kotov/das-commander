// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#pragma once

#include <Cocoa/Cocoa.h>
#include <os/log.h>

// Hosts the Quick Look view of the Viewer's Preview mode.
// - The Quick Look view exists only while this view is in a window. Just before it leaves the window,
//   the window closes or another file is shown, it goes to UltraViewer's pool, which keeps slow
//   previews for later and closes the rest: Quick Look leaks its preview unless closed, and aborts
//   when closed outside a window or closed twice.
// - A file whose preview the pool kept is shown from it at once.
// - Shows the file's thumbnail while a slow preview loads.
// - Notes when the preview's content appears, for the "PreviewTiming" log.
@interface NCViewerQuickLookHost : NSView

// The file to preview, or nil.
@property(nonatomic, strong) NSURL *item;

@end

// Debug-level timing events of the Viewer's previews:
// log stream --level debug --predicate 'subsystem == "pro.ekotov.dascommander" && category == "PreviewTiming"'
os_log_t NCViewerPreviewTimingLog();
