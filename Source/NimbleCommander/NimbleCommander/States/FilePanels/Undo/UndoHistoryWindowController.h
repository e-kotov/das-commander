// Copyright (C) 2026 Michael Kazakov. Subject to GNU General Public License version 3.
#pragma once

#include <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@interface NCUndoHistoryWindowController : NSWindowController

+ (instancetype)shared;
- (void)toggleWindow:(nullable id)_sender;

@end

NS_ASSUME_NONNULL_END
