// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#pragma once

#include <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

// Modernizes legacy XIB-backed Settings pane views into full-width macOS System Settings grouped
// cards while preserving every Cocoa binding, outlet, action, and modal sheet from the XIB.
// The System Integration switches are nil in the sandboxed build, which cannot change these macOS settings.
NSView *NCModernizeGeneralPaneView(NSView *_legacy_view,
                                   NSSwitch *_Nullable _folder_handler_switch,
                                   NSSwitch *_Nullable _file_viewer_switch);
NSView *NCModernizeGeneralPaneView(NSView *_legacy_view,
                                   NSSwitch *_Nullable _folder_handler_switch,
                                   NSSwitch *_Nullable _file_viewer_switch,
                                   NSSwitch *_Nullable _launch_app_bundles_switch);
NSView *NCModernizeViewerPaneView(NSView *_legacy_view,
                                  NSPopUpButton *_default_encoding,
                                  NSSwitch *_prepare_ql_switch,
                                  NSPopUpButton *_kept_ql_popup,
                                  NSSwitch *_low_power_ql_switch,
                                  NSSwitch *_low_priority_loading_switch);
NSView *NCModernizeTerminalPaneView(NSView *_legacy_view);

// Panels sub-pages (Behaviour, Presentation, Quick Search, Tags).
NSView *NCModernizePanelsBehaviourPaneView(NSView *_legacy_view);
NSView *NCModernizePanelsPresentationPaneView(NSView *_legacy_view);
NSView *NCModernizePanelsQuickSearchPaneView(NSView *_legacy_view);
NSView *NCModernizePanelsTagsPaneView(NSView *_legacy_view);

// Wraps master-detail / table-heavy panes (Themes, Editors, Tools, Hotkeys) in a responsive
// full-bleed container so they expand cleanly with the Settings window.
NSView *NCModernizeMasterDetailPaneView(NSView *_legacy_view, CGFloat _min_width, CGFloat _min_height);

// Adds a push button at the trailing end of a master-detail pane's bottom row, level with _row_anchor
// (such as the list's +/- control), and ends _detail above it. Call it on the legacy view before
// wrapping it. As an ordinary button of the pane, Settings search finds it by its title.
NSButton *NCSettingsAddMasterDetailFooterButton(NSView *_legacy_view,
                                                NSView *_detail,
                                                NSView *_row_anchor,
                                                NSString *_title,
                                                id _Nullable _target,
                                                SEL _action);

NS_ASSUME_NONNULL_END
