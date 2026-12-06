// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#pragma once

// Plain Objective-C: this header is imported into Swift through the bridging header.
#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

// A typedef, not `using`: Swift imports this header.
typedef NS_ENUM(uint8_t, NCSettingsSearchEntryKind) { // NOLINT(modernize-use-using)
    /// A whole settings pane, e.g. "Panels".
    NCSettingsSearchEntryKindPane = 0,
    /// A section inside a pane: a segment of a tab view or a titled box, e.g. "Panels › Tags".
    NCSettingsSearchEntryKindSection = 1,
    /// A single label, checkbox, radio button or button.
    NCSettingsSearchEntryKindSetting = 2,
    /// A pane's own filter field (Hotkeys). It matches every query and forwards it to the field.
    NCSettingsSearchEntryKindFilter = 3,
};

/// One searchable item in the settings window, found by walking a pane's views.
@interface NCSettingsSearchEntry : NSObject
- (instancetype)init NS_UNAVAILABLE;
@property(nonatomic, readonly) NCSettingsSearchEntryKind kind;
/// The visible text, cleaned up for display ("Show hidden files", not "Show hidden files:").
@property(nonatomic, readonly, copy) NSString *title;
@property(nonatomic, readonly, copy) NSString *paneIdentifier;
@property(nonatomic, readonly, copy) NSString *paneTitle;
/// The sections inside the pane that lead to the item, outermost first.
@property(nonatomic, readonly, copy) NSArray<NSString *> *path;
/// The pane title and the path, e.g. "Panels › Layout".
@property(nonatomic, readonly, copy) NSString *breadcrumb;
/// Extra searchable text that is not shown, such as the control's tooltip.
@property(nonatomic, readonly, copy) NSString *keywords;
/// The view to highlight. Nil for a pane entry.
@property(nonatomic, readonly, weak, nullable) NSView *target;
/// The tab view items to select, outermost first, so that the target becomes visible.
@property(nonatomic, readonly, copy) NSArray<NSTabViewItem *> *tabItems;
@end

@interface NCSettingsSearch : NSObject

/// Indexes a pane: the pane itself, its sections and every static label, checkbox, radio button and
/// push button, including those on tab view items that are not selected. The rows of an outline
/// list whose items have a `title` (the Themes properties) are indexed through its data source.
/// Editable fields, values bound to settings, other table contents, pop-up menus and hidden views
/// are left out. Sections of a
/// tab view are indexed when the user can switch to them: by its own tabs, by a segmented control
/// with the same labels, or because it has a single item. A tab view driven by other state (the
/// Panels layout details) contributes only the item it shows.
+ (NSArray<NCSettingsSearchEntry *> *)entriesForPaneView:(NSView *)paneView
                                              identifier:(NSString *)identifier
                                                   title:(NSString *)title
    NS_SWIFT_NAME(entries(forPaneView:identifier:title:));

/// The same, for a pane in a sidebar group: a query for the group's name ("panels" for File Panels)
/// also finds the pane, and the group's name can narrow a query for the pane's items like the pane
/// title does ("panels choose operations").
+ (NSArray<NCSettingsSearchEntry *> *)entriesForPaneView:(NSView *)paneView
                                              identifier:(NSString *)identifier
                                                   title:(NSString *)title
                                                   group:(nullable NSString *)group
    NS_SWIFT_NAME(entries(forPaneView:identifier:title:group:));

/// The entries matching every word of the query, best first. A word matches the start of a word
/// in the entry's title or tooltip, or anywhere in it once three characters are typed; the pane
/// and section names can narrow a query but cannot match on their own. Filter entries come last
/// and match any query that is not blank, including symbols such as "⌘[" that match no setting.
+ (NSArray<NCSettingsSearchEntry *> *)resultsForQuery:(NSString *)query
                                            inEntries:(NSArray<NCSettingsSearchEntry *> *)entries
    NS_SWIFT_NAME(results(forQuery:in:));

/// Whether the entry's control is still in the pane, possibly on a tab that is not selected. False
/// for a Panels layout detail once another layout is shown.
+ (BOOL)canRevealEntry:(NCSettingsSearchEntry *)entry inPaneView:(NSView *)paneView NS_SWIFT_NAME(canReveal(_:in:));

/// Selects the tab view items leading to the entry (keeping a matching segmented control in step)
/// and scrolls the target into view. Returns NO if the target is gone or not inside the pane.
+ (BOOL)revealEntry:(NCSettingsSearchEntry *)entry inPaneView:(NSView *)paneView NS_SWIFT_NAME(reveal(_:in:));

/// The rectangle to highlight for a revealed entry, in the pane view's coordinates: the target,
/// widened to the control to the right of a label. NSZeroRect when nothing should be highlighted.
+ (NSRect)highlightRectForEntry:(NCSettingsSearchEntry *)entry inPaneView:(NSView *)paneView;

/// Briefly outlines the revealed entry in the pane.
+ (void)flashEntry:(NCSettingsSearchEntry *)entry inPaneView:(NSView *)paneView NS_SWIFT_NAME(flash(_:in:));

/// Puts the query into a filter entry's field and notifies the field's delegate, as typing would.
+ (void)applyQuery:(NSString *)query toFilterEntry:(NCSettingsSearchEntry *)entry NS_SWIFT_NAME(apply(query:to:));

/// The entry's breadcrumb, shortened to fit the width in the font by replacing whole sections
/// with "…": first the inner sections after the pane, then the pane, so that the innermost
/// section always stays readable ("Themes › … › List mode", then "… › List mode"). Returns the
/// shortest form when nothing fits; the label truncates that.
+ (NSString *)breadcrumbForEntry:(NCSettingsSearchEntry *)entry
                    fittingWidth:(CGFloat)width
                            font:(NSFont *)font NS_SWIFT_NAME(breadcrumb(for:fittingWidth:font:));

/// Lower-cased, accent-free words separated by single spaces. Exposed for the tests.
+ (NSString *)normalizedString:(NSString *)string;

@end

NS_ASSUME_NONNULL_END
