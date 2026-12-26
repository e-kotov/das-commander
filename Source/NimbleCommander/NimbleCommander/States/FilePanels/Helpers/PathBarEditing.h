// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
// Inspired by dajkim76/nimble-commander-ex commit 79c824f93f63d39cd081a5a8f07b7bafbf29d5f0.
#pragma once

#include <Base/Error.h>
#include <Cocoa/Cocoa.h>
#include <VFS/VFSDeclarations.h>
#include <cstdint>
#include <expected>
#include <functional>
#include <optional>
#include <string>
#include <string_view>

@class PanelController;

NS_ASSUME_NONNULL_BEGIN

namespace nc::panel {

using PathBarNavigationCompletion = std::function<void(const std::expected<void, nc::Error> &)>;
using PathBarNavigationCancel = std::function<void()>;
using PathBarEditNavigationHandler =
    std::function<PathBarNavigationCancel(const std::string &, PathBarNavigationCompletion)>;

enum class PathBarDotSegmentPolicy : uint8_t {
    PreserveForHost,    // Native FS and POSIX SFTP: let kernel/server resolve symlinks & '..'
    NormalizeLexically, // Archives, FTP/WebDAV caches, virtual hosts: lexically resolve '.' / '..'
};

struct PathBarEditContext {
    std::string home;
    std::string cwd;
    bool is_native_fs = true;
    PathBarDotSegmentPolicy dot_segment_policy = PathBarDotSegmentPolicy::PreserveForHost;
};

struct PathBarEditResult {
    bool valid = false;
    std::string resolved_path;
    std::string error_message;
};

// Returns the dot-segment normalization policy for _host. Native filesystems, SFTP (where POSIX
// servers resolve symlink/..), null hosts, and unknown writable hosts preserve `.` and `..`;
// immutable hosts, archives, FTP/WebDAV, PSFS, and XAttr hosts normalize lexically.
[[nodiscard]] PathBarDotSegmentPolicy PathBarDotSegmentPolicyForHost(const VFSHost *_Nullable _host) noexcept;

// Trims, validates, and expands inline path bar input (including ~, ~user on native FS,
// matching quotes, and relative paths against _cwd). Native paths and hosts using
// PathBarDotSegmentPolicy::PreserveForHost (such as SFTP) keep `.` and `..` un-collapsed so the
// kernel or remote server resolves symlinks and rejects nonexistent intermediate components;
// non-native hosts using PathBarDotSegmentPolicy::NormalizeLexically (such as archives) are
// lexically normalized. Native FS never lexically normalizes regardless of _dot_segment_policy.
// Empty/whitespace-only input returns valid=false with an empty error_message (silent cancel).
[[nodiscard]] PathBarEditResult
ResolvePathBarEditInput(std::string_view _raw_input,
                        std::string_view _home,
                        std::string_view _cwd,
                        bool _is_native_fs,
                        PathBarDotSegmentPolicy _dot_segment_policy = PathBarDotSegmentPolicy::PreserveForHost);

// Validates a resolved path for navigation.
// Non-native VFS paths return the resolved path unchanged so the VFS reports its own errors.
// Native paths call ::stat on the un-collapsed path: missing paths and non-directories return
// std::nullopt; permission errors (EACCES/EPERM) remain allowed; existing directories that
// contain `.` or `..` components are canonicalized with ::realpath so symlink/.. follows kernel
// resolution while plain symlink paths stay un-expanded.
[[nodiscard]] std::optional<std::string> ResolveNavigablePathBarTarget(std::string_view _resolved_path,
                                                                       bool _is_native_fs) noexcept;

// Returns true when ResolveNavigablePathBarTarget accepts _resolved_path.
[[nodiscard]] bool ShouldNavigateToPathBarTarget(std::string_view _resolved_path, bool _is_native_fs) noexcept;

// Starts an asynchronous user-initiated directory change on _panel and returns a closure that
// cancels only that specific navigation epoch if it is still current.
PathBarNavigationCancel StartPathBarDirectoryChange(PanelController *_Nullable _panel,
                                                    const std::string &_path,
                                                    PathBarNavigationCompletion _completion);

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
