// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "Tests.h"

#include <NimbleCommander/States/FilePanels/Helpers/PathBarEditing.h>
#include <NimbleCommander/States/FilePanels/NCPanelBreadcrumbsView.h>
#include <NimbleCommander/States/FilePanels/NCPanelPathBarController.h>
#include <NimbleCommander/States/FilePanels/NCPanelPathBarView.h>
#include <NimbleCommander/States/FilePanels/PanelController.h>
#include <cerrno>
#include <chrono>
#include <fstream>
#include <vector>

using namespace nc::panel;

#define PREFIX "PathBarEditing "

namespace {

void DrainMainQueueForTest()
{
    __block bool reached = false;
    dispatch_async(dispatch_get_main_queue(), ^{
      reached = true;
    });
    const auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(2);
    while( !reached && std::chrono::steady_clock::now() < deadline )
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.01, false);
}

} // namespace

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

    const auto dotdot = ResolvePathBarEditInput("..", "/Users/alice", "/dir", false);
    REQUIRE(dotdot.valid);
    CHECK(dotdot.resolved_path == "/");
    const auto dotdot_target = ResolveNavigablePathBarTarget(dotdot.resolved_path, false);
    REQUIRE(dotdot_target.has_value());
    CHECK(*dotdot_target == "/");

    const auto rel_dotdot = ResolvePathBarEditInput("../other/", "/Users/alice", "/dir/sub", false);
    REQUIRE(rel_dotdot.valid);
    CHECK(rel_dotdot.resolved_path == "/dir/other");

    const auto clamp_root = ResolvePathBarEditInput("/../../", "/Users/alice", "/dir", false);
    REQUIRE(clamp_root.valid);
    CHECK(clamp_root.resolved_path == "/");

    const auto literal_space = ResolvePathBarEditInput("/archive/foo ", "/Users/alice", "/archive/foo ", false);
    REQUIRE(literal_space.valid);
    CHECK(literal_space.resolved_path == "/archive/foo ");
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
    std::string navigated_to;

    @autoreleasepool {
        NCPanelPathBarController *const controller = [[NCPanelPathBarController alloc] init];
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
    DrainMainQueueForTest();
}

TEST_CASE(PREFIX "NCPanelPathBarController ignores beginPathEditing on non-directory plain paths")
{
    @autoreleasepool {
        NCPanelPathBarController *const controller = [[NCPanelPathBarController alloc] init];
        [controller setDisplayPath:@"Temporary Panel"];
        [controller beginPathEditing];
        CHECK_FALSE(controller.pathEditingActive);
        [controller invalidate];
    }
    DrainMainQueueForTest();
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

    std::string navigated_to;
    @autoreleasepool {
        NCPanelPathBarController *const controller = [[NCPanelPathBarController alloc] init];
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

        // Embedded NUL at controller boundary is rejected without truncating to tmp.directory.
        NSString *const tmp_prefix = [NSString stringWithUTF8String:tmp.directory.c_str()];
        REQUIRE(tmp_prefix != nil);
        std::vector<unichar> bad_chars(tmp_prefix.length + 2);
        [tmp_prefix getCharacters:bad_chars.data() range:NSMakeRange(0, tmp_prefix.length)];
        bad_chars[tmp_prefix.length] = 0;
        bad_chars[tmp_prefix.length + 1] = 'b';
        NSString *const bad_ns = [NSString stringWithCharacters:bad_chars.data() length:bad_chars.size()];
        REQUIRE(bar_view.editView.onCommit != nil);
        bar_view.editView.onCommit(bad_ns);
        CHECK(controller.pathEditingActive);
        CHECK(navigated_to.empty());
        NSString *const nul_error = bar_view.editView.lastErrorMessage;
        CHECK(nul_error.length > 0);
        CHECK([nul_error localizedCaseInsensitiveContainsString:@"invalid control characters"]);

        // Accepting prefilled path ending in literal space navigates to "foo ", NOT "foo".
        bar_view.editView.textField.stringValue = [NSString stringWithUTF8String:foo_space.c_str()];
        [bar_view.editView control:bar_view.editView.textField
                          textView:[[NSTextView alloc] init]
               doCommandBySelector:@selector(insertNewline:)];
        CHECK_FALSE(controller.pathEditingActive);
        CHECK(navigated_to == foo_space.native());

        [controller invalidate];
    }
    DrainMainQueueForTest();
}

TEST_CASE(PREFIX "Preserves double-click full-path selection and delays empty-space editing")
{
    std::string navigated_to;
    @autoreleasepool {
        [NSApplication sharedApplication];
        NSWindow *const window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0., 0., 500., 200.)
                                                             styleMask:NSWindowStyleMaskBorderless
                                                               backing:NSBackingStoreBuffered
                                                                 defer:NO];
        window.releasedWhenClosed = NO;
        NSView *const container = [[NSView alloc] initWithFrame:NSMakeRect(0., 0., 500., 200.)];
        NSView *const sibling_view = [[NSView alloc] initWithFrame:NSMakeRect(0., 0., 500., 172.)];
        NCPanelPathBarController *const controller = [[NCPanelPathBarController alloc] init];
        NCPanelPathBarView *const bar_view = static_cast<NCPanelPathBarView *>(controller.view);
        bar_view.frame = NSMakeRect(0., 172., 500., 28.);
        bar_view.breadcrumbsView.emptySpaceClickDelayOverride = 0.03;
        [container addSubview:sibling_view];
        [container addSubview:bar_view];
        window.contentView = container;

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

        // Clicking a sibling view in the same window cancels the pending empty-space click via local event monitor.
        bar_view.breadcrumbsView.emptySpaceClickDelayOverride = 0.05;
        [bar_view.breadcrumbsView mouseDown:make_mouse_down(empty_pt, 1)];
        const NSPoint sibling_pt = [sibling_view convertPoint:NSMakePoint(20., 20.) toView:nil];
        NSEvent *const sibling_click = [NSEvent mouseEventWithType:NSEventTypeLeftMouseDown
                                                          location:sibling_pt
                                                     modifierFlags:0
                                                         timestamp:0.
                                                      windowNumber:window.windowNumber
                                                           context:nil
                                                       eventNumber:10
                                                        clickCount:1
                                                          pressure:1.0f];
        [NSApp postEvent:sibling_click atStart:NO];
        NSEvent *const dequeued_click = [NSApp nextEventMatchingMask:NSEventMaskLeftMouseDown
                                                           untilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]
                                                              inMode:NSDefaultRunLoopMode
                                                             dequeue:YES];
        REQUIRE(dequeued_click != nil);
        [NSApp sendEvent:dequeued_click];
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.12]];
        CHECK_FALSE(controller.pathEditingActive);
        CHECK(window.firstResponder != bar_view.editView.textField);

        // Pressing a key cancels the pending empty-space click via local event monitor.
        [bar_view.breadcrumbsView mouseDown:make_mouse_down(empty_pt, 1)];
        NSEvent *const key_down = [NSEvent keyEventWithType:NSEventTypeKeyDown
                                                   location:NSZeroPoint
                                              modifierFlags:0
                                                  timestamp:0.
                                               windowNumber:window.windowNumber
                                                    context:nil
                                                 characters:@"a"
                                charactersIgnoringModifiers:@"a"
                                                  isARepeat:NO
                                                    keyCode:0];
        [NSApp postEvent:key_down atStart:NO];
        NSEvent *const dequeued_key = [NSApp nextEventMatchingMask:NSEventMaskKeyDown
                                                         untilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]
                                                            inMode:NSDefaultRunLoopMode
                                                           dequeue:YES];
        REQUIRE(dequeued_key != nil);
        [NSApp sendEvent:dequeued_key];
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.12]];
        CHECK_FALSE(controller.pathEditingActive);
        CHECK(window.firstResponder != bar_view.editView.textField);

        // Single click on a parent crumb navigates immediately.
        [bar_view.breadcrumbsView mouseDown:make_mouse_down(parent_pt, 1)];
        CHECK_FALSE(navigated_to.empty());
        CHECK(navigated_to != "/alpha/beta/gamma");
        CHECK_FALSE(controller.pathEditingActive);

        [controller invalidate];
        window.contentView = nil;
        [window orderOut:nil];
        [window close];
        DrainMainQueueForTest();
    }
}

TEST_CASE(PREFIX "Surfaces async navigation errors, ignores cancellations/stale errors, and preserves draft")
{
    PathBarNavigationCompletion pending_completion;
    std::string last_requested;
    int cancel_count = 0;

    @autoreleasepool {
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

        controller.navigateFromPathEditCallback =
            [&](const std::string &path, PathBarNavigationCompletion completion) -> PathBarNavigationCancel {
            last_requested = path;
            pending_completion = std::move(completion);
            return [&cancel_count] { ++cancel_count; };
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

        // 2. Subsequent valid retry succeeds and exits edit mode without cancelling the completed request.
        bar_view.editView.textField.stringValue = @"/remote/ok";
        [bar_view.editView control:bar_view.editView.textField
                          textView:[[NSTextView alloc] init]
               doCommandBySelector:@selector(insertNewline:)];
        CHECK(controller.pathEditingActive);
        CHECK(last_requested == "/remote/ok");
        pending_completion({});
        CHECK_FALSE(controller.pathEditingActive);
        CHECK(bar_view.editView.lastErrorMessage == nil);
        CHECK(cancel_count == 0);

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

        // 4. Stale error arriving after cancel is ignored and cancel callback runs once.
        PathBarNavigationCompletion stale_completion = std::move(pending_completion);
        CHECK([controller cancelPathEditingIfActive]);
        CHECK_FALSE(controller.pathEditingActive);
        CHECK(cancel_count == 0); // ECANCELED already terminated request 3.
        stale_completion(std::unexpected(nc::Error{nc::Error::POSIX, EIO}));
        CHECK_FALSE(controller.pathEditingActive);
        CHECK(bar_view.editView.lastErrorMessage == nil);

        [controller invalidate];
    }
    DrainMainQueueForTest();
}

TEST_CASE(PREFIX "Cancels pending remote navigation on Escape, Cancel button, focus loss, and supersede")
{
    std::string panel_path = "/remote/start";
    struct PendingCall {
        std::string path;
        PathBarNavigationCompletion completion;
        int cancels = 0;
    };
    std::vector<std::shared_ptr<PendingCall>> calls;

    @autoreleasepool {
        NCPanelPathBarController *const controller = [[NCPanelPathBarController alloc] init];
        NCPanelPathBarView *const bar_view = static_cast<NCPanelPathBarView *>(controller.view);
        controller.directoryContextProvider = [&]() -> std::optional<PanelPathContext> {
            return PanelPathContext{
                .verbose_full_path = panel_path + "/",
                .directory_path = panel_path + "/",
                .posix_path = panel_path,
            };
        };
        controller.pathEditContextProvider = [&]() -> std::optional<PathBarEditContext> {
            return PathBarEditContext{
                .home = "/Users/me",
                .cwd = panel_path,
                .is_native_fs = false,
            };
        };

        controller.navigateFromPathEditCallback =
            [&](const std::string &path, PathBarNavigationCompletion completion) -> PathBarNavigationCancel {
            auto call = std::make_shared<PendingCall>();
            call->path = path;
            call->completion = std::move(completion);
            calls.push_back(call);
            return [call] { ++call->cancels; };
        };

        auto submit = [&](NSString *input) {
            bar_view.editView.textField.stringValue = input;
            [bar_view.editView control:bar_view.editView.textField
                              textView:[[NSTextView alloc] init]
                   doCommandBySelector:@selector(insertNewline:)];
        };

        [controller setDisplayPath:@"/remote/start"];

        // 1. Escape cancels in-flight request and ignores late success.
        [controller beginPathEditing];
        submit(@"/remote/escape");
        REQUIRE(calls.size() == 1);
        [bar_view.editView control:bar_view.editView.textField
                          textView:[[NSTextView alloc] init]
               doCommandBySelector:@selector(cancelOperation:)];
        CHECK(calls[0]->cancels == 1);
        CHECK_FALSE(controller.pathEditingActive);
        calls[0]->completion({});
        CHECK(panel_path == "/remote/start");

        // 2. Cancel button performClick: cancels in-flight request and ignores late success.
        [controller beginPathEditing];
        submit(@"/remote/button");
        REQUIRE(calls.size() == 2);
        [bar_view.editView.cancelButton performClick:nil];
        CHECK(calls[1]->cancels == 1);
        CHECK_FALSE(controller.pathEditingActive);
        calls[1]->completion({});
        CHECK(panel_path == "/remote/start");

        // 3. Focus loss cancels in-flight request and ignores late success.
        [controller beginPathEditing];
        submit(@"/remote/focus");
        REQUIRE(calls.size() == 3);
        NSNotification *const note = [NSNotification notificationWithName:NSControlTextDidEndEditingNotification
                                                                   object:bar_view.editView.textField];
        [bar_view.editView controlTextDidEndEditing:note];
        CHECK(calls[2]->cancels == 1);
        CHECK_FALSE(controller.pathEditingActive);
        calls[2]->completion({});
        CHECK(panel_path == "/remote/start");

        // 4. Superseded submission cancels the prior request while leaving the new one active.
        [controller beginPathEditing];
        submit(@"/remote/first");
        REQUIRE(calls.size() == 4);
        CHECK(calls[3]->cancels == 0);
        submit(@"/remote/second");
        REQUIRE(calls.size() == 5);
        CHECK(calls[3]->cancels == 1);
        CHECK(calls[4]->cancels == 0);
        CHECK(controller.pathEditingActive);
        calls[3]->completion({});
        CHECK(controller.pathEditingActive);
        CHECK(panel_path == "/remote/start");
        CHECK([controller cancelPathEditingIfActive]);
        CHECK(calls[4]->cancels == 1);

        [controller invalidate];
    }
    DrainMainQueueForTest();
}

@interface NCPathBarTestPanelControllerStub : NSObject
@property(nonatomic) uint64_t currentEpoch;
@property(nonatomic) uint64_t lastCancelledEpoch;
@property(nonatomic) int cancelCalls;
@property(nonatomic) bool rejectSync;
@property(nonatomic) std::string lastRequestedDirectory;
@property(nonatomic) std::shared_ptr<nc::panel::DirectoryChangeRequest> lastRequest;
- (const VFSHostPtr &)vfs;
- (void)setVfs:(VFSHostPtr)vfs;
- (std::expected<void, nc::Error>)GoToDirWithContext:(std::shared_ptr<nc::panel::DirectoryChangeRequest>)_context;
- (bool)cancelDirectoryChangeWithEpoch:(uint64_t)_epoch;
@end

@implementation NCPathBarTestPanelControllerStub {
    VFSHostPtr m_VFS;
}
@synthesize currentEpoch = _currentEpoch;
@synthesize lastCancelledEpoch = _lastCancelledEpoch;
@synthesize cancelCalls = _cancelCalls;
@synthesize rejectSync = _rejectSync;
@synthesize lastRequestedDirectory = _lastRequestedDirectory;
@synthesize lastRequest = _lastRequest;

- (const VFSHostPtr &)vfs
{
    return m_VFS;
}

- (void)setVfs:(VFSHostPtr)vfs
{
    m_VFS = std::move(vfs);
}

- (std::expected<void, nc::Error>)GoToDirWithContext:(std::shared_ptr<nc::panel::DirectoryChangeRequest>)_context
{
    const uint64_t epoch = ++_currentEpoch;
    if( _context && _context->LoadingResultEpoch )
        *_context->LoadingResultEpoch = epoch;
    if( _rejectSync )
        return std::unexpected(nc::Error{nc::Error::POSIX, EINVAL});
    _lastRequestedDirectory = _context ? _context->RequestedDirectory : std::string{};
    _lastRequest = std::move(_context);
    return {};
}

- (bool)cancelDirectoryChangeWithEpoch:(uint64_t)_epoch
{
    ++_cancelCalls;
    _lastCancelledEpoch = _epoch;
    if( _epoch == 0 || _currentEpoch != _epoch )
        return false;
    ++_currentEpoch;
    _lastRequest.reset();
    return true;
}
@end

TEST_CASE(PREFIX "StartPathBarDirectoryChange cancels only its submitted epoch and handles sync rejection")
{
    bool got_error = false;
    int64_t error_code = 0;
    @autoreleasepool {
        NCPathBarTestPanelControllerStub *const stub = [[NCPathBarTestPanelControllerStub alloc] init];
        const VFSHostPtr &dummy_host = VFSHost::DummyHost();
        [stub setVfs:dummy_host];
        PanelController *const panel = reinterpret_cast<PanelController *>(stub);

        // 1. Cancel cancels the exact submitted epoch and prevents a late listing install.
        auto cancel_first = StartPathBarDirectoryChange(panel, "/remote/slow", nullptr);
        REQUIRE(cancel_first != nullptr);
        REQUIRE(stub.lastRequest != nullptr);
        CHECK(stub.lastRequest->RequestedDirectory == "/remote/slow");
        CHECK(stub.lastRequest->VFS == dummy_host);
        CHECK(stub.lastRequest->PerformAsynchronous);
        CHECK(stub.lastRequest->InitiatedByUser);
        REQUIRE(stub.lastRequest->LoadingResultEpoch != nullptr);
        const uint64_t first_epoch = *stub.lastRequest->LoadingResultEpoch;
        CHECK(first_epoch == stub.currentEpoch);

        cancel_first();
        CHECK(stub.cancelCalls == 1);
        CHECK(stub.lastCancelledEpoch == first_epoch);
        CHECK(stub.currentEpoch != first_epoch);
        CHECK(stub.lastRequest == nullptr);

        // 2. Old cancel closure does not cancel a newer epoch.
        auto cancel_one = StartPathBarDirectoryChange(panel, "/remote/one", nullptr);
        REQUIRE(cancel_one != nullptr);
        auto cancel_two = StartPathBarDirectoryChange(panel, "/remote/two", nullptr);
        REQUIRE(cancel_two != nullptr);
        REQUIRE(stub.lastRequest != nullptr);
        const uint64_t second_epoch = *stub.lastRequest->LoadingResultEpoch;
        CHECK(second_epoch == stub.currentEpoch);

        cancel_one();
        CHECK(stub.currentEpoch == second_epoch);
        REQUIRE(stub.lastRequest != nullptr);
        CHECK(stub.lastRequest->RequestedDirectory == "/remote/two");

        cancel_two();
        CHECK(stub.currentEpoch != second_epoch);
        CHECK(stub.lastRequest == nullptr);

        // 3. Synchronous rejection notifies completion and returns an empty cancel closure.
        stub.rejectSync = true;
        auto cancel_bad =
            StartPathBarDirectoryChange(panel, "/remote/bad", [&](const std::expected<void, nc::Error> &result) {
                got_error = !result.has_value();
                if( !result )
                    error_code = result.error().Code();
            });
        CHECK(got_error);
        CHECK(error_code == EINVAL);
        CHECK(cancel_bad == nullptr);
    }
    DrainMainQueueForTest();
}
