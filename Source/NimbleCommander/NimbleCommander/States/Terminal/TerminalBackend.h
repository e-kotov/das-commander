// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#pragma once

#include <Term/GhosttyBackend.h>

#ifdef __OBJC__
#import <Cocoa/Cocoa.h>
#endif

namespace nc::term {

[[nodiscard]] TerminalBackend SelectedTerminalBackend();

} // namespace nc::term

#ifdef __OBJC__

@interface NCTerminalBackendPreferencesHelper : NSObject

+ (nullable instancetype)attachToPreferencesView:(nullable NSView *)_view;

@end

#endif
