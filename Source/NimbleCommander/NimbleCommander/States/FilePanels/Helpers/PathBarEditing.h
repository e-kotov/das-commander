// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
// Inspired by dajkim76/nimble-commander-ex commit 79c824f93f63d39cd081a5a8f07b7bafbf29d5f0.
#pragma once

#include <Base/Error.h>
#include <Cocoa/Cocoa.h>
#include <expected>
#include <functional>
#include <optional>
#include <string>
#include <string_view>

NS_ASSUME_NONNULL_BEGIN

namespace nc::panel {

using PathBarNavigationCompletion = std::function<void(const std::expected<void, nc::Error> &)>;
using PathBarEditNavigationHandler = std::function<void(const std::string &, PathBarNavigationCompletion)>;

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
// matching quotes, and relative paths against _cwd) without lexically collapsing `..`.
// Empty/whitespace-only input returns valid=false with an empty error_message (silent cancel).
[[nodiscard]] PathBarEditResult
ResolvePathBarEditInput(std::string_view _raw_input, std::string_view _home, std::string_view _cwd, bool _is_native_fs);

// Validates a resolved path for navigation.
// Non-native VFS paths return the un-collapsed path unchanged so the VFS reports its own errors.
// Native paths call ::stat on the un-collapsed path: missing paths and non-directories return
// std::nullopt; permission errors (EACCES/EPERM) remain allowed; existing directories that
// contain `.` or `..` components are canonicalized with ::realpath so symlink/.. follows kernel
// resolution while plain symlink paths stay un-expanded.
[[nodiscard]] std::optional<std::string> ResolveNavigablePathBarTarget(std::string_view _resolved_path,
                                                                       bool _is_native_fs) noexcept;

// Returns true when ResolveNavigablePathBarTarget accepts _resolved_path.
[[nodiscard]] bool ShouldNavigateToPathBarTarget(std::string_view _resolved_path, bool _is_native_fs) noexcept;

} // namespace nc::panel

// Inline path editor overlay (NSTextField + Cancel button) embedded inside NCPanelPathBarView.
@interface NCPanelPathBarEditView : NSView <NSTextFieldDelegate>

@property(nonatomic, readonly) NSTextField *textField;
@property(nonatomic, readonly) NSButton *cancelButton;
@property(nonatomic, readonly) bool editing;
@property(nonatomic, readonly, nullable) NSString *lastErrorMessage;
@property(nonatomic, copy, nullable) void (^onCommit)(NSString *input);
@property(nonatomic, copy, nullable) void (^onCancel)(bool restoreFocus);

- (void)applyFont:(NSFont *)font;
- (void)beginEditingWithString:(NSString *)initialPath font:(NSFont *)font;
- (void)endEditingAndNotifyCancel:(bool)notify restoreFocus:(bool)restoreFocus;
- (void)showErrorMessage:(NSString *)message;
- (void)clearErrorMessage;

@end

NS_ASSUME_NONNULL_END
