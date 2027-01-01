// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "SettingsModernPanes.h"
#include "SettingsModernUI.h"
#include <Utility/ObjCpp.h>

namespace {

constexpr CGFloat g_DefaultFormWidth = 620.;

NSView *FindFirstOfClass(NSView *_root, Class _cls)
{
    if( !_root )
        return nil;
    if( [_root isKindOfClass:_cls] )
        return _root;
    if( NSTabView *const tv = nc::objc_cast<NSTabView>(_root) ) {
        for( NSTabViewItem *item in tv.tabViewItems )
            if( NSView *const found = FindFirstOfClass(item.view, _cls) )
                return found;
        return nil;
    }
    for( NSView *sub in _root.subviews )
        if( NSView *const found = FindFirstOfClass(sub, _cls) )
            return found;
    return nil;
}

void AddSwitchRow(NCSettingsCard *_card, NSButton *_checkbox, NSString *_title, NSString *_subtitle = nil)
{
    if( !_checkbox )
        return;
    NSString *const title = _title.length ? _title : _checkbox.title;
    NSSwitch *const sw = NCSettingsSwitchFromCheckbox(_checkbox);
    [_card addRow:[NCSettingsRow rowWithTitle:title subtitle:_subtitle trailingView:sw]];
}

void AddControlRow(NCSettingsCard *_card, NSView *_control, NSString *_title, NSString *_subtitle = nil)
{
    if( !_control )
        return;
    NCSettingsDetach(_control);
    [_card addRow:[NCSettingsRow rowWithTitle:_title subtitle:_subtitle trailingView:_control]];
}

void PinWidth(NSView *_view, CGFloat _width)
{
    [_view.widthAnchor constraintEqualToConstant:_width].active = true;
}

} // namespace

NSView *NCModernizeGeneralPaneView(NSView *_legacy_view,
                                   NSSwitch *_Nullable _folder_handler_switch,
                                   NSSwitch *_Nullable _file_viewer_switch)
{
    return NCModernizeGeneralPaneView(_legacy_view, _folder_handler_switch, _file_viewer_switch, nil);
}

NSView *NCModernizeGeneralPaneView(NSView *_legacy_view,
                                   NSSwitch *_Nullable _folder_handler_switch,
                                   NSSwitch *_Nullable _file_viewer_switch,
                                   NSSwitch *_Nullable _launch_app_bundles_switch)
{
    NCSettingsFormView *const form = [[NCSettingsFormView alloc] initWithInitialWidth:g_DefaultFormWidth];

    // Applications
    if( _launch_app_bundles_switch != nil ) {
        NCSettingsCard *const applications = [[NCSettingsCard alloc] initWithFrame:NSZeroRect];
        AddControlRow(applications,
                      _launch_app_bundles_switch,
                      NSLocalizedStringFromTable(@"Open .app bundles on Enter", @"Preferences", ""),
                      NSLocalizedStringFromTable(
                          @"Launch native .app bundles when pressing Enter or double-clicking. When off, Enter opens "
                          @"the bundle as a folder.",
                          @"Preferences",
                          ""));
        [form
            addSectionWithTitle:NSLocalizedStringFromTable(@"Applications", @"Preferences", "General settings section")
                           card:applications
                         footer:nil];
    }

    // Archives
    NCSettingsCard *const archives = [[NCSettingsCard alloc] initWithFrame:NSZeroRect];
    AddSwitchRow(
        archives,
        nc::objc_cast<NSButton>(
            NCSettingsFindControlByBinding(_legacy_view, NSValueBinding, @"updateArchivesOnFileChanges")),
        NSLocalizedStringFromTable(@"Save changes to files opened from archives", @"Preferences", ""),
        NSLocalizedStringFromTable(
            @"Automatically repack modified files back into their archive after editing.", @"Preferences", ""));
    AddSwitchRow(
        archives,
        nc::objc_cast<NSButton>(NCSettingsFindControlByBinding(_legacy_view, NSValueBinding, @"allowArchiveEditing")),
        NSLocalizedStringFromTable(@"Allow editing archive contents", @"Preferences", ""),
        NSLocalizedStringFromTable(
            @"Experimental: add, rename, or delete entries inside archives.", @"Preferences", ""));
    [form addSectionWithTitle:NSLocalizedStringFromTable(@"Archives", @"Preferences", "General settings section")
                         card:archives
                       footer:nil];

    // Integration
    NCSettingsCard *const integration = [[NCSettingsCard alloc] initWithFrame:NSZeroRect];
    if( _folder_handler_switch != nil ) {
        AddControlRow(
            integration,
            _folder_handler_switch,
            NSLocalizedStringFromTable(@"Open folders in Das Commander", @"Preferences", ""),
            NSLocalizedStringFromTable(@"Makes Das Commander the default app for folders, so folders opened from "
                                       @"other apps open here instead of in Finder. macOS may apply the change only "
                                       @"after you log out and back in.",
                                       @"Preferences",
                                       ""));
    }
    if( _file_viewer_switch != nil ) {
        AddControlRow(integration,
                      _file_viewer_switch,
                      NSLocalizedStringFromTable(@"Handle “Show in Finder” from other apps", @"Preferences", ""),
                      NSLocalizedStringFromTable(@"Sets the macOS file viewer (NSFileViewer) to Das Commander, so "
                                                 @"other apps reveal files here. Apps that are already running may "
                                                 @"need to be restarted.",
                                                 @"Preferences",
                                                 ""));
    }
    if( NSControl *const reveal =
            NCSettingsFindControlByBinding(_legacy_view, NSSelectedTagBinding, @"externalRevealTarget") ) {
        AddControlRow(
            integration,
            reveal,
            NSLocalizedStringFromTable(@"Reveal from other apps in", @"Preferences", ""),
            NSLocalizedStringFromTable(@"Where files revealed from Finder or other apps open.", @"Preferences", ""));
    }
    NSString *const integration_footer =
        _folder_handler_switch != nil || _file_viewer_switch != nil
            ? NSLocalizedStringFromTable(@"These switches change macOS settings for your user account and are off by "
                                         @"default. Turning one off puts back the previous setting.",
                                         @"Preferences",
                                         "")
            : nil;
    [form addSectionWithTitle:NSLocalizedStringFromTable(
                                  @"System Integration", @"Preferences", "General settings section")
                         card:integration
                       footer:integration_footer];

    // Data & Reset
    NCSettingsCard *const data_card = [[NCSettingsCard alloc] initWithFrame:NSZeroRect];
    if( NSButton *const import_btn =
            NCSettingsFindButtonByAction(_legacy_view, NSSelectorFromString(@"ImportUpstreamSettings:")) ) {
        AddControlRow(data_card,
                      import_btn,
                      NSLocalizedStringFromTable(@"Import Settings", @"Preferences", ""),
                      NSLocalizedStringFromTable(
                          @"Import configuration from the original Nimble Commander app.", @"Preferences", ""));
    }
    if( NSButton *const access_btn =
            NCSettingsFindButtonByAction(_legacy_view, NSSelectorFromString(@"OnFSAccessReset:")) ) {
        AddControlRow(data_card,
                      access_btn,
                      NSLocalizedStringFromTable(@"Granted filesystem access", @"Preferences", ""),
                      NSLocalizedStringFromTable(@"Revoke sandboxed folder access bookmarks.", @"Preferences", ""));
    }
    if( NSButton *const defaults_btn =
            NCSettingsFindButtonByAction(_legacy_view, NSSelectorFromString(@"ResetToDefaults:")) ) {
        AddControlRow(
            data_card,
            defaults_btn,
            NSLocalizedStringFromTable(@"Reset all settings", @"Preferences", ""),
            NSLocalizedStringFromTable(@"Restore every preference to its default value.", @"Preferences", ""));
    }
    [form addSectionWithTitle:NSLocalizedStringFromTable(@"Data & Reset", @"Preferences", "General settings section")
                         card:data_card
                       footer:nil];

    [form settingsLayoutForWidth:g_DefaultFormWidth minimumHeight:0.];
    return form;
}

NSView *NCModernizeViewerPaneView(NSView *_legacy_view,
                                  NSPopUpButton *_default_encoding,
                                  NSSwitch *_prepare_ql_switch,
                                  NSPopUpButton *_kept_ql_popup,
                                  NSSwitch *_low_power_ql_switch,
                                  NSSwitch *_low_priority_loading_switch)
{
    NCSettingsFormView *const form = [[NCSettingsFormView alloc] initWithInitialWidth:g_DefaultFormWidth];

    // 1. Display
    NCSettingsCard *const display = [[NCSettingsCard alloc] initWithFrame:NSZeroRect];
    if( NSControl *const presentation =
            NCSettingsFindControlByBinding(_legacy_view, NSSelectedTagBinding, @"viewerPresentation") ) {
        AddControlRow(display,
                      presentation,
                      NSLocalizedStringFromTable(@"Show Viewer in", @"Preferences", ""),
                      NSLocalizedStringFromTable(@"Choose where Space and F3 display files.", @"Preferences", ""));
    }
    AddSwitchRow(
        display,
        nc::objc_cast<NSButton>(NCSettingsFindControlByBinding(_legacy_view, NSValueBinding, @"automaticRefresh")),
        NSLocalizedStringFromTable(@"Reload automatically", @"Preferences", ""),
        NSLocalizedStringFromTable(@"Refresh open files when they change on disk.", @"Preferences", ""));
    AddSwitchRow(
        display,
        nc::objc_cast<NSButton>(NCSettingsFindControlByBinding(_legacy_view, NSValueBinding, @"enableHighlighting")),
        NSLocalizedStringFromTable(@"Enable syntax highlighting", @"Preferences", ""),
        NSLocalizedStringFromTable(@"Highlight source code in Text mode.", @"Preferences", ""));
    if( _low_priority_loading_switch ) {
        [display addRow:[NCSettingsRow
                            rowWithTitle:NSLocalizedString(@"Load previews at low priority", "Viewer setting")
                                subtitle:NSLocalizedString(@"Leaves more of the Mac to other apps, but previews can "
                                                           @"take many seconds to appear while it is busy.",
                                                           "Viewer setting note")
                            trailingView:_low_priority_loading_switch]];
    }
    [form addSectionWithTitle:NSLocalizedStringFromTable(@"Display", @"Preferences", "Viewer settings section")
                         card:display
                       footer:nil];

    // 2. Text & Encoding
    NCSettingsCard *const encoding_card = [[NCSettingsCard alloc] initWithFrame:NSZeroRect];
    if( _default_encoding ) {
        NCSettingsDetach(_default_encoding);
        PinWidth(_default_encoding, 210.);
        [encoding_card
            addRow:[NCSettingsRow rowWithTitle:NSLocalizedStringFromTable(@"Default encoding", @"Preferences", "")
                                      subtitle:nil
                                  trailingView:_default_encoding]];
    }
    AddSwitchRow(
        encoding_card,
        nc::objc_cast<NSButton>(NCSettingsFindControlByBinding(_legacy_view, NSValueBinding, @"autoDetectEncoding")),
        NSLocalizedStringFromTable(@"Auto-detect encoding", @"Preferences", ""));
    AddSwitchRow(
        encoding_card,
        nc::objc_cast<NSButton>(
            NCSettingsFindControlByBinding(_legacy_view, NSValueBinding, @"respectComAppleTextEncoding")),
        NSLocalizedStringFromTable(@"Check com.apple.TextEncoding", @"Preferences", ""),
        NSLocalizedStringFromTable(@"Respect macOS extended attribute encoding metadata.", @"Preferences", ""));
    if( NSControl *const window_size =
            NCSettingsFindControlByBinding(_legacy_view, NSSelectedIndexBinding, @"fileWindowSize") ) {
        AddControlRow(encoding_card,
                      window_size,
                      NSLocalizedStringFromTable(@"File window size", @"Preferences", ""),
                      NSLocalizedStringFromTable(@"Chunk size loaded at once for large files.", @"Preferences", ""));
    }
    [form addSectionWithTitle:NSLocalizedStringFromTable(@"Text & Encoding", @"Preferences", "Viewer settings section")
                         card:encoding_card
                       footer:nil];

    // 3. File History
    NCSettingsCard *const history = [[NCSettingsCard alloc] initWithFrame:NSZeroRect];
    AddSwitchRow(
        history,
        nc::objc_cast<NSButton>(NCSettingsFindControlByBinding(_legacy_view, NSValueBinding, @"saveFilePosition")),
        NSLocalizedStringFromTable(@"Save position", @"Preferences", ""));
    AddSwitchRow(history,
                 nc::objc_cast<NSButton>(NCSettingsFindControlByBinding(_legacy_view, NSValueBinding, @"saveFileMode")),
                 NSLocalizedStringFromTable(@"Save view mode for Automatic files", @"Preferences", ""));
    AddSwitchRow(
        history,
        nc::objc_cast<NSButton>(NCSettingsFindControlByBinding(_legacy_view, NSValueBinding, @"saveFileEncoding")),
        NSLocalizedStringFromTable(@"Save encoding", @"Preferences", ""));
    AddSwitchRow(
        history,
        nc::objc_cast<NSButton>(NCSettingsFindControlByBinding(_legacy_view, NSValueBinding, @"saveFileWrapping")),
        NSLocalizedStringFromTable(@"Save wrapping", @"Preferences", ""));
    AddSwitchRow(
        history,
        nc::objc_cast<NSButton>(NCSettingsFindControlByBinding(_legacy_view, NSValueBinding, @"saveFileSelection")),
        NSLocalizedStringFromTable(@"Save selection", @"Preferences", ""));
    AddSwitchRow(
        history,
        nc::objc_cast<NSButton>(NCSettingsFindControlByBinding(_legacy_view, NSValueBinding, @"saveFileLanguage")),
        NSLocalizedStringFromTable(@"Save language", @"Preferences", ""));
    if( NSButton *const clear_btn =
            NCSettingsFindButtonByAction(_legacy_view, NSSelectorFromString(@"ClearHistory:")) ) {
        AddControlRow(
            history,
            clear_btn,
            NSLocalizedStringFromTable(@"Saved file history", @"Preferences", ""),
            NSLocalizedStringFromTable(@"Erase stored positions, encodings, and selections.", @"Preferences", ""));
    }
    [form addSectionWithTitle:NSLocalizedStringFromTable(@"File History", @"Preferences", "Viewer settings section")
                         card:history
                       footer:nil];

    // 4. Quick Look Caching (folded from UltraViewer)
    NCSettingsCard *const ql_card = [[NCSettingsCard alloc] initWithFrame:NSZeroRect];
    if( _prepare_ql_switch ) {
        [ql_card
            addRow:[NCSettingsRow
                       rowWithTitle:NSLocalizedString(@"Prepare slow Quick Look previews in the background",
                                                      "Viewer setting")
                           subtitle:NSLocalizedString(@"Starts loading EPUB, Office, and 20 MB+ PDF previews while "
                                                      @"the cursor rests on a file. Books start loading at most every "
                                                      @"10 seconds.",
                                                      "Viewer Quick Look caching note")
                       trailingView:_prepare_ql_switch]];
    }
    if( _kept_ql_popup ) {
        NCSettingsDetach(_kept_ql_popup);
        [ql_card addRow:[NCSettingsRow rowWithTitle:NSLocalizedString(@"Keep recent previews ready", "Viewer setting")
                                           subtitle:NSLocalizedString(
                                                        @"A kept book or large document can use 50–600 MB of memory. "
                                                        @"Dropped after 5 minutes unused, on change/eject, or under "
                                                        @"memory pressure.",
                                                        "Viewer Quick Look caching note")
                                       trailingView:_kept_ql_popup]];
    }
    if( _low_power_ql_switch ) {
        [ql_card
            addRow:[NCSettingsRow rowWithTitle:NSLocalizedString(@"Also in Low Power Mode", "Viewer setting")
                                      subtitle:NSLocalizedString(
                                                   @"Otherwise nothing is prepared or kept while Low Power Mode is on.",
                                                   "Viewer Quick Look caching note")
                                  trailingView:_low_power_ql_switch]];
    }
    [form addSectionWithTitle:NSLocalizedString(@"Quick Look Caching", "Viewer settings section title")
                         card:ql_card
                       footer:nil];

    [form settingsLayoutForWidth:g_DefaultFormWidth minimumHeight:0.];
    return form;
}

NSView *NCModernizeTerminalPaneView(NSView *_legacy_view)
{
    NCSettingsFormView *const form = [[NCSettingsFormView alloc] initWithInitialWidth:g_DefaultFormWidth];

    // 1. Shell
    NCSettingsCard *const shell_card = [[NCSettingsCard alloc] initWithFrame:NSZeroRect];
    if( NSControl *const shell_matrix =
            NCSettingsFindControlByBinding(_legacy_view, NSSelectedTagBinding, @"useDefaultLoginShell") ) {
        AddControlRow(shell_card,
                      shell_matrix,
                      NSLocalizedStringFromTable(@"Open shell with", @"Preferences", ""),
                      NSLocalizedStringFromTable(@"Supported shells: bash, zsh, and [t]csh.", @"Preferences", ""));
    }
    if( NSControl *const custom_shell =
            NCSettingsFindControlByBinding(_legacy_view, NSValueBinding, @"customShellPath") ) {
        NCSettingsDetach(custom_shell);
        PinWidth(custom_shell, 240.);
        [shell_card
            addRow:[NCSettingsRow rowWithTitle:NSLocalizedStringFromTable(@"Custom shell path", @"Preferences", "")
                                      subtitle:nil
                                  trailingView:custom_shell]];
    }
    [form addSectionWithTitle:NSLocalizedStringFromTable(@"Shell", @"Preferences", "Terminal settings section")
                         card:shell_card
                       footer:nil];

    // 2. Appearance & Behaviour
    NCSettingsCard *const appearance = [[NCSettingsCard alloc] initWithFrame:NSZeroRect];
    if( NSControl *const cursor_matrix =
            NCSettingsFindControlByBinding(_legacy_view, NSSelectedIndexBinding, @"cursorMode") ) {
        AddControlRow(appearance, cursor_matrix, NSLocalizedStringFromTable(@"Cursor style", @"Preferences", ""));
    }
    AddSwitchRow(
        appearance,
        nc::objc_cast<NSButton>(NCSettingsFindControlByBinding(_legacy_view, NSValueBinding, @"hideVerticalScrollbar")),
        NSLocalizedStringFromTable(@"Hide scrollbar", @"Preferences", ""));
    AddSwitchRow(appearance,
                 nc::objc_cast<NSButton>(
                     NCSettingsFindControlByBinding(_legacy_view, NSValueBinding, @"oppositePanelFollowsFolder")),
                 NSLocalizedStringFromTable(@"Opposite-panel terminal follows panel folder", @"Preferences", ""));
    if( NSControl *const backend_popup =
            NCSettingsFindControlByAction(_legacy_view, NSSelectorFromString(@"onSelectTerminalBackend:")) ) {
        AddControlRow(appearance,
                      backend_popup,
                      NSLocalizedStringFromTable(@"Terminal backend", @"Preferences", ""),
                      NSLocalizedStringFromTable(@"Applies to new windows and terminal sessions.", @"Preferences", ""));
    }
    [form addSectionWithTitle:NSLocalizedStringFromTable(
                                  @"Appearance & Behaviour", @"Preferences", "Terminal settings section")
                         card:appearance
                       footer:nil];

    [form settingsLayoutForWidth:g_DefaultFormWidth minimumHeight:0.];
    return form;
}

NSView *NCModernizePanelsBehaviourPaneView(NSView *_legacy_view)
{
    // Locate the unbound, actionless notifications checkbox before AddSwitchRow unbinds other checkboxes.
    NSButton *const show_active = NCSettingsFindUnboundActionlessCheckbox(_legacy_view);

    NCSettingsFormView *const form = [[NCSettingsFormView alloc] initWithInitialWidth:g_DefaultFormWidth];

    // 1. Startup
    NCSettingsCard *const startup = [[NCSettingsCard alloc] initWithFrame:NSZeroRect];
    AddSwitchRow(startup,
                 nc::objc_cast<NSButton>(
                     NCSettingsFindControlByBinding(_legacy_view, NSValueBinding, @"restoreLastWindowState")),
                 NSLocalizedStringFromTable(@"Restore last state", @"Preferences", ""),
                 NSLocalizedStringFromTable(@"Reopen panels and tabs from the previous session.", @"Preferences", ""));
    if( NSControl *const left_path =
            NCSettingsFindControlByBinding(_legacy_view, NSValueBinding, @"initialLeftPanelPath") ) {
        NCSettingsDetach(left_path);
        PinWidth(left_path, 220.);
        [startup addRow:[NCSettingsRow
                            rowWithTitle:NSLocalizedStringFromTable(@"Default left panel path", @"Preferences", "")
                                subtitle:nil
                            trailingView:left_path]];
    }
    if( NSControl *const right_path =
            NCSettingsFindControlByBinding(_legacy_view, NSValueBinding, @"initialRightPanelPath") ) {
        NCSettingsDetach(right_path);
        PinWidth(right_path, 220.);
        [startup addRow:[NCSettingsRow
                            rowWithTitle:NSLocalizedStringFromTable(@"Default right panel path", @"Preferences", "")
                                subtitle:nil
                            trailingView:right_path]];
    }
    [form addSectionWithTitle:NSLocalizedStringFromTable(@"Startup", @"Preferences", "Panels Behaviour section")
                         card:startup
                       footer:nil];

    // 2. File Operations
    NCSettingsCard *const ops = [[NCSettingsCard alloc] initWithFrame:NSZeroRect];
    if( NSControl *const verify =
            NCSettingsFindControlByBinding(_legacy_view, NSSelectedTagBinding, @"defaultChecksumVerification") ) {
        AddControlRow(ops, verify, NSLocalizedStringFromTable(@"Verify copied files", @"Preferences", ""));
    }
    if( NSControl *const concurrency =
            NCSettingsFindControlByBinding(_legacy_view, NSSelectedTagBinding, @"concurrencyPerWindow") ) {
        NCSettingsDetach(concurrency);
        NSButton *const choose_ops =
            NCSettingsFindButtonByAction(_legacy_view, NSSelectorFromString(@"onChooseOperationsConcurrency:"));
        if( choose_ops ) {
            NCSettingsDetach(choose_ops);
            [ops addRow:[NCSettingsRow rowWithTitle:NSLocalizedStringFromTable(
                                                        @"Simultaneous operations per window", @"Preferences", "")
                                           subtitle:nil
                                       trailingView:NCSettingsTrailingCluster(@[concurrency, choose_ops], 8.)]];
        }
        else {
            [ops addRow:[NCSettingsRow rowWithTitle:NSLocalizedStringFromTable(
                                                        @"Simultaneous operations per window", @"Preferences", "")
                                           subtitle:nil
                                       trailingView:concurrency]];
        }
    }
    AddSwitchRow(ops,
                 nc::objc_cast<NSButton>(
                     NCSettingsFindControlByBinding(_legacy_view, NSValueBinding, @"deselectItemsAfterFileOperations")),
                 NSLocalizedStringFromTable(@"Deselect items after file operations", @"Preferences", ""));
    [form addSectionWithTitle:NSLocalizedStringFromTable(@"File Operations", @"Preferences", "Panels Behaviour section")
                         card:ops
                       footer:nil];

    // 3. Interaction
    NCSettingsCard *const interaction = [[NCSettingsCard alloc] initWithFrame:NSZeroRect];
    AddSwitchRow(interaction,
                 nc::objc_cast<NSButton>(NCSettingsFindControlByBinding(
                     _legacy_view, NSValueBinding, @"ignoreDirectoriesOnSelectionWithMask")),
                 NSLocalizedStringFromTable(@"Ignore directories when selecting by mask", @"Preferences", ""));
    AddSwitchRow(interaction,
                 nc::objc_cast<NSButton>(
                     NCSettingsFindControlByBinding(_legacy_view, NSValueBinding, @"allowDraggingIntoFolders")),
                 NSLocalizedStringFromTable(@"Allow dragging and dropping into folders", @"Preferences", ""));
    AddSwitchRow(interaction,
                 nc::objc_cast<NSButton>(
                     NCSettingsFindControlByBinding(_legacy_view, NSValueBinding, @"routeKeyboardInputIntoTerminal")),
                 NSLocalizedStringFromTable(@"Redirect keyboard input to the overlapped terminal", @"Preferences", ""));
    [form addSectionWithTitle:NSLocalizedStringFromTable(@"Interaction", @"Preferences", "Panels Behaviour section")
                         card:interaction
                       footer:nil];

    // 4. Notifications
    NCSettingsCard *const notifications = [[NCSettingsCard alloc] initWithFrame:NSZeroRect];
    if( show_active ) {
        AddSwitchRow(
            notifications,
            show_active,
            NSLocalizedStringFromTable(@"Show notifications when Das Commander is active", @"Preferences", ""));
    }
    if( NSControl *const min_time =
            NCSettingsFindControlByBinding(_legacy_view, NSSelectedTagBinding, @"minElapsedOperationTime") ) {
        AddControlRow(
            notifications, min_time, NSLocalizedStringFromTable(@"Minimum operation time", @"Preferences", ""));
    }
    [form addSectionWithTitle:NSLocalizedStringFromTable(@"Notifications", @"Preferences", "Panels Behaviour section")
                         card:notifications
                       footer:nil];

    [form settingsLayoutForWidth:g_DefaultFormWidth minimumHeight:0.];
    return form;
}

NSView *NCModernizePanelsPresentationPaneView(NSView *_legacy_view)
{
    NCSettingsFormView *const form = [[NCSettingsFormView alloc] initWithInitialWidth:g_DefaultFormWidth];

    // 1. Directory Listing
    NCSettingsCard *const listing = [[NCSettingsCard alloc] initWithFrame:NSZeroRect];
    if( NSControl *const trim =
            NCSettingsFindControlByBinding(_legacy_view, NSSelectedTagBinding, @"filenamesTrimmingMode") ) {
        AddControlRow(listing, trim, NSLocalizedStringFromTable(@"Trim filenames at", @"Preferences", ""));
    }
    AddSwitchRow(listing,
                 nc::objc_cast<NSButton>(
                     NCSettingsFindControlByBinding(_legacy_view, NSValueBinding, @"showLocalizedFilenames")),
                 NSLocalizedStringFromTable(@"Show localized filenames", @"Preferences", ""));
    AddSwitchRow(
        listing,
        nc::objc_cast<NSButton>(NCSettingsFindControlByBinding(_legacy_view, NSValueBinding, @"showDotDotEntry")),
        NSLocalizedStringFromTable(@"Show “..” entry in directory listing", @"Preferences", ""));
    AddSwitchRow(
        listing,
        nc::objc_cast<NSButton>(NCSettingsFindControlByBinding(_legacy_view, NSValueBinding, @"expandableFolders")),
        NSLocalizedStringFromTable(@"Expandable folders in List layouts", @"Preferences", ""));
    [form addSectionWithTitle:NSLocalizedStringFromTable(
                                  @"Directory Listing", @"Preferences", "Panels Presentation section")
                         card:listing
                       footer:nil];

    // 2. Sizes
    NCSettingsCard *const sizes = [[NCSettingsCard alloc] initWithFrame:NSZeroRect];
    if( NSControl *const file_size =
            NCSettingsFindControlByBinding(_legacy_view, NSSelectedTagBinding, @"fileSizeFormat") ) {
        AddControlRow(sizes, file_size, NSLocalizedStringFromTable(@"File size format", @"Preferences", ""));
    }
    if( NSControl *const sel_size =
            NCSettingsFindControlByBinding(_legacy_view, NSSelectedTagBinding, @"selectionSizeFormat") ) {
        AddControlRow(sizes, sel_size, NSLocalizedStringFromTable(@"Selection size format", @"Preferences", ""));
    }
    [form addSectionWithTitle:NSLocalizedStringFromTable(@"Sizes", @"Preferences", "Panels Presentation section")
                         card:sizes
                       footer:nil];

    // 3. Quick Look
    NCSettingsCard *const quick_look = [[NCSettingsCard alloc] initWithFrame:NSZeroRect];
    if( NSControl *const ql_mode =
            NCSettingsFindControlByBinding(_legacy_view, NSSelectedTagBinding, @"showQuickLookAsFloatingPanel") ) {
        AddControlRow(quick_look, ql_mode, NSLocalizedStringFromTable(@"Show Quick Look as", @"Preferences", ""));
    }
    [form addSectionWithTitle:NSLocalizedStringFromTable(@"Quick Look", @"Preferences", "Panels Presentation section")
                         card:quick_look
                       footer:nil];

    // 4. Folder Change Menu
    NCSettingsCard *const menu_card = [[NCSettingsCard alloc] initWithFrame:NSZeroRect];
    AddSwitchRow(menu_card,
                 nc::objc_cast<NSButton>(NCSettingsFindControlByBinding(
                     _legacy_view, NSValueBinding, @"appendOtherWindowsPathsToGoToMenu")),
                 NSLocalizedStringFromTable(@"Show other windows’ paths", @"Preferences", ""));
    AddSwitchRow(menu_card,
                 nc::objc_cast<NSButton>(
                     NCSettingsFindControlByBinding(_legacy_view, NSValueBinding, @"showNetworkConnectionsInGoToMenu")),
                 NSLocalizedStringFromTable(@"Show network connections", @"Preferences", ""));
    if( NSControl *const max_net =
            NCSettingsFindControlByBinding(_legacy_view, NSValueBinding, @"maximumNetworkConnectionsInGoToMenu") ) {
        NCSettingsDetach(max_net);
        PinWidth(max_net, 64.);
        [menu_card addRow:[NCSettingsRow rowWithTitle:NSLocalizedStringFromTable(
                                                          @"Maximum network connections", @"Preferences", "")
                                             subtitle:nil
                                         trailingView:max_net]];
    }
    [form addSectionWithTitle:NSLocalizedStringFromTable(
                                  @"Folder Change Menu", @"Preferences", "Panels Presentation section")
                         card:menu_card
                       footer:nil];

    [form settingsLayoutForWidth:g_DefaultFormWidth minimumHeight:0.];
    return form;
}

NSView *NCModernizePanelsQuickSearchPaneView(NSView *_legacy_view)
{
    NCSettingsFormView *const form = [[NCSettingsFormView alloc] initWithInitialWidth:g_DefaultFormWidth];

    NCSettingsCard *const card = [[NCSettingsCard alloc] initWithFrame:NSZeroRect];
    AddSwitchRow(card,
                 nc::objc_cast<NSButton>(
                     NCSettingsFindControlByBinding(_legacy_view, NSValueBinding, @"quickSearch.typingView")),
                 NSLocalizedStringFromTable(@"Display the query", @"Preferences", ""),
                 NSLocalizedStringFromTable(
                     @"Show the active quick-search query bar at the bottom of the panel.", @"Preferences", ""));
    if( NSControl *const key_mod =
            NCSettingsFindControlByBinding(_legacy_view, NSSelectedIndexBinding, @"quickSearch.keyOption") ) {
        AddControlRow(card, key_mod, NSLocalizedStringFromTable(@"Key modifier", @"Preferences", ""));
    }
    if( NSControl *const where =
            NCSettingsFindControlByBinding(_legacy_view, NSSelectedTagBinding, @"quickSearch.whereToFind") ) {
        AddControlRow(card, where, NSLocalizedStringFromTable(@"Where to search", @"Preferences", ""));
    }
    if( NSControl *const soft =
            NCSettingsFindControlByBinding(_legacy_view, NSSelectedTagBinding, @"quickSearch.softFiltering") ) {
        AddControlRow(card, soft, NSLocalizedStringFromTable(@"When searching", @"Preferences", ""));
    }
    if( NSControl *const ignore =
            NCSettingsFindControlByBinding(_legacy_view, NSValueBinding, @"quickSearch.ignoreCharacters") ) {
        NCSettingsDetach(ignore);
        PinWidth(ignore, 180.);
        [card addRow:[NCSettingsRow rowWithTitle:NSLocalizedStringFromTable(@"Ignore characters", @"Preferences", "")
                                        subtitle:nil
                                    trailingView:ignore]];
    }
    [form addSectionWithTitle:NSLocalizedStringFromTable(@"Quick Search", @"Preferences", "Panels Quick Search section")
                         card:card
                       footer:nil];

    [form settingsLayoutForWidth:g_DefaultFormWidth minimumHeight:0.];
    return form;
}

NSView *NCModernizePanelsTagsPaneView(NSView *_legacy_view)
{
    NCSettingsFormView *const form = [[NCSettingsFormView alloc] initWithInitialWidth:g_DefaultFormWidth];

    NCSettingsCard *const enable_card = [[NCSettingsCard alloc] initWithFrame:NSZeroRect];
    AddSwitchRow(
        enable_card,
        nc::objc_cast<NSButton>(NCSettingsFindControlByBinding(_legacy_view, NSValueBinding, @"FinderTags.enable")),
        NSLocalizedStringFromTable(@"Enable Finder tags", @"Preferences", ""),
        NSLocalizedStringFromTable(@"Display and assign macOS Finder tags in file panels.", @"Preferences", ""));
    [form addSectionWithTitle:NSLocalizedStringFromTable(@"Finder Tags", @"Preferences", "Panels Tags section")
                         card:enable_card
                       footer:nil];

    NSScrollView *const scroll = nc::objc_cast<NSScrollView>(FindFirstOfClass(_legacy_view, NSScrollView.class));
    NSSegmentedControl *const seg =
        nc::objc_cast<NSSegmentedControl>(FindFirstOfClass(_legacy_view, NSSegmentedControl.class));
    if( scroll ) {
        NCSettingsDetach(scroll);
        scroll.borderType = NSNoBorder;
        scroll.drawsBackground = false;
        NSLayoutConstraint *const height_pin = [scroll.heightAnchor constraintEqualToConstant:220.];
        height_pin.active = true;

        NCSettingsCard *const list_card = [[NCSettingsCard alloc] initWithFrame:NSZeroRect];
        [list_card addRow:scroll];
        if( seg ) {
            NCSettingsDetach(seg);
            NSView *const bar = [[NSView alloc] initWithFrame:NSZeroRect];
            bar.translatesAutoresizingMaskIntoConstraints = false;
            [bar addSubview:seg];
            [NSLayoutConstraint activateConstraints:@[
                [bar.heightAnchor constraintEqualToConstant:34.],
                [seg.leadingAnchor constraintEqualToAnchor:bar.leadingAnchor constant:10.],
                [seg.centerYAnchor constraintEqualToAnchor:bar.centerYAnchor],
            ]];
            [list_card addRow:bar];
        }
        [form addSectionWithTitle:NSLocalizedStringFromTable(@"Tag Colours", @"Preferences", "Panels Tags list section")
                             card:list_card
                           footer:nil];
        [form setFlexibleHeightConstraint:height_pin minimumHeight:180.];
    }

    [form settingsLayoutForWidth:g_DefaultFormWidth minimumHeight:0.];
    return form;
}

NSButton *NCSettingsAddMasterDetailFooterButton(NSView *_legacy_view,
                                                NSView *_detail,
                                                NSView *_row_anchor,
                                                NSString *_title,
                                                id _Nullable _target,
                                                SEL _action)
{
    // The button row takes the space below the detail view, so release its bottom from the pane's edge.
    NSMutableArray<NSLayoutConstraint *> *const bottom_pins = [NSMutableArray array];
    for( NSLayoutConstraint *constraint in _legacy_view.constraints ) {
        const bool links_detail_and_pane = (constraint.firstItem == _detail && constraint.secondItem == _legacy_view) ||
                                           (constraint.firstItem == _legacy_view && constraint.secondItem == _detail);
        if( links_detail_and_pane && constraint.firstAttribute == NSLayoutAttributeBottom &&
            constraint.secondAttribute == NSLayoutAttributeBottom )
            [bottom_pins addObject:constraint];
    }
    [NSLayoutConstraint deactivateConstraints:bottom_pins];

    NSButton *const button = [NSButton buttonWithTitle:_title target:_target action:_action];
    button.translatesAutoresizingMaskIntoConstraints = false;
    [_legacy_view addSubview:button];

    // End the detail view where the list above _row_anchor ends (1pt above it, as in the XIBs), unless a
    // button taller than _row_anchor needs the room.
    NSLayoutConstraint *const aligned = [_detail.bottomAnchor constraintEqualToAnchor:_row_anchor.topAnchor
                                                                             constant:-1.];
    aligned.priority = NSLayoutPriorityDefaultHigh;
    [NSLayoutConstraint activateConstraints:@[
        [button.trailingAnchor constraintEqualToAnchor:_detail.trailingAnchor],
        [button.centerYAnchor constraintEqualToAnchor:_row_anchor.centerYAnchor],
        [button.leadingAnchor constraintGreaterThanOrEqualToAnchor:_row_anchor.trailingAnchor constant:8.],
        [_detail.bottomAnchor constraintLessThanOrEqualToAnchor:button.topAnchor constant:-1.],
        aligned,
    ]];
    return button;
}

NSView *NCModernizeMasterDetailPaneView(NSView *_legacy_view, CGFloat _min_width, CGFloat _min_height)
{
    return [[NCSettingsResponsiveContainerView alloc] initWithContentView:_legacy_view
                                                             minimumWidth:_min_width
                                                            minimumHeight:_min_height
                                                                   insets:NSEdgeInsetsMake(8., 8., 8., 8.)];
}
