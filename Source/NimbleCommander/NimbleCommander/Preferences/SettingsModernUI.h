// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#pragma once

#include <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

// A pane view that adapts smoothly to the Settings detail column's width and available height.
// Implemented by NCSettingsFormView and NCSettingsResponsiveContainerView.
@protocol NCSettingsResponsiveView <NSObject>
- (void)settingsLayoutForWidth:(CGFloat)_width minimumHeight:(CGFloat)_minimum_height;
@end

// Bold section title rendered above an NCSettingsCard. Indexed by NCSettingsSearch as a section
// breadcrumb for the controls inside the card below it.
@interface NCSettingsSectionHeader : NSTextField
+ (instancetype)headerWithTitle:(NSString *)_title;
@end

// Secondary wrapping subtitle inside a settings row or below a card. Attached as keywords to its
// owning row's search entry rather than indexed as an independent setting title.
@interface NCSettingsCaptionLabel : NSTextField
+ (instancetype)captionWithText:(NSString *)_text;
@end

// A single full-width row inside an NCSettingsCard: left-aligned title (+ optional wrapping
// subtitle) and a right-aligned trailing control (NSSwitch, NSPopUpButton, NSButton, NSTextField,
// or a small horizontal control cluster).
@interface NCSettingsRow : NSView

@property(nonatomic, readonly) NSTextField *titleLabel;
@property(nonatomic, readonly, nullable) NCSettingsCaptionLabel *subtitleLabel;
@property(nonatomic, readonly, nullable) NSView *trailingView;

+ (instancetype)rowWithTitle:(NSString *)_title
                    subtitle:(nullable NSString *)_subtitle
                trailingView:(nullable NSView *)_trailing_view;

// Updates preferredMaxLayoutWidth on the title/subtitle so multi-line descriptions wrap cleanly.
- (void)updateWrapWidthForRowWidth:(CGFloat)_row_width;

@end

// A rounded, lightly filled inset card grouping related rows (matching macOS System Settings),
// with automatic 1pt inset horizontal dividers between rows and live light/dark adaptation.
@interface NCSettingsCard : NSView

- (void)addRow:(NSView *)_row;
- (void)addRows:(NSArray<NSView *> *)_rows;
- (void)updateWrapWidthsForCardWidth:(CGFloat)_card_width;
+ (NSBox *)hairlineSeparator;

@end

// Flipped responsive vertical form container for modern grouped-card Settings panes.
@interface NCSettingsFormView : NSView <NCSettingsResponsiveView>

- (instancetype)initWithInitialWidth:(CGFloat)_width;

// Adds a titled section containing a grouped card and an optional footer caption below the card.
- (void)addSectionWithTitle:(nullable NSString *)_title
                       card:(NCSettingsCard *)_card
                     footer:(nullable NSString *)_footer;

// Adds an arbitrary full-width block (such as a table card with toolbar controls) to the form.
- (void)addFullWidthView:(NSView *)_view topSpacing:(CGFloat)_top_spacing;

// Marks a subview inside the form as vertically expandable (e.g. a scroll view holding a table)
// so when the window is taller than the form's minimum height, that view absorbs extra space.
- (void)setFlexibleHeightConstraint:(NSLayoutConstraint *)_constraint minimumHeight:(CGFloat)_min_height;

// Lays out the form at _width and sizes its frame height cleanly without unsatisfiable constraints.
- (void)settingsLayoutForWidth:(CGFloat)_width minimumHeight:(CGFloat)_minimum_height;

// Re-runs layout at the current width and last requested minimum height (e.g. after dynamic text or
// visibility changes inside a row or footer).
- (void)relayout;

@end

// Wraps an existing full-bleed / master-detail pane view (such as Themes, Hotkeys, Editors, Tools)
// so it fills the Settings detail pane's width and height smoothly with consistent inset padding.
@interface NCSettingsResponsiveContainerView : NSView <NCSettingsResponsiveView>

- (instancetype)initWithContentView:(NSView *)_content
                       minimumWidth:(CGFloat)_min_width
                      minimumHeight:(CGFloat)_min_height
                             insets:(NSEdgeInsets)_insets;

@end

// Detaches a view from a legacy XIB superview and drops fixed width/height constraints placed on it.
void NCSettingsDetach(NSView *_view);

// Creates a native macOS NSSwitch replacing a legacy XIB checkbox, migrating its Cocoa bindings
// (value, enabled, hidden) and/or target/action/state/enabled/tooltip, and unbinding the checkbox.
NSSwitch *NCSettingsSwitchFromCheckbox(NSButton *_checkbox);

// Finds the first descendant NSControl whose binding for _binding_name contains _keypath_substring.
NSControl *_Nullable NCSettingsFindControlByBinding(NSView *_root,
                                                    NSBindingName _binding_name,
                                                    NSString *_keypath_substring);

// Finds the first descendant NSControl whose action equals _action.
NSControl *_Nullable NCSettingsFindControlByAction(NSView *_root, SEL _action);

// Finds the first descendant NSButton (excluding NSPopUpButton) whose action equals _action.
NSButton *_Nullable NCSettingsFindButtonByAction(NSView *_root, SEL _action);

// Finds the first descendant checkbox (non-popup NSButton) that has neither NSValueBinding nor an action.
NSButton *_Nullable NCSettingsFindUnboundActionlessCheckbox(NSView *_root);

// Builds a compact horizontal stack of trailing controls (e.g. popup + button, or field + label).
NSStackView *NCSettingsTrailingCluster(NSArray<NSView *> *_views, CGFloat _spacing);

NS_ASSUME_NONNULL_END
