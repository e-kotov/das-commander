// Copyright (C) 2026 Das Commander contributors. Subject to GNU General Public License version 3.
#pragma once
#import <AppKit/AppKit.h>

@interface NCNavigationFolderTree : NSScrollView
@property(nonatomic, copy) void (^openFolder)(NSURL *_url);
@end
