// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
// Inspired by dajkim76/nimble-commander-ex commit 79c824f93f63d39cd081a5a8f07b7bafbf29d5f0.
#pragma once

#include <Cocoa/Cocoa.h>
#include <string>
#include <string_view>

NS_ASSUME_NONNULL_BEGIN

namespace nc::panel {

struct PathBarEditContext {
    std::string home;
    std::string cwd;
    bool is_native_fs = true;
};

struct PathBarEditResult {
    bool valid = false;
    std::string resolved_path;
    std::string error_message;
};

// Trims, validates, and expands inline path bar input (including ~, ~user on native FS,
// matching quotes, and relative paths against _cwd).
// Empty/whitespace-only input returns valid=false with an empty error_message (silent cancel).
[[nodiscard]] PathBarEditResult
ResolvePathBarEditInput(std::string_view _raw_input, std::string_view _home, std::string_view _cwd, bool _is_native_fs);

// Validates whether a resolved path should be sent to panel navigation.
// Non-native VFS paths always return true so the VFS reports its own errors.
// Native paths return false for definitively missing paths or non-directories, and true
// for existing directories (including symlinks to directories) or permission errors (EACCES/EPERM).
[[nodiscard]] bool ShouldNavigateToPathBarTarget(std::string_view _resolved_path, bool _is_native_fs) noexcept;

} // namespace nc::panel

// Inline path editor overlay (NSTextField + Cancel button) embedded inside NCPanelPathBarView.
@interface NCPanelPathBarEditView : NSView <NSTextFieldDelegate>

@property(nonatomic, readonly) NSTextField *textField;
@property(nonatomic, readonly) NSButton *cancelButton;
@property(nonatomic, readonly) bool editing;
@property(nonatomic, copy, nullable) void (^onCommit)(NSString *input);
@property(nonatomic, copy, nullable) void (^onCancel)(bool restoreFocus);

- (void)applyFont:(NSFont *)font;
- (void)beginEditingWithString:(NSString *)initialPath font:(NSFont *)font;
- (void)endEditingAndNotifyCancel:(bool)notify restoreFocus:(bool)restoreFocus;

@end

NS_ASSUME_NONNULL_END
