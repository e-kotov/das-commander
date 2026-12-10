// Copyright (C) 2026 Nimble Commander-Fork contributors. Subject to GNU General Public License version 3.
#include "Tests.h"
#include <Config/ConfigImpl.h>
#include <Config/NonPersistentOverwritesStorage.h>
#include <NimbleCommander/Core/ActionsShortcutsManager.h>
#include <NimbleCommander/Core/Theming/ThemesManager.h>
#include <NimbleCommander/States/FilePanels/Views/FilePanelMainSplitView.h>
#include <cmath>
#include <utility>
#include <vector>

#define PREFIX "FilePanelMainSplitView "

@interface FilePanelMainSplitView (UnitTestActions)
- (IBAction)OnViewPanelsPositionMoveLeft:(id)sender;
@end

namespace {

constexpr auto g_ConfigJSON = R"({
    "hotkeyOverrides_v1": {},
    "current": "test",
    "themes": {
        "themes_v1": [
            {"themeName": "test"}
        ]
    }
})";

constexpr std::pair<const char *, int> g_Actions[] = {
    {"menu.view.panels_position.move_left", 13'180},
    {"menu.view.panels_position.move_right", 13'190},
};

constexpr std::pair<const char *, const char *> g_Shortcuts[] = {
    {"menu.view.panels_position.move_left", ""},
    {"menu.view.panels_position.move_right", ""},
};

struct SplitViewFixture {
    nc::config::ConfigImpl config{g_ConfigJSON, std::make_shared<nc::config::NonPersistentOverwritesStorage>("")};
    nc::core::ActionsShortcutsManager shortcuts{g_Actions, g_Shortcuts, config};
    nc::ThemesManager themes{config, "current", "themes"};
    std::vector<__weak NSView *> created;

    ~SplitViewFixture()
    {
        @autoreleasepool {
            // Cancel AppKit's delayed performs while the theme subscribers still have a live ThemesManager.
            for( const auto &weak_view : created ) {
                if( NSView *const view = weak_view )
                    [NSObject cancelPreviousPerformRequestsWithTarget:view];
            }
            CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0, false);
        }
        for( const auto &weak_view : created )
            CHECK(weak_view == nil);
    }

    FilePanelMainSplitView *Make(NSRect _frame)
    {
        FilePanelMainSplitView *const split = [[FilePanelMainSplitView alloc] initWithFrame:_frame
                                                                    actionsShortcutsManager:shortcuts
                                                                              themesManager:themes];
        created.emplace_back(split);
        for( NSView *const subview in split.subviews )
            created.emplace_back(subview);
        return split;
    }
};

double LeftWidth(FilePanelMainSplitView *_split)
{
    return _split.subviews[0].frame.size.width;
}

double RightWidth(FilePanelMainSplitView *_split)
{
    return _split.subviews[1].frame.size.width;
}

void ResizeWindow(NSWindow *_window, double _width)
{
    [_window setContentSize:NSMakeSize(_width, 600.)];
    [_window layoutIfNeeded];
}

} // namespace

TEST_CASE(PREFIX "Keeps a custom divider position across Auto Layout window resizes and overlay replacement")
{
    SplitViewFixture fixture;
    @autoreleasepool {
        [NSApplication sharedApplication];
        NSWindow *const window =
            [[NSWindow alloc] initWithContentRect:NSMakeRect(0., 0., 1001., 600.)
                                        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable
                                          backing:NSBackingStoreBuffered
                                            defer:NO];
        window.releasedWhenClosed = NO;
        FilePanelMainSplitView *const split = fixture.Make(NSZeroRect);
        split.translatesAutoresizingMaskIntoConstraints = NO;
        [window.contentView addSubview:split];
        [NSLayoutConstraint activateConstraints:@[
            [split.leadingAnchor constraintEqualToAnchor:window.contentView.leadingAnchor],
            [split.trailingAnchor constraintEqualToAnchor:window.contentView.trailingAnchor],
            [split.topAnchor constraintEqualToAnchor:window.contentView.topAnchor],
            [split.bottomAnchor constraintEqualToAnchor:window.contentView.bottomAnchor],
        ]];
        [window layoutIfNeeded];
        REQUIRE(LeftWidth(split) == 500.);
        REQUIRE(RightWidth(split) == 500.);

        [split setPosition:300. ofDividerAtIndex:0];
        [window layoutIfNeeded];
        REQUIRE(LeftWidth(split) == 300.);
        REQUIRE(RightWidth(split) == 700.);

        for( const double width : {1201., 1202., 851., 1401., 900., 1001.} ) {
            ResizeWindow(window, width);
            CAPTURE(width);
            const double available = width - split.dividerThickness;
            CHECK(LeftWidth(split) == std::round(available * 0.3));
            CHECK(RightWidth(split) == available - LeftWidth(split));
            CHECK(split.subviews[1].frame.origin.x == LeftWidth(split) + split.dividerThickness);
        }

        ResizeWindow(window, 261.);
        CHECK(LeftWidth(split) == 120.);
        CHECK(RightWidth(split) == 140.);
        REQUIRE_FALSE(split.anyCollapsed);

        ResizeWindow(window, 1001.);
        CHECK(LeftWidth(split) == 300.);
        CHECK(RightWidth(split) == 700.);

        FilePanelsTabbedHolder *const right_holder = split.rightTabbedHolder;
        NSView *const overlay = [[NSView alloc] initWithFrame:NSZeroRect];
        split.rightOverlay = overlay;
        ResizeWindow(window, 1201.);
        CHECK(split.rightOverlay == overlay);
        CHECK(LeftWidth(split) == 360.);
        CHECK(RightWidth(split) == 840.);
        split.rightOverlay = nil;
        [window layoutIfNeeded];
        CHECK(split.subviews[1] == right_holder);
        CHECK(LeftWidth(split) == 360.);
        CHECK(RightWidth(split) == 840.);

        [split removeFromSuperview];
        [window close];
    }
}

TEST_CASE(PREFIX "Restores the default and custom ratios after either pane collapses")
{
    SplitViewFixture fixture;
    @autoreleasepool {
        FilePanelMainSplitView *const split = fixture.Make(NSMakeRect(0., 0., 1001., 600.));
        [split collapseLeftView];
        CHECK(split.isLeftCollapsed);
        CHECK(RightWidth(split) == 1001.);
        [split expandLeftView];
        CHECK_FALSE(split.anyCollapsed);
        CHECK(LeftWidth(split) == 500.);
        CHECK(RightWidth(split) == 500.);

        [split setPosition:300. ofDividerAtIndex:0];
        [split OnViewPanelsPositionMoveLeft:nil];
        REQUIRE(LeftWidth(split) == 286.);
        CHECK(RightWidth(split) == 714.);

        [split collapseRightView];
        CHECK(split.isRightCollapsed);
        [split setFrameSize:NSMakeSize(801., 600.)];
        CHECK(LeftWidth(split) == 801.);
        [split expandRightView];
        CHECK_FALSE(split.anyCollapsed);
        CHECK(LeftWidth(split) == 229.);
        CHECK(RightWidth(split) == 571.);

        [split collapseLeftView];
        CHECK(split.isLeftCollapsed);
        [split setFrameSize:NSMakeSize(1001., 600.)];
        CHECK(RightWidth(split) == 1001.);
        CHECK(split.subviews[1].frame.origin.x == 0.);
        [split expandLeftView];
        CHECK_FALSE(split.anyCollapsed);
        CHECK(LeftWidth(split) == 286.);
        CHECK(RightWidth(split) == 714.);
    }
}

#undef PREFIX
