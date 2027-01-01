// Copyright (C) 2026 Das Commander contributors. Subject to GNU General Public License version 3.
#pragma once

#import <AppKit/AppKit.h>
#include <VFS/VFS_fwd.h>
#include <vector>

NS_ASSUME_NONNULL_BEGIN

@interface NCFileCollectorShelf : NSView
@property(nonatomic, copy, nullable) void (^closeShelf)();
@property(nonatomic, copy, nullable) void (^openLocation)(NSURL *_url, bool _reveal);
+ (BOOL)flushSavedCollectionsIfOpen;
- (instancetype)initWithFrame:(NSRect)_frame;
- (void)addItems:(const std::vector<VFSListingItem> &)_items;
@end

NS_ASSUME_NONNULL_END
