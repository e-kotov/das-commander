// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#pragma once

#include "GhosttyBackend.h"

#if defined(DAS_ENABLE_GHOSTTY) && DAS_ENABLE_GHOSTTY

#include "GhosttyVTAdapter.h"
#include "Settings.h"
#include <Utility/FPSLimitedDrawer.h>

#include <Cocoa/Cocoa.h>

#include <cstddef>
#include <functional>
#include <memory>
#include <span>

@interface NCGhosttyTermView : NSView <NSTextInputClient, ViewWithFPSLimitedDrawer, NSMenuItemValidation>

- (instancetype)initWithFrame:(NSRect)_frameRect NS_UNAVAILABLE;
- (instancetype)initWithCoder:(NSCoder *)_coder NS_UNAVAILABLE;
- (instancetype)initWithFrame:(NSRect)_frameRect settings:(std::shared_ptr<nc::term::Settings>)_settings;

@property(nonatomic, readonly) FPSLimitedDrawer *fpsDrawer;
@property(nonatomic, readonly) NSFont *font;
@property(nonatomic, readonly) int cols;
@property(nonatomic, readonly) int rows;
@property(nonatomic, readonly) double charWidth;
@property(nonatomic, readonly) double charHeight;
@property(nonatomic, readonly) NSEdgeInsets contentInsets;
@property(nonatomic, readwrite) bool attachToBottom;
@property(nonatomic, readwrite) bool overlapped;
@property(nonatomic, readwrite) double nonOverlappedHeight;
@property(nonatomic, readwrite) std::function<void(int sx, int sy)> onScreenResized;

- (nc::term::ghostty::GhosttyVTAdapter &)adapter;
- (void)setCallbacks:(nc::term::ghostty::AdapterCallbacks)_callbacks;
- (void)clearCallbacks;

// Safe to call from ShellTask's background I/O thread.
- (void)feedOutput:(std::span<const std::byte>)_bytes;

- (void)scrollToBottom;
- (void)syncDisplayAfterStateChange;
- (void)deselectAll:(id)_sender;
- (int)topPaddingRowsForContent;
- (NSRect)terminalRenderRect;

@end

#endif // defined(DAS_ENABLE_GHOSTTY) && DAS_ENABLE_GHOSTTY
