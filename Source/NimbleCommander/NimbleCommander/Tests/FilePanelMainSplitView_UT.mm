// Copyright (C) 2026 Nimble Commander-Fork contributors. Subject to GNU General Public License version 3.
#include "Tests.h"
#include <Config/ConfigImpl.h>
#include <Config/NonPersistentOverwritesStorage.h>
#include <NimbleCommander/Core/ActionsShortcutsManager.h>
#include <NimbleCommander/Core/Theming/ThemesManager.h>
#include <NimbleCommander/States/FilePanels/List/PanelListView.h>
#include <NimbleCommander/States/FilePanels/Views/FilePanelMainSplitView.h>
#include <cmath>
#include <utility>
#include <vector>

#define PREFIX "FilePanelMainSplitView "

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
    std::vector<__weak FilePanelMainSplitView *> created;

    ~SplitViewFixture()
    {
        @autoreleasepool {
            // AppKit's NSSplitView schedules internal delayed performs on the main RunLoop that retain the split
            // view past the test's autorelease pool. Cancel them and drain the RunLoop so every view unsubscribes
            // from `themes` before `themes` is destroyed.
            for( const auto &weak_split : created ) {
                if( FilePanelMainSplitView *const split = weak_split ) {
                    [NSObject cancelPreviousPerformRequestsWithTarget:split];
                    for( NSView *const sub in split.subviews )
                        [NSObject cancelPreviousPerformRequestsWithTarget:sub];
                }
            }
            CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0, false);
        }
        for( const auto &weak_split : created )
            CHECK(weak_split == nil);
    }

    FilePanelMainSplitView *Make(NSRect _frame)
    {
        FilePanelMainSplitView *const split = [[FilePanelMainSplitView alloc] initWithFrame:_frame
                                                                    actionsShortcutsManager:shortcuts
                                                                              themesManager:themes];
        created.emplace_back(split);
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

} // namespace

TEST_CASE(PREFIX "Maintains exact 50/50 split without drift across repeated odd/even resizes")
{
    SplitViewFixture f;
    @autoreleasepool {
        FilePanelMainSplitView *const split = f.Make(NSMakeRect(0, 0, 1001, 600));
        REQUIRE(LeftWidth(split) == 500.);
        REQUIRE(RightWidth(split) == 500.);
        REQUIRE(split.splitRatio == Catch::Approx(0.5));

        // Simulate dragging the window back and forth across odd and even widths for 200+ frames.
        for( int w = 1001; w <= 1120; ++w ) {
            [split setFrameSize:NSMakeSize(w, 600)];
            CHECK(std::abs(LeftWidth(split) - RightWidth(split)) <= 1.);
            CHECK(LeftWidth(split) + split.dividerThickness + RightWidth(split) == static_cast<double>(w));
            CHECK(split.subviews[1].frame.origin.x == LeftWidth(split) + split.dividerThickness);
            CHECK(std::floor(LeftWidth(split)) == LeftWidth(split));
        }
        for( int w = 1120; w >= 720; w -= 3 ) {
            [split setFrameSize:NSMakeSize(w, 600)];
            CHECK(std::abs(LeftWidth(split) - RightWidth(split)) <= 1.);
            CHECK(LeftWidth(split) + split.dividerThickness + RightWidth(split) == static_cast<double>(w));
        }

        [split setFrameSize:NSMakeSize(1001, 600)];
        CHECK(LeftWidth(split) == 500.);
        CHECK(RightWidth(split) == 500.);
        CHECK(split.splitRatio == Catch::Approx(0.5));
    }
}

TEST_CASE(PREFIX "Preserves custom split ratio inside an Auto Layout window and recovers after min-width clamping")
{
    SplitViewFixture f;
    @autoreleasepool {
        NSWindow *const window =
            [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 1001, 600)
                                        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable
                                          backing:NSBackingStoreBuffered
                                            defer:NO];
        window.releasedWhenClosed = NO;
        FilePanelMainSplitView *const split = f.Make(NSZeroRect);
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

        // User moves divider to 30% (300 of 1000 available points).
        [split setPosition:300. ofDividerAtIndex:0];
        [window layoutIfNeeded];
        REQUIRE(LeftWidth(split) == 300.);
        REQUIRE(RightWidth(split) == 700.);
        REQUIRE(split.splitRatio == Catch::Approx(0.3));

        // Resizing the real NSWindow must preserve the 30/70 ratio and never snap back to 50/50.
        for( const double w : {1201., 1202., 851., 1401., 900., 1001.} ) {
            [window setContentSize:NSMakeSize(w, 600)];
            [window layoutIfNeeded];
            const double available = w - split.dividerThickness;
            CHECK(LeftWidth(split) == std::round(available * 0.3));
            CHECK(RightWidth(split) == available - LeftWidth(split));
            CHECK(split.splitRatio == Catch::Approx(0.3));
        }

        // Shrink narrow enough to hit g_MinPanelWidth (120 pt) on the left panel.
        [window setContentSize:NSMakeSize(261., 600)];
        [window layoutIfNeeded];
        CHECK(LeftWidth(split) == 120.);
        CHECK(RightWidth(split) == 140.);
        CHECK(split.splitRatio == Catch::Approx(0.3));

        // Widening back must restore the exact 30/70 split.
        [window setContentSize:NSMakeSize(1001., 600)];
        [window layoutIfNeeded];
        CHECK(LeftWidth(split) == 300.);
        CHECK(RightWidth(split) == 700.);
        [split removeFromSuperview];
        [window close];
    }
}

TEST_CASE(PREFIX "Snapping divider to center restores exact 0.5 ratio even on odd widths")
{
    SplitViewFixture f;
    @autoreleasepool {
        FilePanelMainSplitView *const split = f.Make(NSMakeRect(0, 0, 1002, 600));
        [split setPosition:300. ofDividerAtIndex:0];
        REQUIRE(split.splitRatio == Catch::Approx(300. / 1001.));

        // Propose near center (within mid guide gap): should snap to exact 50/50 ratio.
        [split setPosition:505. ofDividerAtIndex:0];
        CHECK(split.splitRatio == Catch::Approx(0.5));

        [split setFrameSize:NSMakeSize(1001., 600)];
        CHECK(LeftWidth(split) == 500.);
        CHECK(RightWidth(split) == 500.);
    }
}

TEST_CASE(PREFIX "Collapse and expand preserve split ratio across resizes")
{
    SplitViewFixture f;
    @autoreleasepool {
        FilePanelMainSplitView *const split = f.Make(NSMakeRect(0, 0, 1001, 600));

        // Immediate collapse/expand without any prior resize should restore exact 50/50.
        [split collapseLeftView];
        CHECK(split.isLeftCollapsed);
        CHECK(RightWidth(split) == 1001.);

        [split setFrameSize:NSMakeSize(801., 600)];
        CHECK(RightWidth(split) == 801.);
        CHECK(split.splitRatio == Catch::Approx(0.5));

        [split expandLeftView];
        CHECK(!split.isLeftCollapsed);
        CHECK(LeftWidth(split) == 400.);
        CHECK(RightWidth(split) == 400.);

        // Same for custom ratio and right-side collapse.
        [split setPosition:240. ofDividerAtIndex:0];
        REQUIRE(split.splitRatio == Catch::Approx(0.3));
        [split collapseRightView];
        CHECK(split.isRightCollapsed);
        [split setFrameSize:NSMakeSize(1001., 600)];
        CHECK(LeftWidth(split) == 1001.);
        [split expandRightView];
        CHECK(LeftWidth(split) == 300.);
        CHECK(RightWidth(split) == 700.);
    }
}

#undef PREFIX

@interface NCScrollAnchorTestDataSource : NSObject <NSTableViewDataSource, NSTableViewDelegate>
@property(nonatomic) NSInteger rowCount;
@end

@implementation NCScrollAnchorTestDataSource
@synthesize rowCount;
- (NSInteger)numberOfRowsInTableView:(NSTableView *) [[maybe_unused]] _table_view
{
    return self.rowCount;
}

- (NSView *)tableView:(NSTableView *) [[maybe_unused]] _table_view
    viewForTableColumn:(NSTableColumn *) [[maybe_unused]] _table_column
                   row:(NSInteger) [[maybe_unused]] _row
{
    return [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 100, 20)];
}
@end

TEST_CASE("PanelListView scroll anchor accounts for floating table header")
{
    @autoreleasepool {
        [NSApplication sharedApplication];

        const NSRect frame = NSMakeRect(0, 0, 400, 240);
        NSScrollView *const scroll_view = [[NSScrollView alloc] initWithFrame:frame];
        scroll_view.hasVerticalScroller = true;
        scroll_view.hasHorizontalScroller = true;

        NSTableView *const table_view = [[NSTableView alloc] initWithFrame:frame];
        table_view.rowHeight = 20.0;
        table_view.intercellSpacing = NSMakeSize(0, 0);
        table_view.style = NSTableViewStylePlain;
        NSTableColumn *const col = [[NSTableColumn alloc] initWithIdentifier:@"A"];
        col.width = 600.0; // wider than viewport so horizontal scroll is testable
        [table_view addTableColumn:col];
        NSTableHeaderView *const header_view = [[NSTableHeaderView alloc] initWithFrame:NSMakeRect(0, 0, 400, 24)];
        table_view.headerView = header_view;

        NCScrollAnchorTestDataSource *const ds = [[NCScrollAnchorTestDataSource alloc] init];
        ds.rowCount = 200;
        table_view.dataSource = ds;
        table_view.delegate = ds;
        scroll_view.documentView = table_view;

        NSWindow *const window = [[NSWindow alloc] initWithContentRect:frame
                                                             styleMask:NSWindowStyleMaskTitled
                                                               backing:NSBackingStoreBuffered
                                                                 defer:false];
        window.releasedWhenClosed = false;
        window.contentView = scroll_view;
        [scroll_view layoutSubtreeIfNeeded];
        [table_view reloadData];
        [scroll_view layoutSubtreeIfNeeded];

        const CGFloat header_height = table_view.headerView.bounds.size.height;
        REQUIRE(header_height > 0.0);

        // 1. Anchoring on row 0 ("..") must place it directly below the header (origin.y == -header_height),
        //    NOT at origin.y == 0 where it gets occluded underneath the column header bar.
        nc::panel::ScrollTableRowToTop(scroll_view, table_view, 0);
        CHECK(scroll_view.documentVisibleRect.origin.y == Catch::Approx(-header_height));
        CHECK(nc::panel::TopVisibleTableRow(scroll_view, table_view) == 0);

        // 2. Simulating repeated incremental removals while anchored on row 0 ("..") must keep row 0
        //    visible below the header on every pass without drifting underneath the header.
        for( NSInteger remaining : {180, 120, 40, 5, 1} ) {
            const NSInteger top_before = nc::panel::TopVisibleTableRow(scroll_view, table_view);
            REQUIRE(top_before == 0);
            const NSInteger old_count = ds.rowCount;
            ds.rowCount = remaining;
            [table_view removeRowsAtIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(remaining,
                                                                                               old_count - remaining)]
                              withAnimation:NSTableViewAnimationEffectNone];
            [scroll_view layoutSubtreeIfNeeded];
            nc::panel::ScrollTableRowToTop(scroll_view, table_view, top_before);
            CHECK(scroll_view.documentVisibleRect.origin.y == Catch::Approx(-header_height));
            CHECK(nc::panel::TopVisibleTableRow(scroll_view, table_view) == 0);
        }

        // 3. Restore a long list, scroll down to row 30 (with horizontal offset), and verify that
        //    TopVisibleTableRow + ScrollTableRowToTop round-trip with zero upward drift and preserve x.
        ds.rowCount = 200;
        [table_view reloadData];
        [scroll_view layoutSubtreeIfNeeded];

        [scroll_view.contentView scrollPoint:NSMakePoint(75.0, -header_height)];
        nc::panel::ScrollTableRowToTop(scroll_view, table_view, 30);
        const CGFloat row30_y = [table_view rectOfRow:30].origin.y;
        CHECK(scroll_view.documentVisibleRect.origin.y == Catch::Approx(row30_y - header_height));
        CHECK(scroll_view.documentVisibleRect.origin.x == Catch::Approx(75.0));
        CHECK(nc::panel::TopVisibleTableRow(scroll_view, table_view) == 30);

        // Repeating the anchor cycle must stay pinned at row 30 (no 1-row-per-reload upward creep).
        for( int i = 0; i < 5; ++i ) {
            const NSInteger top = nc::panel::TopVisibleTableRow(scroll_view, table_view);
            REQUIRE(top == 30);
            nc::panel::ScrollTableRowToTop(scroll_view, table_view, top);
            CHECK(scroll_view.documentVisibleRect.origin.y == Catch::Approx(row30_y - header_height));
            CHECK(scroll_view.documentVisibleRect.origin.x == Catch::Approx(75.0));
        }

        // 4. Headerless table (headerView == nil) still anchors cleanly at origin.y == 0.
        table_view.headerView = nil;
        [scroll_view layoutSubtreeIfNeeded];
        nc::panel::ScrollTableRowToTop(scroll_view, table_view, 0);
        CHECK(scroll_view.documentVisibleRect.origin.y == Catch::Approx(0.0));
        CHECK(nc::panel::TopVisibleTableRow(scroll_view, table_view) == 0);

        table_view.dataSource = nil;
        table_view.delegate = nil;
        [window close];
    }
}
