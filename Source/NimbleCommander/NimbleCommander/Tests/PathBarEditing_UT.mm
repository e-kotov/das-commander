// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "Tests.h"

#include <NimbleCommander/States/FilePanels/Helpers/PathBarEditing.h>
#include <NimbleCommander/States/FilePanels/NCPanelBreadcrumbsView.h>
#include <NimbleCommander/States/FilePanels/NCPanelPathBarController.h>
#include <NimbleCommander/States/FilePanels/NCPanelPathBarView.h>
#include <cerrno>
#include <fstream>

using namespace nc::panel;

#define PREFIX "PathBarEditing "

TEST_CASE(PREFIX "Trims whitespace and cancels silently on empty input")
{
    CHECK_FALSE(ResolvePathBarEditInput("", "/Users/me", "/tmp", true).valid);
    CHECK(ResolvePathBarEditInput("", "/Users/me", "/tmp", true).error_message.empty());
    CHECK_FALSE(ResolvePathBarEditInput("   \t\r\n  ", "/Users/me", "/tmp", true).valid);
    CHECK(ResolvePathBarEditInput("   \t\r\n  ", "/Users/me", "/tmp", true).error_message.empty());
}

TEST_CASE(PREFIX "Rejects embedded control characters")
{
    const auto with_newline = ResolvePathBarEditInput("/tmp/foo\nbar", "/Users/me", "/tmp", true);
    CHECK_FALSE(with_newline.valid);
    CHECK_FALSE(with_newline.error_message.empty());

    const auto with_nul = ResolvePathBarEditInput(std::string_view{"/tmp/a\0b", 8}, "/Users/me", "/tmp", true);
    CHECK_FALSE(with_nul.valid);
    CHECK_FALSE(with_nul.error_message.empty());
}

TEST_CASE(PREFIX "Expands tilde, quotes, and relative paths on native FS")
{
    const auto home_only = ResolvePathBarEditInput("~", "/Users/alice", "/tmp", true);
    REQUIRE(home_only.valid);
    CHECK(home_only.resolved_path == "/Users/alice");

    const auto home_sub = ResolvePathBarEditInput("  ~/Documents/notes/  ", "/Users/alice", "/tmp", true);
    REQUIRE(home_sub.valid);
    CHECK(home_sub.resolved_path == "/Users/alice/Documents/notes");

    const auto quoted = ResolvePathBarEditInput("'~/Desktop/My Folder/'", "/Users/alice", "/tmp", true);
    REQUIRE(quoted.valid);
    CHECK(quoted.resolved_path == "/Users/alice/Desktop/My Folder");

    const auto relative = ResolvePathBarEditInput("sub/../other/", "/Users/alice", "/tmp/work", true);
    REQUIRE(relative.valid);
    CHECK(relative.resolved_path == "/tmp/work/sub/../other");

    const auto root = ResolvePathBarEditInput("/", "/Users/alice", "/tmp", true);
    REQUIRE(root.valid);
    CHECK(root.resolved_path == "/");

    const auto unknown_user = ResolvePathBarEditInput("~no_such_das_commander_user_xyz", "/Users/alice", "/tmp", true);
    CHECK_FALSE(unknown_user.valid);
    CHECK_FALSE(unknown_user.error_message.empty());
}

TEST_CASE(PREFIX "Resolves non-native VFS paths without local home expansion")
{
    const auto tilde = ResolvePathBarEditInput("~", "/Users/alice", "/remote/dir", false);
    REQUIRE(tilde.valid);
    CHECK(tilde.resolved_path == "/");

    const auto rel = ResolvePathBarEditInput("child/", "/Users/alice", "/remote/dir", false);
    REQUIRE(rel.valid);
    CHECK(rel.resolved_path == "/remote/dir/child");
}

TEST_CASE(PREFIX "Validates native directory targets while allowing remote targets")
{
    const TempTestDir tmp;
    const auto dir = tmp.directory / "folder";
    const auto file = tmp.directory / "file.txt";
    const auto link = tmp.directory / "folder_link";
    std::filesystem::create_directory(dir);
    std::ofstream(file) << "data";
    std::filesystem::create_symlink(dir, link);

    CHECK(ShouldNavigateToPathBarTarget(dir.native(), true));
    CHECK(ShouldNavigateToPathBarTarget(link.native(), true));
    CHECK_FALSE(ShouldNavigateToPathBarTarget(file.native(), true));
    CHECK_FALSE(ShouldNavigateToPathBarTarget((tmp.directory / "missing").native(), true));

    CHECK(ShouldNavigateToPathBarTarget("/any/remote/path", false));
    CHECK_FALSE(ShouldNavigateToPathBarTarget("", false));
}

TEST_CASE(PREFIX "NCPanelPathBarController supports inline editing commit, escape, and focus loss")
{
    const TempTestDir tmp;
    const auto target_dir = tmp.directory / "dest";
    std::filesystem::create_directory(target_dir);

    NCPanelPathBarController *const controller = [[NCPanelPathBarController alloc] init];
    std::string navigated_to;
    controller.directoryContextProvider = [&]() -> std::optional<PanelPathContext> {
        return PanelPathContext{
            .verbose_full_path = tmp.directory.native() + "/",
            .directory_path = tmp.directory.native() + "/",
            .posix_path = tmp.directory.native(),
        };
    };
    controller.pathEditContextProvider = [&]() -> std::optional<PathBarEditContext> {
        return PathBarEditContext{
            .home = tmp.directory.native(),
            .cwd = tmp.directory.native(),
            .is_native_fs = true,
        };
    };
    controller.navigateToVFSPathCallback = [&](const std::string &path) { navigated_to = path; };

    [controller setDisplayPath:[NSString stringWithUTF8String:tmp.directory.c_str()]];
    CHECK_FALSE(controller.pathEditingActive);

    // Begin editing via empty-space click delegate hook.
    NCPanelPathBarView *const bar_view = static_cast<NCPanelPathBarView *>(controller.view);
    [controller breadcrumbsViewDidClickEmptySpace:bar_view.breadcrumbsView];
    CHECK(controller.pathEditingActive);
    CHECK_FALSE(bar_view.editView.hidden);
    CHECK(bar_view.breadcrumbsView.hidden);

    // Escape cancels cleanly back to breadcrumbs without navigating.
    [bar_view.editView control:bar_view.editView.textField
                      textView:[[NSTextView alloc] init]
           doCommandBySelector:@selector(cancelOperation:)];
    CHECK_FALSE(controller.pathEditingActive);
    CHECK(bar_view.editView.hidden);
    CHECK_FALSE(bar_view.breadcrumbsView.hidden);
    CHECK(navigated_to.empty());

    // Focus loss cancels cleanly back to breadcrumbs.
    [controller beginPathEditing];
    REQUIRE(controller.pathEditingActive);
    NSNotification *const note = [NSNotification notificationWithName:NSControlTextDidEndEditingNotification
                                                               object:bar_view.editView.textField];
    [bar_view.editView controlTextDidEndEditing:note];
    CHECK_FALSE(controller.pathEditingActive);
    CHECK(bar_view.editView.hidden);
    CHECK_FALSE(bar_view.breadcrumbsView.hidden);
    CHECK(navigated_to.empty());

    // Invalid (missing) path keeps editing active and does not navigate.
    [controller beginPathEditing];
    REQUIRE(controller.pathEditingActive);
    bar_view.editView.textField.stringValue = [NSString stringWithUTF8String:(tmp.directory / "missing").c_str()];
    [bar_view.editView control:bar_view.editView.textField
                      textView:[[NSTextView alloc] init]
           doCommandBySelector:@selector(insertNewline:)];
    CHECK(controller.pathEditingActive);
    CHECK(navigated_to.empty());

    // Valid tilde path commits, expands, exits edit mode, and navigates.
    bar_view.editView.textField.stringValue = @"~/dest/";
    [bar_view.editView control:bar_view.editView.textField
                      textView:[[NSTextView alloc] init]
           doCommandBySelector:@selector(insertNewline:)];
    CHECK_FALSE(controller.pathEditingActive);
    CHECK(bar_view.editView.hidden);
    CHECK_FALSE(bar_view.breadcrumbsView.hidden);
    CHECK(navigated_to == target_dir.native());

    [controller invalidate];
}

TEST_CASE(PREFIX "NCPanelPathBarController ignores beginPathEditing on non-directory plain paths")
{
    NCPanelPathBarController *const controller = [[NCPanelPathBarController alloc] init];
    [controller setDisplayPath:@"Temporary Panel"];
    [controller beginPathEditing];
    CHECK_FALSE(controller.pathEditingActive);
    [controller invalidate];
}

TEST_CASE(PREFIX "Preserves symlink/.. kernel resolution, rejects missing/.., and keeps literal trailing space")
{
    const TempTestDir tmp;
    const auto dir_a = tmp.directory / "a";
    const auto dir_b = tmp.directory / "b";
    const auto dir_b_child = dir_b / "child";
    const auto dest = tmp.directory / "dest";
    const auto foo = tmp.directory / "foo";
    const auto foo_space = tmp.directory / "foo ";
    std::filesystem::create_directories(dir_a);
    std::filesystem::create_directories(dir_b_child);
    std::filesystem::create_directory(dest);
    std::filesystem::create_directory(foo);
    std::filesystem::create_directory(foo_space);
    const auto link_to_b_child = dir_a / "link";
    std::filesystem::create_symlink(dir_b_child, link_to_b_child);

    // Symlink + `..` must resolve via kernel to canonical(tmp/b), NOT tmp/a.
    const auto sym_dotdot_input = (link_to_b_child / "..").native();
    const auto sym_dotdot_parsed =
        ResolvePathBarEditInput(sym_dotdot_input, tmp.directory.native(), dir_a.native(), true);
    REQUIRE(sym_dotdot_parsed.valid);
    CHECK(sym_dotdot_parsed.resolved_path == sym_dotdot_input);
    const auto sym_dotdot_target = ResolveNavigablePathBarTarget(sym_dotdot_parsed.resolved_path, true);
    REQUIRE(sym_dotdot_target.has_value());
    CHECK(*sym_dotdot_target == std::filesystem::canonical(dir_b).native());

    // Plain symlink without `.` or `..` stays un-expanded.
    const auto plain_link_target = ResolveNavigablePathBarTarget(link_to_b_child.native(), true);
    REQUIRE(plain_link_target.has_value());
    CHECK(*plain_link_target == link_to_b_child.native());

    // Nonexistent intermediate component `missing/../dest` must be rejected.
    const auto missing_mid_input = (tmp.directory / "missing" / ".." / "dest").native();
    const auto missing_mid_parsed =
        ResolvePathBarEditInput(missing_mid_input, tmp.directory.native(), tmp.directory.native(), true);
    REQUIRE(missing_mid_parsed.valid);
    CHECK(missing_mid_parsed.resolved_path == missing_mid_input);
    CHECK_FALSE(ResolveNavigablePathBarTarget(missing_mid_parsed.resolved_path, true).has_value());
    CHECK_FALSE(ShouldNavigateToPathBarTarget(missing_mid_parsed.resolved_path, true));

    NCPanelPathBarController *const controller = [[NCPanelPathBarController alloc] init];
    std::string navigated_to;
    controller.directoryContextProvider = [&]() -> std::optional<PanelPathContext> {
        return PanelPathContext{
            .verbose_full_path = foo_space.native() + "/",
            .directory_path = foo_space.native() + "/",
            .posix_path = foo_space.native(),
        };
    };
    controller.pathEditContextProvider = [&]() -> std::optional<PathBarEditContext> {
        return PathBarEditContext{
            .home = tmp.directory.native(),
            .cwd = foo_space.native(),
            .is_native_fs = true,
        };
    };
    controller.navigateToVFSPathCallback = [&](const std::string &path) { navigated_to = path; };

    [controller setDisplayPath:[NSString stringWithUTF8String:foo_space.c_str()]];
    NCPanelPathBarView *const bar_view = static_cast<NCPanelPathBarView *>(controller.view);

    // Nonexistent intermediate component rejected at controller boundary.
    [controller beginPathEditing];
    REQUIRE(controller.pathEditingActive);
    bar_view.editView.textField.stringValue = [NSString stringWithUTF8String:missing_mid_input.c_str()];
    [bar_view.editView control:bar_view.editView.textField
                      textView:[[NSTextView alloc] init]
           doCommandBySelector:@selector(insertNewline:)];
    CHECK(controller.pathEditingActive);
    CHECK(navigated_to.empty());
    CHECK(bar_view.editView.lastErrorMessage.length > 0);

    // Embedded NUL at controller boundary is rejected without truncating.
    static constexpr unichar kBadChars[] = {'/', 't', 'm', 'p', '/', 'a', 0, 'b'};
    NSString *const bad_ns = [NSString stringWithCharacters:kBadChars length:8];
    REQUIRE(bar_view.editView.onCommit != nil);
    bar_view.editView.onCommit(bad_ns);
    CHECK(controller.pathEditingActive);
    CHECK(navigated_to.empty());
    CHECK(bar_view.editView.lastErrorMessage.length > 0);

    // Accepting prefilled path ending in literal space navigates to "foo ", NOT "foo".
    bar_view.editView.textField.stringValue = [NSString stringWithUTF8String:foo_space.c_str()];
    [bar_view.editView control:bar_view.editView.textField
                      textView:[[NSTextView alloc] init]
           doCommandBySelector:@selector(insertNewline:)];
    CHECK_FALSE(controller.pathEditingActive);
    CHECK(navigated_to == foo_space.native());

    [controller invalidate];
}

TEST_CASE(PREFIX "Preserves double-click full-path selection and delays empty-space editing")
{
    NSWindow *const window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0., 0., 500., 28.)
                                                         styleMask:NSWindowStyleMaskBorderless
                                                           backing:NSBackingStoreBuffered
                                                             defer:NO];
    NCPanelPathBarController *const controller = [[NCPanelPathBarController alloc] init];
    NCPanelPathBarView *const bar_view = static_cast<NCPanelPathBarView *>(controller.view);
    bar_view.frame = NSMakeRect(0., 0., 500., 28.);
    bar_view.breadcrumbsView.emptySpaceClickDelayOverride = 0.03;
    window.contentView = bar_view;

    std::string navigated_to;
    controller.directoryContextProvider = [&]() -> std::optional<PanelPathContext> {
        return PanelPathContext{
            .verbose_full_path = "/alpha/beta/gamma/",
            .directory_path = "/alpha/beta/gamma/",
            .posix_path = "/alpha/beta/gamma",
        };
    };
    controller.navigateToVFSPathCallback = [&](const std::string &path) { navigated_to = path; };

    [controller setDisplayPath:@"/alpha/beta/gamma"];
    [window layoutIfNeeded];
    [bar_view.breadcrumbsView rebuildLayout];

    // Locate an empty-space point and a parent-crumb point using real hit testing.
    NSPoint empty_pt = NSMakePoint(2., 14.);
    bool found_empty = false;
    NSPoint parent_pt = NSZeroPoint;
    bool found_parent = false;
    for( CGFloat x = 2.; x < 498.; x += 2. ) {
        const NSPoint candidate = NSMakePoint(x, 14.);
        NSString *const hit = [bar_view.breadcrumbsView posixPathAtViewPoint:candidate
                                                           fallbackPOSIXPath:@"__EMPTY__"
                                                                   plainPath:nil];
        if( !found_empty && [hit isEqualToString:@"__EMPTY__"] ) {
            empty_pt = candidate;
            found_empty = true;
        }
        if( !found_parent && hit != nil && ![hit isEqualToString:@"__EMPTY__"] &&
            ![hit isEqualToString:@"/alpha/beta/gamma"] ) {
            parent_pt = candidate;
            found_parent = true;
        }
    }
    REQUIRE(found_empty);
    REQUIRE(found_parent);

    auto make_mouse_down = [&](NSPoint view_pt, NSInteger clicks) -> NSEvent * {
        const NSPoint win_pt = [bar_view.breadcrumbsView convertPoint:view_pt toView:nil];
        return [NSEvent mouseEventWithType:NSEventTypeLeftMouseDown
                                  location:win_pt
                             modifierFlags:0
                                 timestamp:0.
                              windowNumber:window.windowNumber
                                   context:nil
                               eventNumber:clicks
                                clickCount:clicks
                                  pressure:1.0f];
    };

    // Single click on empty space enters editing after the delay.
    [bar_view.breadcrumbsView mouseDown:make_mouse_down(empty_pt, 1)];
    CHECK_FALSE(controller.pathEditingActive);
    [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.12]];
    CHECK(controller.pathEditingActive);
    CHECK([controller cancelPathEditingIfActive]);

    // Double click on empty space cancels pending single-click edit and enters full-path selection.
    [bar_view.breadcrumbsView mouseDown:make_mouse_down(empty_pt, 1)];
    [bar_view.breadcrumbsView mouseDown:make_mouse_down(empty_pt, 2)];
    CHECK(controller.fullPathSelectionActive);
    CHECK_FALSE(controller.pathEditingActive);
    [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.12]];
    CHECK(controller.fullPathSelectionActive);
    CHECK_FALSE(controller.pathEditingActive);
    CHECK([controller cancelFullPathSelectionIfActive]);

    // Single click on a parent crumb navigates immediately.
    [bar_view.breadcrumbsView mouseDown:make_mouse_down(parent_pt, 1)];
    CHECK_FALSE(navigated_to.empty());
    CHECK(navigated_to != "/alpha/beta/gamma");
    CHECK_FALSE(controller.pathEditingActive);

    [controller invalidate];
}

TEST_CASE(PREFIX "Surfaces async navigation errors, ignores cancellations/stale errors, and preserves draft")
{
    NCPanelPathBarController *const controller = [[NCPanelPathBarController alloc] init];
    NCPanelPathBarView *const bar_view = static_cast<NCPanelPathBarView *>(controller.view);
    controller.directoryContextProvider = [&]() -> std::optional<PanelPathContext> {
        return PanelPathContext{
            .verbose_full_path = "/remote/start/",
            .directory_path = "/remote/start/",
            .posix_path = "/remote/start",
        };
    };
    controller.pathEditContextProvider = [&]() -> std::optional<PathBarEditContext> {
        return PathBarEditContext{
            .home = "/Users/me",
            .cwd = "/remote/start",
            .is_native_fs = false,
        };
    };

    PathBarNavigationCompletion pending_completion;
    std::string last_requested;
    controller.navigateFromPathEditCallback = [&](const std::string &path, PathBarNavigationCompletion completion) {
        last_requested = path;
        pending_completion = std::move(completion);
    };

    [controller setDisplayPath:@"/remote/start"];

    // 1. Async remote error keeps editor open, preserves draft, records error message.
    [controller beginPathEditing];
    REQUIRE(controller.pathEditingActive);
    bar_view.editView.textField.stringValue = @"/remote/forbidden";
    [bar_view.editView control:bar_view.editView.textField
                      textView:[[NSTextView alloc] init]
           doCommandBySelector:@selector(insertNewline:)];
    CHECK(controller.pathEditingActive);
    CHECK(last_requested == "/remote/forbidden");
    REQUIRE(pending_completion != nullptr);

    pending_completion(std::unexpected(nc::Error{nc::Error::POSIX, EACCES}));
    CHECK(controller.pathEditingActive);
    CHECK([bar_view.editView.textField.stringValue isEqualToString:@"/remote/forbidden"]);
    CHECK(bar_view.editView.lastErrorMessage.length > 0);
    CHECK([bar_view.editView.lastErrorMessage containsString:@"/remote/forbidden"]);

    // 2. Subsequent valid retry succeeds and exits edit mode.
    bar_view.editView.textField.stringValue = @"/remote/ok";
    [bar_view.editView control:bar_view.editView.textField
                      textView:[[NSTextView alloc] init]
           doCommandBySelector:@selector(insertNewline:)];
    CHECK(controller.pathEditingActive);
    CHECK(last_requested == "/remote/ok");
    pending_completion({});
    CHECK_FALSE(controller.pathEditingActive);
    CHECK(bar_view.editView.lastErrorMessage == nil);

    // 3. Cancellation (ECANCELED) is ignored silently while keeping editor open.
    [controller beginPathEditing];
    bar_view.editView.textField.stringValue = @"/remote/cancelled";
    [bar_view.editView control:bar_view.editView.textField
                      textView:[[NSTextView alloc] init]
           doCommandBySelector:@selector(insertNewline:)];
    REQUIRE(controller.pathEditingActive);
    pending_completion(std::unexpected(nc::Error{nc::Error::POSIX, ECANCELED}));
    CHECK(controller.pathEditingActive);
    CHECK(bar_view.editView.lastErrorMessage == nil);

    // 4. Stale error arriving after cancel is ignored.
    PathBarNavigationCompletion stale_completion = std::move(pending_completion);
    CHECK([controller cancelPathEditingIfActive]);
    CHECK_FALSE(controller.pathEditingActive);
    stale_completion(std::unexpected(nc::Error{nc::Error::POSIX, EIO}));
    CHECK_FALSE(controller.pathEditingActive);
    CHECK(bar_view.editView.lastErrorMessage == nil);

    [controller invalidate];
}
