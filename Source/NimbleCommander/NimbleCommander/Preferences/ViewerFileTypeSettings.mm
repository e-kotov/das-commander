// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "ViewerFileTypeSettings.h"
#include <Config/Config.h>
#include <Viewer/FileTypeMode.h>
#include <Viewer/Localizable.h>
#include <algorithm>
#include <utility>

void ShowViewerFileTypeSettings(NSWindow *_window, nc::config::Config &_config)
{
    using namespace nc::viewer;
    if( !_window || _window.attachedSheet )
        return;

    const auto make_mode_popup = [](NSString *_off_title, int _selected) {
        const auto popup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:false];
        [popup addItemWithTitle:_off_title];
        popup.lastItem.tag = AutomaticFileTypeMode;
        [popup addItemWithTitle:localizable::FooterModeTextTitle()];
        popup.lastItem.tag = std::to_underlying(ViewMode::Text);
        [popup addItemWithTitle:localizable::FooterModeHexTitle()];
        popup.lastItem.tag = std::to_underlying(ViewMode::Hex);
        [popup addItemWithTitle:localizable::FooterModePreviewTitle()];
        popup.lastItem.tag = std::to_underlying(ViewMode::Preview);
        [popup selectItemWithTag:_selected];
        return popup;
    };

    const auto forced = ForcedViewerMode(_config);
    NSPopUpButton *const force_popup = make_mode_popup(NSLocalizedString(@"By file type", "Viewer forced mode is off"),
                                                       forced ? std::to_underlying(*forced) : AutomaticFileTypeMode);
    NSGridView *const force_grid = [NSGridView gridViewWithViews:@[
        @[[NSTextField labelWithString:NSLocalizedString(@"Open all files as", "Viewer setting")], force_popup]
    ]];
    force_grid.columnSpacing = 18;

    NSArray<NSString *> *const names = @[
        NSLocalizedString(@"Plain text and source code", "Viewer file type group"),
        NSLocalizedString(@"PDFs and images", "Viewer file type group"),
        NSLocalizedString(@"Documents and media", "Viewer file type group"),
        NSLocalizedString(@"Other files", "Viewer file type group")
    ];
    auto *const popups = [NSMutableArray<NSPopUpButton *> arrayWithCapacity:names.count];
    auto *const rows = [NSMutableArray<NSArray<NSView *> *> arrayWithCapacity:names.count];
    for( NSUInteger index = 0; index < names.count; ++index ) {
        const auto popup = make_mode_popup(NSLocalizedString(@"Automatic", "Viewer file type mode"),
                                           FileTypeDefaultMode(_config, static_cast<FileTypeGroup>(index)));
        [popups addObject:popup];
        [rows addObject:@[[NSTextField labelWithString:names[index]], popup]];
    }

    NSGridView *const grid = [NSGridView gridViewWithViews:rows];
    grid.columnSpacing = 18;
    grid.rowSpacing = 8;
    [grid columnAtIndex:1].xPlacement = NSGridCellPlacementFill;

    NSButton *const remember =
        [NSButton checkboxWithTitle:NSLocalizedString(@"Remember mode changes by file type", "Viewer setting")
                             target:nil
                             action:nullptr];
    remember.state = _config.GetBool(RememberFileTypeModesKey) ? NSControlStateValueOn : NSControlStateValueOff;
    NSButton *const clear =
        [NSButton checkboxWithTitle:NSLocalizedString(@"Clear remembered file type choices on Save", "Viewer setting")
                             target:nil
                             action:nullptr];
    NSStackView *const controls = [NSStackView stackViewWithViews:@[force_grid, grid, remember, clear]];
    controls.orientation = NSUserInterfaceLayoutOrientationVertical;
    controls.alignment = NSLayoutAttributeLeading;
    controls.spacing = 12;
    controls.frame = NSMakeRect(0, 0, std::max<CGFloat>(370, controls.fittingSize.width), controls.fittingSize.height);

    NSAlert *const sheet = [NSAlert new];
    sheet.messageText = NSLocalizedString(@"Viewer File Type Defaults", "Viewer settings sheet");
    sheet.informativeText = NSLocalizedString(@"Open all files as Text, Hex or Preview to ignore the file type "
                                              @"settings below. Remembered choices take precedence over defaults. "
                                              @"Automatic uses a saved mode for the individual file or detects Text "
                                              @"or Hex.",
                                              "Viewer file type defaults help");
    sheet.accessoryView = controls;
    [sheet addButtonWithTitle:NSLocalizedString(@"Save", "")];
    [sheet addButtonWithTitle:NSLocalizedString(@"Cancel", "")];
    auto *const config = &_config;
    [sheet beginSheetModalForWindow:_window
                  completionHandler:^(NSModalResponse result) {
                    if( result != NSAlertFirstButtonReturn )
                        return;
                    config->Set(ForcedViewerModeKey, static_cast<int>(force_popup.selectedTag));
                    for( NSUInteger index = 0; index < popups.count; ++index )
                        config->Set(FileTypePresets[index].key, static_cast<int>(popups[index].selectedTag));
                    config->Set(RememberFileTypeModesKey, remember.state == NSControlStateValueOn);
                    if( clear.state == NSControlStateValueOn )
                        ClearRememberedFileTypeModes(*config);
                  }];
}
