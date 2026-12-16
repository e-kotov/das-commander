// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
// The switch handlers follow Nimble Commander-Fork (cfanmaoli) commit 01d64a154.
#include "SettingsSystemIntegration.h"
#include "../Core/SystemIntegration.h"

using nc::core::SystemIntegration;

namespace {

NSControlStateValue StateFor(bool _on)
{
    return _on ? NSControlStateValueOn : NSControlStateValueOff;
}

void ShowFailure(NSString *_title, NSString *_detail)
{
    NSAlert *const alert = [[NSAlert alloc] init];
    alert.alertStyle = NSAlertStyleWarning;
    alert.messageText = _title;
    alert.informativeText = _detail;
    [alert runModal];
}

} // namespace

@implementation NCSettingsSystemIntegration
@synthesize folderHandlerSwitch;
@synthesize fileViewerSwitch;

- (instancetype)init
{
    self = [super init];
    if( self ) {
        folderHandlerSwitch = [self makeSwitchWithAction:@selector(onToggleFolderHandler:)];
        fileViewerSwitch = [self makeSwitchWithAction:@selector(onToggleFileViewer:)];
        [self refresh];
    }
    return self;
}

- (NSSwitch *)makeSwitchWithAction:(SEL)_action
{
    NSSwitch *const sw = [[NSSwitch alloc] initWithFrame:NSZeroRect];
    sw.target = self;
    sw.action = _action;
    return sw;
}

- (void)refresh
{
    folderHandlerSwitch.state = StateFor(SystemIntegration::IsDefaultFolderHandler());
    fileViewerSwitch.state = StateFor(SystemIntegration::IsDefaultFileViewer());
}

- (void)onToggleFolderHandler:(NSSwitch *)_sender
{
    const bool turn_on = _sender.state == NSControlStateValueOn;
    if( !SystemIntegration::SetDefaultFolderHandler(turn_on) )
        ShowFailure(
            NSLocalizedStringFromTable(@"Could not change the default folder handler", @"Preferences", ""),
            NSLocalizedStringFromTable(
                @"Das Commander could not update the Launch Services folder handler setting.", @"Preferences", ""));
    [self refresh];
}

- (void)onToggleFileViewer:(NSSwitch *)_sender
{
    const bool turn_on = _sender.state == NSControlStateValueOn;
    if( !SystemIntegration::SetDefaultFileViewer(turn_on) )
        ShowFailure(NSLocalizedStringFromTable(@"Could not change the macOS file viewer", @"Preferences", ""),
                    NSLocalizedStringFromTable(
                        @"Das Commander could not update the NSFileViewer setting.", @"Preferences", ""));
    [self refresh];
}

@end
