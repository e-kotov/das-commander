// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "Tests.h"
#include <NimbleCommander/Preferences/SettingsModernPanes.h>
#include <NimbleCommander/Preferences/SettingsModernUI.h>
#include <NimbleCommander/Preferences/SettingsSearch.h>

#include <string>
#include <vector>

#define PREFIX "ModernSettings "

@interface NCModernSettingsUTTarget : NSObject
@property(nonatomic) BOOL flag;
@property(nonatomic) int actionCount;
@property(nonatomic) NSControlStateValue lastState;
- (void)onToggle:(NSSwitch *)_sender;
@end

@implementation NCModernSettingsUTTarget
@synthesize flag;
@synthesize actionCount;
@synthesize lastState;
- (void)onToggle:(NSSwitch *)_sender
{
    ++self.actionCount;
    self.lastState = _sender.state;
}
@end

namespace {

NCSettingsSearchEntry *FindEntry(NSArray<NCSettingsSearchEntry *> *_entries, NSString *_title)
{
    for( NCSettingsSearchEntry *entry in _entries )
        if( [entry.title isEqualToString:_title] )
            return entry;
    return nil;
}

std::vector<std::string> EntryTitles(NSArray<NCSettingsSearchEntry *> *_entries)
{
    std::vector<std::string> titles;
    for( NCSettingsSearchEntry *entry in _entries )
        titles.emplace_back(entry.title.UTF8String);
    return titles;
}

} // namespace

TEST_CASE(PREFIX "NCSettingsSwitchFromCheckbox migrates Cocoa bindings and target/action")
{
    NCModernSettingsUTTarget *const model = [NCModernSettingsUTTarget new];
    model.flag = YES;

    // 1. Bound checkbox
    NSButton *const bound_cb = [NSButton checkboxWithTitle:@"Auto-detect" target:nil action:nil];
    bound_cb.toolTip = @"Detect encoding automatically";
    [bound_cb bind:NSValueBinding toObject:model withKeyPath:@"flag" options:nil];

    NSSwitch *const bound_sw = NCSettingsSwitchFromCheckbox(bound_cb);
    CHECK([bound_cb infoForBinding:NSValueBinding] == nil);
    CHECK([bound_sw infoForBinding:NSValueBinding] != nil);
    CHECK(bound_sw.state == NSControlStateValueOn);
    CHECK([bound_sw.toolTip isEqualToString:@"Detect encoding automatically"]);

    model.flag = NO;
    CHECK(bound_sw.state == NSControlStateValueOff);
    model.flag = YES;
    CHECK(bound_sw.state == NSControlStateValueOn);
    [bound_sw unbind:NSValueBinding];

    // 2. Target/action checkbox
    NSButton *const action_cb = [NSButton checkboxWithTitle:@"Ghostty" target:model action:@selector(onToggle:)];
    action_cb.state = NSControlStateValueOn;
    NSSwitch *const action_sw = NCSettingsSwitchFromCheckbox(action_cb);
    CHECK(action_cb.target == nil);
    CHECK(action_sw.target == model);
    CHECK(action_sw.action == @selector(onToggle:));
    CHECK(action_sw.state == NSControlStateValueOn);
    action_sw.state = NSControlStateValueOff;
    [action_sw sendAction:action_sw.action to:action_sw.target];
    CHECK(model.actionCount == 1);
    CHECK(model.lastState == NSControlStateValueOff);
}

TEST_CASE(PREFIX "NCSettingsFormView reflows cleanly across widths and integrates with NCSettingsSearch")
{
    NCSettingsFormView *const form = [[NCSettingsFormView alloc] initWithInitialWidth:560.];

    NSPopUpButton *const popup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:false];
    [popup addItemsWithTitles:@[@"Same window", @"Separate window", @"Opposite panel"]];
    popup.toolTip = @"Viewer placement";

    NSSwitch *const sw = [[NSSwitch alloc] initWithFrame:NSZeroRect];
    sw.controlSize = NSControlSizeSmall;

    NCSettingsCard *const card = [[NCSettingsCard alloc] initWithFrame:NSZeroRect];
    NCSettingsRow *const placement_row = [NCSettingsRow rowWithTitle:@"Show Viewer in"
                                                            subtitle:@"Choose where Space and F3 open files."
                                                        trailingView:popup];
    NCSettingsRow *const reload_row = [NCSettingsRow rowWithTitle:@"Reload automatically"
                                                         subtitle:@"Refresh open files when modified on disk."
                                                     trailingView:sw];
    [card addRows:@[placement_row, reload_row]];
    [form addSectionWithTitle:@"Display" card:card footer:@"Applies to newly opened files."];

    [form settingsLayoutForWidth:520. minimumHeight:0.];
    const CGFloat narrow_height = form.frame.size.height;
    CHECK(form.frame.size.width == 520.);
    CHECK(narrow_height > 100.);

    [form settingsLayoutForWidth:800. minimumHeight:0.];
    CHECK(form.frame.size.width == 800.);
    CHECK(form.frame.size.height <= narrow_height);
    CHECK(NSWidth(placement_row.frame) > 700.);
    // Trailing popup sits on the right side of the row, far more than 40pt from the title label.
    CHECK(NSMinX(popup.frame) - NSMaxX(placement_row.titleLabel.frame) > 100.);

    // SettingsSearch indexes section header breadcrumbs, row titles, subtitle keywords, and right-aligned popup
    // choices.
    NSArray<NCSettingsSearchEntry *> *const entries = [NCSettingsSearch entriesForPaneView:form
                                                                                identifier:@"PreferencesWindowViewerTab"
                                                                                     title:@"Viewer"
                                                                                     group:@"Viewer"];
    NCSettingsSearchEntry *const show_entry = FindEntry(entries, @"Show Viewer in");
    REQUIRE(show_entry != nil);
    CHECK([show_entry.breadcrumb isEqualToString:@"Viewer › Display"]);

    // Matches via popup item title even though the popup is >100pt right of the label!
    const auto by_popup = EntryTitles([NCSettingsSearch resultsForQuery:@"opposite panel" inEntries:entries]);
    REQUIRE(!by_popup.empty());
    CHECK(by_popup.front() == "Show Viewer in");

    // Matches via row subtitle text!
    const auto by_subtitle = EntryTitles([NCSettingsSearch resultsForQuery:@"modified on disk" inEntries:entries]);
    REQUIRE(!by_subtitle.empty());
    CHECK(by_subtitle.front() == "Reload automatically");

    // Subtitles and footer captions are not indexed as standalone settings entries.
    CHECK(FindEntry(entries, @"Applies to newly opened files.") == nil);
    CHECK(FindEntry(entries, @"Refresh open files when modified on disk.") == nil);

    // Highlight rect spans the full modern row (both title and right-aligned popup).
    const NSRect rect = [NCSettingsSearch highlightRectForEntry:show_entry inPaneView:form];
    CHECK(!NSIsEmptyRect(rect));
    CHECK(NSContainsRect(rect, [form convertRect:placement_row.titleLabel.bounds fromView:placement_row.titleLabel]));
    CHECK(NSContainsRect(rect, [form convertRect:popup.bounds fromView:popup]));

    // Section header is also highlightable (not treated as an invisible tab page).
    NCSettingsSearchEntry *const section_entry = FindEntry(entries, @"Display");
    REQUIRE(section_entry != nil);
    CHECK(!NSIsEmptyRect([NCSettingsSearch highlightRectForEntry:section_entry inPaneView:form]));
}

TEST_CASE(PREFIX "NCSettingsResponsiveContainerView expands to fill available detail width and height")
{
    NSView *const inner = [[NSView alloc] initWithFrame:NSMakeRect(0., 0., 500., 300.)];
    NCSettingsResponsiveContainerView *const container =
        [[NCSettingsResponsiveContainerView alloc] initWithContentView:inner
                                                          minimumWidth:540.
                                                         minimumHeight:320.
                                                                insets:NSEdgeInsetsMake(8., 8., 8., 8.)];

    [container settingsLayoutForWidth:760. minimumHeight:540.];
    CHECK(container.frame.size.width == 760.);
    CHECK(container.frame.size.height == 540.);
    CHECK(inner.frame.size.width == 744.);
    CHECK(inner.frame.size.height == 524.);

    // Never shrinks below minimum content size + insets.
    [container settingsLayoutForWidth:400. minimumHeight:200.];
    CHECK(container.frame.size.width == 556.);
    CHECK(container.frame.size.height == 336.);
}
