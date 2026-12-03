// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#pragma once

#include <Cocoa/Cocoa.h>

#include <cstddef>
#include <functional>
#include <memory>
#include <span>
#include <string_view>

namespace nc::term {

class Settings;

struct GhosttyShellCallbacks {
    std::function<void(std::span<const std::byte>)> on_user_input;
    std::function<void(std::span<const std::byte>)> on_terminal_reply;
    std::function<void(std::string_view)> on_title_changed;
    std::function<void(int sx, int sy)> on_screen_resized;
};

} // namespace nc::term

@interface NCGhosttyShellViewHost : NSObject

+ (nullable instancetype)createWithFrame:(NSRect)_frameRect
                                settings:(std::shared_ptr<nc::term::Settings>)_settings
                               callbacks:(nc::term::GhosttyShellCallbacks)_callbacks;

@property(nonatomic, readonly, nullable) NSView *view;
@property(nonatomic, readonly, nullable) NSFont *font;
@property(nonatomic, readonly) int cols;
@property(nonatomic, readonly) int rows;
@property(nonatomic, readonly) double charHeight;
@property(nonatomic, readonly) NSEdgeInsets contentInsets;
@property(nonatomic, readwrite) bool attachToBottom;
@property(nonatomic, readwrite) bool overlapped;
@property(nonatomic, readwrite) double nonOverlappedHeight;

- (double)bottomGapForLines:(int)_lines_amount inContainerHeight:(double)_containerHeight;
- (void)capturePromptSnapshot;
- (bool)isPromptLineClean;
- (void)feedChildOutput:(std::span<const std::byte>)_data;
- (void)scrollToBottom;
- (void)clearCallbacks;

@end
