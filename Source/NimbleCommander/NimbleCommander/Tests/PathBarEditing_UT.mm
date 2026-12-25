// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "Tests.h"

#include <NimbleCommander/States/FilePanels/Helpers/PathBarEditing.h>
#include <NimbleCommander/States/FilePanels/NCPanelPathBarController.h>
#include <NimbleCommander/States/FilePanels/NCPanelPathBarView.h>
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
    CHECK(relative.resolved_path == "/tmp/other");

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
