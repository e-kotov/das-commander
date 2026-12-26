// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "Tests.h"
#include <Base/KeyCodes.h>
#include <Base/algo.h>
#include <Config/ConfigImpl.h>
#include <Config/NonPersistentOverwritesStorage.h>
#include <Config/ObjCBridge.h>
#include <NimbleCommander/Bootstrap/Actions.h>
#include <NimbleCommander/Core/ActionsShortcutsManager.h>
#include <NimbleCommander/Preferences/SettingsModernPanes.h>
#include <NimbleCommander/Preferences/SettingsModernUI.h>
#include <NimbleCommander/Preferences/SettingsSearch.h>
#include <Panel/ExternalTools.h>
#include <Utility/ObjCpp.h>

#include <cmath>
#include <functional>
#include <memory>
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

// Declared locally because PreferencesWindowHotkeysTab.h imports NimbleCommanderCommon-Swift.h,
// which is private to the NimbleCommanderCommon static library target.
@interface PreferencesWindowHotkeysTab : NSViewController <NSTableViewDataSource, NSTableViewDelegate>
- (id)initWithToolsStorage:(std::function<nc::panel::ExternalToolsStorage &()>)_tool_storage
    actionsShortcutsManager:(nc::utility::ActionsShortcutsManager &)_actions_shortcuts_manager;
- (NSNumber *)settingsNavigationActionForKeyEquivalent:(NSEvent *)_event;
- (void)rebuildAll;
@end

TEST_CASE(PREFIX "NCSettingsSwitchFromCheckbox migrates Cocoa bindings and target/action")
{
    [NSApplication sharedApplication];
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
    CHECK([bound_sw.accessibilityLabel isEqualToString:@"Auto-detect"]);
    CHECK([bound_sw.accessibilityHelp isEqualToString:@"Detect encoding automatically"]);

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
    REQUIRE([action_sw sendAction:action_sw.action to:action_sw.target]);
    CHECK(model.actionCount == 1);
    CHECK(model.lastState == NSControlStateValueOff);

    // 3. Round-trip through NCConfigObjCBridge: toggling an NSSwitch must write a JSON boolean,
    // not a JSON integer, so Config::GetBool() observes the toggle.
    nc::config::ConfigImpl config{R"({"viewer":{"autoRefresh":true}})",
                                  std::make_shared<nc::config::NonPersistentOverwritesStorage>("")};
    NCConfigObjCBridge *const bridge = [[NCConfigObjCBridge alloc] initWithConfig:config];
    NSButton *const cfg_cb = [NSButton checkboxWithTitle:@"Reload" target:nil action:nil];
    [cfg_cb bind:NSValueBinding toObject:bridge withKeyPath:@"viewer.autoRefresh" options:nil];

    NSSwitch *const cfg_sw = NCSettingsSwitchFromCheckbox(cfg_cb);
    CHECK(cfg_sw.state == NSControlStateValueOn);
    [cfg_sw performClick:nil];
    CHECK(cfg_sw.state == NSControlStateValueOff);
    CHECK(config.Get("viewer.autoRefresh").GetType() == rapidjson::kFalseType);
    CHECK(config.GetBool("viewer.autoRefresh") == false);
    [cfg_sw performClick:nil];
    CHECK(cfg_sw.state == NSControlStateValueOn);
    CHECK(config.Get("viewer.autoRefresh").GetType() == rapidjson::kTrueType);
    CHECK(config.GetBool("viewer.autoRefresh") == true);
    [cfg_sw unbind:NSValueBinding];

    // 4. Locale-independent button discovery helpers (by action and unbound/actionless checkbox).
    NSView *const host = [[NSView alloc] initWithFrame:NSMakeRect(0., 0., 200., 100.)];
    NSButton *const localized_btn = [NSButton buttonWithTitle:@"Zurücksetzen" target:model action:@selector(onToggle:)];
    NSButton *const unbound_cb = [NSButton checkboxWithTitle:@"Bei Aktivität anzeigen" target:nil action:nil];
    [host addSubview:localized_btn];
    [host addSubview:unbound_cb];
    CHECK(NCSettingsFindButtonByAction(host, @selector(onToggle:)) == localized_btn);
    CHECK(NCSettingsFindUnboundActionlessCheckbox(host) == unbound_cb);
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

    // Hiding a row subtitle collapses its height on relayout and excludes it from search indexing.
    const CGFloat height_with_subtitle = form.frame.size.height;
    reload_row.subtitleLabel.hidden = true;
    [form relayout];
    CHECK(form.frame.size.height < height_with_subtitle);
    NSArray<NCSettingsSearchEntry *> *const after_hide =
        [NCSettingsSearch entriesForPaneView:form
                                  identifier:@"PreferencesWindowViewerTab"
                                       title:@"Viewer"
                                       group:@"Viewer"];
    CHECK([NCSettingsSearch resultsForQuery:@"modified on disk" inEntries:after_hide].count == 0);

    // Radio button cell titles inside an NSMatrix trailing view are indexed as keywords.
    NSButtonCell *const proto = [[NSButtonCell alloc] init];
    [proto setButtonType:NSButtonTypeRadio];
    NSMatrix *const matrix = [[NSMatrix alloc] initWithFrame:NSMakeRect(0., 0., 180., 40.)
                                                        mode:NSRadioModeMatrix
                                                   prototype:proto
                                                numberOfRows:2
                                             numberOfColumns:1];
    [[matrix cellAtRow:0 column:0] setTitle:@"Hollow block"];
    [[matrix cellAtRow:1 column:0] setTitle:@"Vertical bar"];
    [matrix sizeToCells];
    NCSettingsCard *const radio_card = [[NCSettingsCard alloc] initWithFrame:NSZeroRect];
    [radio_card addRow:[NCSettingsRow rowWithTitle:@"Cursor style" subtitle:nil trailingView:matrix]];
    [form addSectionWithTitle:@"Appearance" card:radio_card footer:nil];
    [form relayout];
    NSArray<NCSettingsSearchEntry *> *const with_radio =
        [NCSettingsSearch entriesForPaneView:form
                                  identifier:@"PreferencesWindowTerminalTab"
                                       title:@"Terminal"
                                       group:@"Integrations"];
    const auto by_radio = EntryTitles([NCSettingsSearch resultsForQuery:@"hollow block" inEntries:with_radio]);
    REQUIRE(!by_radio.empty());
    CHECK(by_radio.front() == "Cursor style");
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

TEST_CASE(PREFIX "NCSettingsDetach preserves intrinsic content size after prior legacy layout")
{
    // Simulate a legacy XIB view that has already run layoutSubtreeIfNeeded (generating internal
    // NSContentSizeLayoutConstraint objects) before its controls are migrated into modern rows.
    NSView *const legacy = [[NSView alloc] initWithFrame:NSMakeRect(0., 0., 600., 200.)];

    NSTextField *const path_field = [NSTextField textFieldWithString:@""];
    path_field.editable = true;
    path_field.bezeled = true;
    path_field.usesSingleLineMode = true;
    path_field.translatesAutoresizingMaskIntoConstraints = false;
    [path_field.widthAnchor constraintEqualToConstant:300.].active = true;

    NSPopUpButton *const count_popup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:false];
    [count_popup addItemsWithTitles:@[@"1", @"2", @"3", @"4", @"5"]];
    count_popup.translatesAutoresizingMaskIntoConstraints = false;

    NSButton *const choose_btn = [NSButton buttonWithTitle:@"Choose operations..." target:nil action:nil];
    choose_btn.translatesAutoresizingMaskIntoConstraints = false;
    [choose_btn.widthAnchor constraintGreaterThanOrEqualToConstant:80.].active = true;

    [legacy addSubview:path_field];
    [legacy addSubview:count_popup];
    [legacy addSubview:choose_btn];
    [NSLayoutConstraint activateConstraints:@[
        [path_field.topAnchor constraintEqualToAnchor:legacy.topAnchor constant:10.],
        [path_field.leadingAnchor constraintEqualToAnchor:legacy.leadingAnchor constant:10.],
        [count_popup.topAnchor constraintEqualToAnchor:path_field.bottomAnchor constant:10.],
        [count_popup.leadingAnchor constraintEqualToAnchor:legacy.leadingAnchor constant:10.],
        [choose_btn.centerYAnchor constraintEqualToAnchor:count_popup.centerYAnchor],
        [choose_btn.leadingAnchor constraintEqualToAnchor:count_popup.trailingAnchor constant:8.],
    ]];
    [legacy layoutSubtreeIfNeeded];

    NCSettingsDetach(path_field);
    [path_field.widthAnchor constraintEqualToConstant:220.].active = true;
    NCSettingsDetach(count_popup);
    NCSettingsDetach(choose_btn);

    NCSettingsFormView *const form = [[NCSettingsFormView alloc] initWithInitialWidth:620.];
    NCSettingsCard *const card = [[NCSettingsCard alloc] initWithFrame:NSZeroRect];
    [card addRow:[NCSettingsRow rowWithTitle:@"Default left panel path" subtitle:nil trailingView:path_field]];
    [card addRow:[NCSettingsRow rowWithTitle:@"Simultaneous operations per window"
                                    subtitle:nil
                                trailingView:NCSettingsTrailingCluster(@[count_popup, choose_btn], 8.)]];
    [form addSectionWithTitle:@"Startup" card:card footer:nil];

    [form settingsLayoutForWidth:620. minimumHeight:0.];
    CHECK(path_field.frame.size.width == 220.);
    CHECK(path_field.frame.size.height >= 20.);
    CHECK(count_popup.frame.size.width >= 40.);
    CHECK(count_popup.frame.size.width <= 120.);
    CHECK(count_popup.frame.size.height >= 20.);
    CHECK(choose_btn.frame.size.width >= 100.);
    CHECK(choose_btn.frame.size.height >= 20.);
}

TEST_CASE(PREFIX "NCSettingsRow links switches and trailing controls to their visible label for VoiceOver")
{
    NSSwitch *const sw = [[NSSwitch alloc] initWithFrame:NSZeroRect];
    sw.controlSize = NSControlSizeSmall;
    NCSettingsRow *const switch_row = [NCSettingsRow rowWithTitle:@"Reload automatically"
                                                         subtitle:@"Refresh open files when they change on disk."
                                                     trailingView:sw];
    CHECK(sw.accessibilityTitleUIElement == switch_row.titleLabel);
    CHECK([sw.accessibilityLabel isEqualToString:@"Reload automatically"]);
    CHECK([sw.accessibilityHelp isEqualToString:@"Refresh open files when they change on disk."]);
    CHECK([switch_row.titleLabel.accessibilityServesAsTitleForUIElements containsObject:sw]);

    // Migrated switch placed in a row adopts the row's visible label (not a stale legacy checkbox title).
    NSButton *const legacy_cb = [NSButton checkboxWithTitle:@"Show when NC is active" target:nil action:nil];
    NSSwitch *const migrated_sw = NCSettingsSwitchFromCheckbox(legacy_cb);
    CHECK([migrated_sw.accessibilityLabel isEqualToString:@"Show when NC is active"]);
    NCSettingsRow *const migrated_row = [NCSettingsRow rowWithTitle:@"Show notifications when Das Commander is active"
                                                           subtitle:nil
                                                       trailingView:migrated_sw];
    CHECK(migrated_sw.accessibilityTitleUIElement == migrated_row.titleLabel);
    CHECK([migrated_sw.accessibilityLabel isEqualToString:@"Show notifications when Das Commander is active"]);

    // Trailing clusters link popups (title + label) and push buttons (titleUIElement without clobbering button title).
    NSPopUpButton *const popup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:false];
    [popup addItemsWithTitles:@[@"1", @"2"]];
    NSButton *const push = [NSButton buttonWithTitle:@"Choose operations..." target:nil action:nil];
    NCSettingsRow *const cluster_row = [NCSettingsRow rowWithTitle:@"Simultaneous operations per window"
                                                          subtitle:nil
                                                      trailingView:NCSettingsTrailingCluster(@[popup, push], 8.)];
    CHECK(popup.accessibilityTitleUIElement == cluster_row.titleLabel);
    CHECK([popup.accessibilityLabel isEqualToString:@"Simultaneous operations per window"]);
    CHECK(push.accessibilityTitleUIElement == cluster_row.titleLabel);
    CHECK(![push.accessibilityLabel isEqualToString:@"Simultaneous operations per window"]);
    CHECK([push.title isEqualToString:@"Choose operations..."]);
}

TEST_CASE(PREFIX "NCSettingsAddMasterDetailFooterButton adds a button below the detail view that search finds")
{
    // A pane laid out like the Themes XIB: a list with its +/- control below it on the left, and a detail
    // view pinned to the pane's bottom edge on the right.
    NSView *const pane = [[NSView alloc] initWithFrame:NSMakeRect(0., 0., 730., 372.)];
    NSScrollView *const list = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    NSSegmentedControl *const plus_minus =
        [NSSegmentedControl segmentedControlWithLabels:@[@"+", @"-"]
                                          trackingMode:NSSegmentSwitchTrackingMomentary
                                                target:nil
                                                action:nil];
    NSScrollView *const detail = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    for( NSView *view in @[list, plus_minus, detail] ) {
        view.translatesAutoresizingMaskIntoConstraints = false;
        [pane addSubview:view];
    }
    NSLayoutConstraint *const detail_bottom = [pane.bottomAnchor constraintEqualToAnchor:detail.bottomAnchor
                                                                                constant:20.];
    [NSLayoutConstraint activateConstraints:@[
        [list.leadingAnchor constraintEqualToAnchor:pane.leadingAnchor constant:20.],
        [list.topAnchor constraintEqualToAnchor:pane.topAnchor constant:20.],
        [list.widthAnchor constraintEqualToConstant:144.],
        [plus_minus.leadingAnchor constraintEqualToAnchor:list.leadingAnchor],
        [plus_minus.topAnchor constraintEqualToAnchor:list.bottomAnchor constant:1.],
        [pane.bottomAnchor constraintEqualToAnchor:plus_minus.bottomAnchor constant:20.],
        [detail.leadingAnchor constraintEqualToAnchor:list.trailingAnchor constant:8.],
        [detail.topAnchor constraintEqualToAnchor:pane.topAnchor constant:20.],
        [pane.trailingAnchor constraintEqualToAnchor:detail.trailingAnchor constant:20.],
        detail_bottom,
    ]];

    NCModernSettingsUTTarget *const target = [[NCModernSettingsUTTarget alloc] init];
    NSButton *const button = NCSettingsAddMasterDetailFooterButton(
        pane, detail, plus_minus, @"Revert All Themes…", target, @selector(onToggle:));
    REQUIRE(button != nil);
    CHECK(button.superview == pane);
    CHECK(button.target == target);
    CHECK(button.action == @selector(onToggle:));
    CHECK(!detail_bottom.active);

    NSView *const wrapped = NCModernizeMasterDetailPaneView(pane, 560., 360.);
    NCSettingsResponsiveContainerView *const container = nc::objc_cast<NCSettingsResponsiveContainerView>(wrapped);
    REQUIRE(container != nil);
    [container settingsLayoutForWidth:760. minimumHeight:480.];

    // The button sits in the bottom row at the detail view's trailing edge, and the two do not overlap.
    const NSRect button_rect = [button alignmentRectForFrame:button.frame];
    const NSRect control_rect = [plus_minus alignmentRectForFrame:plus_minus.frame];
    CHECK(std::abs(NSMaxX(button_rect) - NSMaxX(detail.frame)) <= 1.);
    CHECK(std::abs(NSMidY(button_rect) - NSMidY(control_rect)) <= 1.);
    CHECK(NSMinX(button_rect) >= NSMaxX(control_rect) + 8.);
    CHECK(NSMinY(detail.frame) >= NSMaxY(button_rect));
    CHECK(detail.frame.size.height > 300.);

    NSArray<NCSettingsSearchEntry *> *const entries = [NCSettingsSearch entriesForPaneView:wrapped
                                                                                identifier:@"PreferencesWindowThemesTab"
                                                                                     title:@"Themes"
                                                                                     group:@"General"];
    const auto results = EntryTitles([NCSettingsSearch resultsForQuery:@"revert all" inEntries:entries]);
    REQUIRE(!results.empty());
    CHECK(results.front() == "Revert All Themes…");

    // Disabled while nothing can be reverted, it is still found.
    button.enabled = false;
    NSArray<NCSettingsSearchEntry *> *const disabled_entries =
        [NCSettingsSearch entriesForPaneView:wrapped
                                  identifier:@"PreferencesWindowThemesTab"
                                       title:@"Themes"
                                       group:@"General"];
    CHECK([NCSettingsSearch resultsForQuery:@"revert all" inEntries:disabled_entries].count == 1);
}

TEST_CASE(PREFIX "HotkeysTab resolves live Settings navigation shortcuts and keeps hidden close_window")
{
    [NSApplication sharedApplication];
    nc::config::ConfigImpl cfg{R"({
        "hotkeyOverrides_v1": {},
        "externalTools": {"tools_v1": []}
    })",
                               std::make_shared<nc::config::NonPersistentOverwritesStorage>("")};
    nc::panel::ExternalToolsStorage tools{"externalTools.tools_v1", cfg};
    nc::core::ActionsShortcutsManager shortcuts{
        nc::bootstrap::g_ActionsTags, nc::bootstrap::g_DefaultActionShortcuts, cfg};

    @autoreleasepool {
        NSMenu *const previous_menu = NSApp.mainMenu;
        const auto restore_menu = at_scope_end([&] { NSApp.mainMenu = previous_menu; });

        NSMenu *const menu = [[NSMenu alloc] initWithTitle:@"Main"];
        NSMenuItem *const file_root = [[NSMenuItem alloc] initWithTitle:@"File" action:nil keyEquivalent:@""];
        NSMenu *const file_menu = [[NSMenu alloc] initWithTitle:@"File"];
        NSMenuItem *const close_window_item = [[NSMenuItem alloc] initWithTitle:@"Close Window"
                                                                         action:@selector(performClose:)
                                                                  keyEquivalent:@"W"];
        close_window_item.tag = 11'041; // menu.file.close_window
        close_window_item.hidden = YES;
        [file_menu addItem:close_window_item];
        file_root.submenu = file_menu;
        [menu addItem:file_root];
        NSApp.mainMenu = menu;

        PreferencesWindowHotkeysTab *const tab = [[PreferencesWindowHotkeysTab alloc]
               initWithToolsStorage:[&]() -> nc::panel::ExternalToolsStorage & { return tools; }
            actionsShortcutsManager:shortcuts];
        CHECK_FALSE(tab.viewLoaded);

        const auto make_key = [](NSString *_chars, unsigned short _code, NSEventModifierFlags _mods) {
            return [NSEvent keyEventWithType:NSEventTypeKeyDown
                                    location:NSZeroPoint
                               modifierFlags:_mods
                                   timestamp:0
                                windowNumber:0
                                     context:nil
                                  characters:_chars
                 charactersIgnoringModifiers:_chars
                                   isARepeat:NO
                                     keyCode:_code];
        };

        // Default Cmd+F -> find (1), Cmd+[ -> back (2), Cmd+] -> forward (3)
        CHECK([[tab settingsNavigationActionForKeyEquivalent:make_key(@"f",
                                                                      nc::base::keycodes::kVK_ANSI_F,
                                                                      NSEventModifierFlagCommand)] intValue] == 1);
        CHECK([[tab settingsNavigationActionForKeyEquivalent:make_key(@"[",
                                                                      nc::base::keycodes::kVK_ANSI_LeftBracket,
                                                                      NSEventModifierFlagCommand)] intValue] == 2);
        CHECK([[tab settingsNavigationActionForKeyEquivalent:make_key(@"]",
                                                                      nc::base::keycodes::kVK_ANSI_RightBracket,
                                                                      NSEventModifierFlagCommand)] intValue] == 3);

        // Live override updates resolution immediately
        REQUIRE(shortcuts.SetShortcutOverride("menu.file.find", nc::utility::ActionShortcut{"⌥⌘f"}));
        CHECK([tab settingsNavigationActionForKeyEquivalent:make_key(@"f",
                                                                     nc::base::keycodes::kVK_ANSI_F,
                                                                     NSEventModifierFlagCommand)] == nil);
        CHECK([[tab settingsNavigationActionForKeyEquivalent:make_key(@"f",
                                                                      nc::base::keycodes::kVK_ANSI_F,
                                                                      NSEventModifierFlagCommand |
                                                                          NSEventModifierFlagOption)] intValue] == 1);

        // Cmd+W is reserved to close Settings even if persisted on a navigation action
        REQUIRE(shortcuts.SetShortcutOverride("menu.file.find", nc::utility::ActionShortcut{"⌘w"}));
        CHECK([tab settingsNavigationActionForKeyEquivalent:make_key(@"w",
                                                                     nc::base::keycodes::kVK_ANSI_W,
                                                                     NSEventModifierFlagCommand)] == nil);

        // Verify hidden menu.file.close_window is kept in the NIB-free table model while absent menu items are dropped
        [tab rebuildAll];
        CHECK_FALSE(tab.viewLoaded);
        NSTableView *const dummy_table = [[NSTableView alloc] initWithFrame:NSZeroRect];
        const NSInteger row_count = [tab numberOfRowsInTableView:dummy_table];
        CHECK(row_count >= 1);
        NSTableColumn *const action_col = [[NSTableColumn alloc] initWithIdentifier:@"action"];
        bool found_close_window = false;
        bool found_absent_close = false;
        for( NSInteger row = 0; row < row_count; ++row ) {
            NSView *const cell = [tab tableView:dummy_table viewForTableColumn:action_col row:row];
            if( [cell isKindOfClass:NSTextField.class] ) {
                NSTextField *const tf = static_cast<NSTextField *>(cell);
                if( [tf.toolTip isEqualToString:@"menu.file.close_window"] &&
                    [tf.stringValue containsString:@"Close Window"] ) {
                    found_close_window = true;
                }
                if( [tf.toolTip isEqualToString:@"menu.file.close"] )
                    found_absent_close = true;
            }
        }
        CHECK(found_close_window);
        CHECK_FALSE(found_absent_close);
    }
}
