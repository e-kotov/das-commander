// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "Tests.h"
#include <NimbleCommander/Preferences/SettingsSearch.h>

#include <algorithm>
#include <cmath>
#include <string>
#include <vector>

#define PREFIX "SettingsSearch "

// Plays the pane's part: switches its tab view when the segmented control is clicked, and counts
// filter notifications like the Hotkeys pane does.
@interface NCSettingsSearchTestPane : NSObject <NSTextFieldDelegate>
@property(nonatomic) NSTabView *tabView;
@property(nonatomic) int headerClicks;
@property(nonatomic) int filterChanges;
@end

@implementation NCSettingsSearchTestPane
@synthesize tabView;
@synthesize headerClicks;
@synthesize filterChanges;
- (void)onHeaderClicked:(NSSegmentedControl *)_sender
{
    ++self.headerClicks;
    [self.tabView selectTabViewItemAtIndex:_sender.selectedSegment];
}
- (void)controlTextDidChange:(NSNotification *) [[maybe_unused]] _notification
{
    ++self.filterChanges;
}
@end

@interface NCSettingsSearchTestNode : NSObject
@property(nonatomic) NSString *title;
@property(nonatomic) NSArray<NCSettingsSearchTestNode *> *children;
@end

@implementation NCSettingsSearchTestNode
@synthesize title;
@synthesize children;
@end

// An outline list like the Themes properties: groups of titled items, served by a data source.
@interface NCSettingsSearchTestOutline : NSObject <NSOutlineViewDataSource>
@property(nonatomic) NSArray<NCSettingsSearchTestNode *> *roots;
@end

@implementation NCSettingsSearchTestOutline
@synthesize roots;
- (NSInteger)outlineView:(NSOutlineView *) [[maybe_unused]] _view numberOfChildrenOfItem:(id)_item
{
    return _item ? static_cast<NCSettingsSearchTestNode *>(_item).children.count : self.roots.count;
}
- (id)outlineView:(NSOutlineView *) [[maybe_unused]] _view child:(NSInteger)_index ofItem:(id)_item
{
    return _item ? static_cast<NCSettingsSearchTestNode *>(_item).children[_index] : self.roots[_index];
}
- (BOOL)outlineView:(NSOutlineView *) [[maybe_unused]] _view isItemExpandable:(id)_item
{
    return static_cast<NCSettingsSearchTestNode *>(_item).children.count != 0;
}
@end

namespace {

NCSettingsSearchTestNode *Node(NSString *_title, NSArray<NCSettingsSearchTestNode *> *_children = @[])
{
    NCSettingsSearchTestNode *const node = [NCSettingsSearchTestNode new];
    node.title = _title;
    node.children = _children;
    return node;
}

struct TestPane {
    NCSettingsSearchTestPane *owner = [NCSettingsSearchTestPane new];
    NSView *root = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 600, 420)];
    NSMutableDictionary *model = [NSMutableDictionary dictionaryWithDictionary:@{@"value": @"Bound value text"}];
    NSTabView *parts;
    NSSegmentedControl *header;
    NSButton *tagColours;
    NSTextField *hiddenFilesLabel;
    NSPopUpButton *hiddenFilesPopup;
    NSTextField *filter;
    NSTextField *bound;
    NSTabView *details;

    TestPane()
    {
        hiddenFilesLabel = [NSTextField labelWithString:@"Show hidden files:"];
        hiddenFilesLabel.frame = NSMakeRect(20, 380, 120, 17);
        [root addSubview:hiddenFilesLabel];

        hiddenFilesPopup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(146, 375, 160, 25)];
        [hiddenFilesPopup addItemWithTitle:@"Always and everywhere"];
        hiddenFilesPopup.toolTip = @"Applies to dot files as well";
        [root addSubview:hiddenFilesPopup];

        NSButton *const smooth = [NSButton checkboxWithTitle:@"Enable smooth scrolling" target:nil action:nil];
        smooth.frame = NSMakeRect(20, 350, 220, 18);
        smooth.toolTip = @"Animate the panel when scrolling";
        [root addSubview:smooth];

        NSTextField *const editable = [NSTextField textFieldWithString:@"Editable value text"];
        editable.frame = NSMakeRect(250, 350, 150, 22);
        [root addSubview:editable];

        bound = [NSTextField labelWithString:@""];
        bound.frame = NSMakeRect(410, 350, 150, 17);
        [bound bind:NSValueBinding toObject:model withKeyPath:@"value" options:nil];
        [root addSubview:bound];

        NSButton *const hidden = [NSButton checkboxWithTitle:@"Secret option" target:nil action:nil];
        hidden.frame = NSMakeRect(20, 325, 200, 18);
        hidden.hidden = true;
        [root addSubview:hidden];

        // A tab view switched by a segmented control with the same labels, like Panels.
        parts = [[NSTabView alloc] initWithFrame:NSMakeRect(0, 100, 600, 200)];
        parts.tabViewType = NSNoTabsNoBorder;
        owner.tabView = parts;
        NSTabViewItem *const behaviour = [[NSTabViewItem alloc] initWithIdentifier:@"behaviour"];
        behaviour.label = @"Behaviour";
        behaviour.view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 600, 200)];
        NSButton *const select_dirs = [NSButton checkboxWithTitle:@"Select folders too" target:nil action:nil];
        select_dirs.frame = NSMakeRect(20, 150, 200, 18);
        [behaviour.view addSubview:select_dirs];
        NSTabViewItem *const tags = [[NSTabViewItem alloc] initWithIdentifier:@"tags"];
        tags.label = @"Tags";
        tags.view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 600, 200)];
        tagColours = [NSButton checkboxWithTitle:@"Show tag colours" target:nil action:nil];
        tagColours.frame = NSMakeRect(20, 150, 200, 18);
        [tags.view addSubview:tagColours];
        [parts addTabViewItem:behaviour];
        [parts addTabViewItem:tags];
        [parts selectTabViewItem:behaviour];
        [root addSubview:parts];

        header = [NSSegmentedControl segmentedControlWithLabels:@[@"Behaviour", @"Tags"]
                                                   trackingMode:NSSegmentSwitchTrackingSelectOne
                                                         target:owner
                                                         action:@selector(onHeaderClicked:)];
        header.frame = NSMakeRect(200, 310, 200, 24);
        header.selectedSegment = 0;
        [root addSubview:header];

        // A tab view driven by something else (like Panels → Layout's details): only the shown item.
        details = [[NSTabView alloc] initWithFrame:NSMakeRect(0, 0, 300, 90)];
        details.tabViewType = NSNoTabsNoBorder;
        for( NSString *label in @[@"Brief", @"List"] ) {
            NSTabViewItem *const item = [[NSTabViewItem alloc] initWithIdentifier:label];
            item.label = label;
            item.view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 90)];
            NSTextField *const text = [NSTextField labelWithString:[label stringByAppendingString:@" column width"]];
            text.frame = NSMakeRect(10, 50, 200, 17);
            [item.view addSubview:text];
            [details addTabViewItem:item];
        }
        [details selectTabViewItemAtIndex:1];
        [root addSubview:details];

        NSBox *const box = [[NSBox alloc] initWithFrame:NSMakeRect(310, 0, 280, 90)];
        box.title = @"Advanced";
        NSTextField *const tracking = [NSTextField labelWithString:@"Tracking mode"];
        tracking.frame = NSMakeRect(10, 30, 150, 17);
        [box.contentView addSubview:tracking];
        [root addSubview:box];

        NSScrollView *const scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 300, 100, 40)];
        NSTableView *const table = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 100, 40)];
        NSTableColumn *const column = [[NSTableColumn alloc] initWithIdentifier:@"c"];
        column.title = @"Column header text";
        [table addTableColumn:column];
        scroll.documentView = table;
        [root addSubview:scroll];

        filter = [NSTextField textFieldWithString:@""];
        filter.placeholderString = @"Filter";
        filter.delegate = owner;
        filter.frame = NSMakeRect(440, 390, 150, 22);
        [root addSubview:filter];
    }

    ~TestPane() { [bound unbind:NSValueBinding]; }

    [[nodiscard]] NSArray<NCSettingsSearchEntry *> *Entries() const
    {
        return [NCSettingsSearch entriesForPaneView:root identifier:@"PanelsPane" title:@"Panels"];
    }
};

NCSettingsSearchEntry *Find(NSArray<NCSettingsSearchEntry *> *_entries, NSString *_title)
{
    for( NCSettingsSearchEntry *entry in _entries )
        if( [entry.title isEqualToString:_title] )
            return entry;
    return nil;
}

std::vector<std::string> Titles(NSArray<NCSettingsSearchEntry *> *_entries)
{
    std::vector<std::string> titles;
    for( NCSettingsSearchEntry *entry in _entries )
        titles.emplace_back(entry.kind == NCSettingsSearchEntryKindFilter ? "<filter>" : entry.title.UTF8String);
    return titles;
}

bool Has(const std::vector<std::string> &_titles, std::string_view _title)
{
    return std::ranges::find(_titles, _title) != _titles.end();
}

} // namespace

TEST_CASE(PREFIX "indexes labels, buttons and switchable sections, and nothing else")
{
    const TestPane pane;
    NSArray<NCSettingsSearchEntry *> *const entries = pane.Entries();
    const auto titles = Titles(entries);

    CHECK(Has(titles, "Panels"));
    CHECK(Has(titles, "Show hidden files")); // without the colon
    CHECK(Has(titles, "Enable smooth scrolling"));
    CHECK(Has(titles, "Behaviour"));
    CHECK(Has(titles, "Tags"));
    CHECK(Has(titles, "Select folders too"));
    CHECK(Has(titles, "Show tag colours")); // on a tab that is not selected
    CHECK(Has(titles, "Advanced"));
    CHECK(Has(titles, "Tracking mode"));
    CHECK(Has(titles, "<filter>"));

    CHECK(!Has(titles, "Always and everywhere")); // a pop-up's current value
    CHECK(!Has(titles, "Editable value text"));
    CHECK(!Has(titles, "Bound value text"));
    CHECK(!Has(titles, "Secret option"));
    CHECK(!Has(titles, "Brief column width"));
    CHECK(Has(titles, "List column width"));
    CHECK(!Has(titles, "Brief"));
    CHECK(!Has(titles, "Column header text"));

    CHECK([Find(entries, @"Show tag colours").breadcrumb isEqualToString:@"Panels › Tags"]);
    CHECK([Find(entries, @"Tracking mode").breadcrumb isEqualToString:@"Panels › Advanced"]);
    CHECK([Find(entries, @"Show hidden files").breadcrumb isEqualToString:@"Panels"]);
    CHECK(Find(entries, @"Show tag colours").tabItems.count == 1);
    CHECK(Find(entries, @"List column width").tabItems.count == 0); // revealing never switches it
}

TEST_CASE(PREFIX "ranks matches and needs a word from the item itself")
{
    const TestPane pane;
    NSArray<NCSettingsSearchEntry *> *const entries = pane.Entries();
    const auto search = [&](NSString *_query) {
        return Titles([NCSettingsSearch resultsForQuery:_query inEntries:entries]);
    };

    CHECK(search(@"").empty());
    CHECK(search(@"  ").empty());

    // A section named like the query beats an item that merely contains the word.
    const auto tag = search(@"tag");
    REQUIRE(tag.size() == 3);
    CHECK(tag[0] == "Tags");
    CHECK(tag[1] == "Show tag colours");
    CHECK(tag[2] == "<filter>");

    // Inside words once three letters are typed, through the tooltip, accents and case ignored.
    CHECK(search(@"scroll").front() == "Enable smooth scrolling");
    CHECK(search(@"ANIMATE").front() == "Enable smooth scrolling");
    CHECK(search(@"colóurs").front() == "Show tag colours");
    CHECK(search(@"ol").front() == "<filter>"); // two letters must start a word

    // The pane or section name narrows a query but does not list everything inside it.
    CHECK(search(@"panels") == std::vector<std::string>{"Panels", "<filter>"});
    CHECK(search(@"tags show").front() == "Show tag colours");
    CHECK(search(@"advanced mode").front() == "Tracking mode");
    CHECK(search(@"behaviour colours") == std::vector<std::string>{"<filter>"});

    // Through the pop-up beside a label: its choices and its tooltip.
    CHECK(search(@"everywhere").front() == "Show hidden files");
    CHECK(search(@"dot files").front() == "Show hidden files");

    CHECK(search(@"zzzz") == std::vector<std::string>{"<filter>"});
    CHECK(search(@"⌘[") == std::vector<std::string>{"<filter>"});
}

TEST_CASE(PREFIX "finds a pane by its sidebar group, and the group narrows a query for its items")
{
    NSView *const root = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 400, 200)];
    NSButton *const check = [NSButton checkboxWithTitle:@"Show column headers" target:nil action:nil];
    [root addSubview:check];
    NSArray<NCSettingsSearchEntry *> *const entries = [NCSettingsSearch entriesForPaneView:root
                                                                                identifier:@"PanelsLayouts"
                                                                                     title:@"Layouts"
                                                                                     group:@"File Panels"];
    const auto search = [&](NSString *_query) {
        return Titles([NCSettingsSearch resultsForQuery:_query inEntries:entries]);
    };
    CHECK(search(@"panels") == std::vector<std::string>{"Layouts"});
    CHECK(search(@"file panels") == std::vector<std::string>{"Layouts"});
    CHECK(search(@"layouts") == std::vector<std::string>{"Layouts"});
    CHECK(search(@"headers").front() == "Show column headers");
    CHECK([Find(entries, @"Show column headers").breadcrumb isEqualToString:@"Layouts"]);
    // The group alone does not match the items in it, but narrows a query for them like a pane title.
    CHECK(search(@"panels headers") == std::vector<std::string>{"Show column headers"});
    CHECK(search(@"file panels column headers") == std::vector<std::string>{"Show column headers"});
    CHECK(search(@"viewer headers").empty());
}

TEST_CASE(PREFIX "a query with the group and pane names finds a button on a page of the group")
{
    // "panels choose operations" found the button when Behaviour was a tab of the Panels pane.
    NSView *const root = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 400, 200)];
    NSButton *const button = [NSButton buttonWithTitle:@"Choose operations…" target:nil action:nil];
    [root addSubview:button];
    NSButton *const hidden = [NSButton checkboxWithTitle:@"Show hidden files" target:nil action:nil];
    hidden.frame = NSMakeRect(0, 40, 200, 18);
    [root addSubview:hidden];
    NSArray<NCSettingsSearchEntry *> *const entries = [NCSettingsSearch entriesForPaneView:root
                                                                                identifier:@"PanelsBehaviour"
                                                                                     title:@"Behaviour"
                                                                                     group:@"File Panels"];
    const auto search = [&](NSString *_query) {
        return Titles([NCSettingsSearch resultsForQuery:_query inEntries:entries]);
    };
    CHECK(search(@"panels choose operations") == std::vector<std::string>{"Choose operations…"});
    CHECK(search(@"file panels behaviour operations") == std::vector<std::string>{"Choose operations…"});
    CHECK(search(@"behaviour operations") == std::vector<std::string>{"Choose operations…"});
    CHECK(search(@"panels") == std::vector<std::string>{"Behaviour"});
    // Like a word of a pane title, a word of the group's name that is also in an item's title finds
    // the item, after the page: "file panels" finds "Show hidden files" as "panels files" did
    // when the Panels pane held it.
    CHECK(search(@"file panels") == std::vector<std::string>{"Behaviour", "Show hidden files"});
    CHECK([Find(entries, @"Choose operations…").breadcrumb isEqualToString:@"Behaviour"]);
}

TEST_CASE(PREFIX "reveals an item on another tab through the pane's segmented control")
{
    const TestPane pane;
    NCSettingsSearchEntry *const entry = Find(pane.Entries(), @"Show tag colours");
    REQUIRE(entry != nil);
    REQUIRE(![pane.tagColours isDescendantOf:pane.root]);
    CHECK(NSIsEmptyRect([NCSettingsSearch highlightRectForEntry:entry inPaneView:pane.root]));

    CHECK([NCSettingsSearch revealEntry:entry inPaneView:pane.root]);
    CHECK(pane.header.selectedSegment == 1);
    CHECK(pane.owner.headerClicks == 1);
    CHECK([pane.parts.selectedTabViewItem.label isEqualToString:@"Tags"]);
    CHECK([pane.tagColours isDescendantOf:pane.root]);

    const NSRect rect = [NCSettingsSearch highlightRectForEntry:entry inPaneView:pane.root];
    CHECK(!NSIsEmptyRect(rect));
    CHECK(NSContainsRect(rect, [pane.root convertRect:pane.tagColours.bounds fromView:pane.tagColours]));

    // Revealing again leaves the pane alone.
    CHECK([NCSettingsSearch revealEntry:entry inPaneView:pane.root]);
    CHECK(pane.owner.headerClicks == 1);

    // And back to the first tab.
    CHECK([NCSettingsSearch revealEntry:Find(pane.Entries(), @"Select folders too") inPaneView:pane.root]);
    CHECK(pane.header.selectedSegment == 0);
    CHECK([pane.parts.selectedTabViewItem.label isEqualToString:@"Behaviour"]);
}

TEST_CASE(PREFIX "scrolls a pane larger than its window to the item and the control beside it")
{
    const TestPane pane;
    NSScrollView *const scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 400, 150)];
    scroll.documentView = pane.root;
    [scroll.contentView scrollToPoint:NSZeroPoint];
    REQUIRE(!NSContainsRect(scroll.documentVisibleRect, pane.hiddenFilesPopup.frame));

    REQUIRE([NCSettingsSearch revealEntry:Find(pane.Entries(), @"Show hidden files") inPaneView:pane.root]);
    CHECK(NSContainsRect(scroll.documentVisibleRect, pane.hiddenFilesLabel.frame));
    CHECK(NSContainsRect(scroll.documentVisibleRect, pane.hiddenFilesPopup.frame));
}

TEST_CASE(PREFIX "outlines a label together with the control beside it")
{
    const TestPane pane;
    NCSettingsSearchEntry *const entry = Find(pane.Entries(), @"Show hidden files");
    REQUIRE([NCSettingsSearch revealEntry:entry inPaneView:pane.root]);
    const NSRect rect = [NCSettingsSearch highlightRectForEntry:entry inPaneView:pane.root];
    CHECK(NSContainsRect(rect, pane.hiddenFilesLabel.frame));
    CHECK(NSContainsRect(rect, pane.hiddenFilesPopup.frame));

    // A tab section only switches; there is nothing to outline.
    NCSettingsSearchEntry *const section = Find(pane.Entries(), @"Tags");
    REQUIRE([NCSettingsSearch revealEntry:section inPaneView:pane.root]);
    CHECK(NSIsEmptyRect([NCSettingsSearch highlightRectForEntry:section inPaneView:pane.root]));
}

TEST_CASE(PREFIX "forwards a query to the pane's filter field as if typed")
{
    const TestPane pane;
    NSArray<NCSettingsSearchEntry *> *const results = [NCSettingsSearch resultsForQuery:@"copy"
                                                                              inEntries:pane.Entries()];
    REQUIRE(results.count == 1);
    REQUIRE(results.firstObject.kind == NCSettingsSearchEntryKindFilter);
    [NCSettingsSearch applyQuery:@"copy" toFilterEntry:results.firstObject];
    CHECK([pane.filter.stringValue isEqualToString:@"copy"]);
    CHECK(pane.owner.filterChanges == 1);
}

TEST_CASE(PREFIX "indexes and reveals the rows of a titled outline list")
{
    NSView *const root = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 400, 300)];
    NSScrollView *const scroll = [[NSScrollView alloc] initWithFrame:root.bounds];
    NSOutlineView *const outline = [[NSOutlineView alloc] initWithFrame:root.bounds];
    NSTableColumn *const column = [[NSTableColumn alloc] initWithIdentifier:@"title"];
    [outline addTableColumn:column];
    outline.outlineTableColumn = column;
    NCSettingsSearchTestOutline *const source = [NCSettingsSearchTestOutline new];
    NCSettingsSearchTestNode *const font = Node(@"Regular font");
    source.roots = @[Node(@"Panels", @[Node(@"Text color"), font]), Node(@"Terminal", @[Node(@"Cursor color")])];
    outline.dataSource = source;
    scroll.documentView = outline;
    [root addSubview:scroll];
    [outline reloadData];

    NSArray<NCSettingsSearchEntry *> *const entries = [NCSettingsSearch entriesForPaneView:root
                                                                                identifier:@"ThemesPane"
                                                                                     title:@"Themes"];
    NCSettingsSearchEntry *const entry = Find(entries, @"Regular font");
    REQUIRE(entry != nil);
    CHECK(entry.kind == NCSettingsSearchEntryKindSetting);
    CHECK([entry.breadcrumb isEqualToString:@"Themes › Panels"]);
    CHECK(Find(entries, @"Panels").kind == NCSettingsSearchEntryKindSection);
    CHECK(Find(entries, @"Cursor color") != nil);
    CHECK(Titles([NCSettingsSearch resultsForQuery:@"font"
                                         inEntries:entries]) == std::vector<std::string>{"Regular font"});

    // Collapsed at first: revealing expands the group and selects the row.
    REQUIRE([outline rowForItem:font] < 0);
    CHECK([NCSettingsSearch revealEntry:entry inPaneView:root]);
    CHECK([outline rowForItem:font] >= 0);
    CHECK(outline.selectedRow == [outline rowForItem:font]);
}

TEST_CASE(PREFIX "scrolls the pane to an outline row hidden by the pane's own scroll view")
{
    // A tall pane in a short window, with an outline list near its bottom, like Themes.
    NSView *const root = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 400, 600)];
    NSScrollView *const inner = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 400, 100)];
    NSOutlineView *const outline = [[NSOutlineView alloc] initWithFrame:NSMakeRect(0, 0, 400, 100)];
    NSTableColumn *const column = [[NSTableColumn alloc] initWithIdentifier:@"title"];
    [outline addTableColumn:column];
    outline.outlineTableColumn = column;
    NCSettingsSearchTestOutline *const source = [NCSettingsSearchTestOutline new];
    NSMutableArray<NCSettingsSearchTestNode *> *const colors = [NSMutableArray array];
    for( int i = 0; i < 20; ++i )
        [colors addObject:Node([NSString stringWithFormat:@"ANSI color %d", i])];
    source.roots = @[Node(@"Terminal", colors)];
    outline.dataSource = source;
    inner.documentView = outline;
    [root addSubview:inner];
    [outline reloadData];
    [outline expandItem:source.roots.firstObject];

    NSScrollView *const outer = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 400, 200)];
    outer.documentView = root;
    [outer.contentView scrollToPoint:NSMakePoint(0, 400)]; // the top of the pane, away from the list
    REQUIRE(!NSIntersectsRect(outer.documentVisibleRect, inner.frame));

    NSArray<NCSettingsSearchEntry *> *const entries = [NCSettingsSearch entriesForPaneView:root
                                                                                identifier:@"ThemesPane"
                                                                                     title:@"Themes"];
    NCSettingsSearchEntry *const entry = Find(entries, @"ANSI color 19");
    REQUIRE(entry != nil);
    REQUIRE([NCSettingsSearch revealEntry:entry inPaneView:root]);
    const NSInteger row = [outline rowForItem:colors.lastObject];
    const NSRect row_in_pane = [root convertRect:[outline rectOfRow:row] fromView:outline];
    CHECK(NSContainsRect(outer.documentVisibleRect, row_in_pane));
    CHECK(!NSIsEmptyRect([NCSettingsSearch highlightRectForEntry:entry inPaneView:root]));
}

TEST_CASE(PREFIX "knows when a result's control has gone")
{
    const TestPane pane;
    NSArray<NCSettingsSearchEntry *> *const entries = pane.Entries();
    CHECK([NCSettingsSearch canRevealEntry:Find(entries, @"Panels") inPaneView:pane.root]);
    CHECK([NCSettingsSearch canRevealEntry:Find(entries, @"Show tag colours") inPaneView:pane.root]); // other tab

    // The shown layout detail goes away when the details switch, as when another layout is chosen.
    NCSettingsSearchEntry *const detail = Find(entries, @"List column width");
    REQUIRE([NCSettingsSearch canRevealEntry:detail inPaneView:pane.root]);
    [pane.details selectTabViewItemAtIndex:0];
    CHECK(![NCSettingsSearch canRevealEntry:detail inPaneView:pane.root]);
    CHECK(![NCSettingsSearch revealEntry:detail inPaneView:pane.root]);
}

TEST_CASE(PREFIX "normalizes text into plain words")
{
    CHECK([[NCSettingsSearch normalizedString:@"  Ärger…  (É) "] isEqualToString:@"arger e"]);
    CHECK([[NCSettingsSearch normalizedString:@"Show hidden files:"] isEqualToString:@"show hidden files"]);
}

TEST_CASE(PREFIX "shortens a breadcrumb by whole sections, keeping the innermost one")
{
    NSView *const root = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 400, 300)];
    NSScrollView *const scroll = [[NSScrollView alloc] initWithFrame:root.bounds];
    NSOutlineView *const outline = [[NSOutlineView alloc] initWithFrame:root.bounds];
    NSTableColumn *const column = [[NSTableColumn alloc] initWithIdentifier:@"title"];
    [outline addTableColumn:column];
    outline.outlineTableColumn = column;
    NCSettingsSearchTestOutline *const source = [NCSettingsSearchTestOutline new];
    source.roots = @[Node(@"File Panels", @[Node(@"List mode", @[Node(@"Secondary text opacity")])])];
    outline.dataSource = source;
    scroll.documentView = outline;
    [root addSubview:scroll];
    [outline reloadData];
    NSArray<NCSettingsSearchEntry *> *const entries = [NCSettingsSearch entriesForPaneView:root
                                                                                identifier:@"ThemesPane"
                                                                                     title:@"Themes"];
    NCSettingsSearchEntry *const entry = Find(entries, @"Secondary text opacity");
    REQUIRE(entry != nil);
    REQUIRE([entry.breadcrumb isEqualToString:@"Themes › File Panels › List mode"]);

    NSFont *const font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
    const auto width = [&](NSString *_text) {
        return std::ceil([_text sizeWithAttributes:@{NSFontAttributeName: font}].width);
    };
    const auto fitted = [&](CGFloat _width) {
        return std::string([NCSettingsSearch breadcrumbForEntry:entry fittingWidth:_width font:font].UTF8String);
    };
    CHECK(fitted(width(entry.breadcrumb)) == "Themes › File Panels › List mode");
    CHECK(fitted(width(entry.breadcrumb) - 1) == "Themes › … › List mode");
    CHECK(fitted(width(@"Themes › … › List mode") - 1) == "… › List mode");
    CHECK(fitted(10) == "… › List mode"); // the label truncates the rest
    CHECK(fitted(1000) == "Themes › File Panels › List mode");

    // A section of the pane itself, with no inner sections to drop.
    NCSettingsSearchEntry *const section = Find(entries, @"File Panels");
    REQUIRE([section.breadcrumb isEqualToString:@"Themes"]);
    CHECK(std::string([NCSettingsSearch breadcrumbForEntry:section fittingWidth:10 font:font].UTF8String) == "Themes");
}
