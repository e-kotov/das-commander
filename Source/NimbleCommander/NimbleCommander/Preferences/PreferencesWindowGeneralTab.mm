// Copyright (C) 2013-2025 Michael Kazakov. Subject to GNU General Public License version 3.
#include "PreferencesWindowGeneralTab.h"
#include "SettingsModernPanes.h"
#include "SettingsSystemIntegration.h"
#include "../Bootstrap/Config.h"
#include "../States/FilePanels/Helpers/AppBundleBehavior.h"
#include "../Core/SandboxManager.h"
#include "../Core/UpstreamSettingsImport.h"
#include "../Bootstrap/AppDelegate.h"
#include <Base/dispatch_cpp.h>
#include <Base/debug.h>

using namespace std::literals;

@interface PreferencesWindowGeneralTab ()

@property(nonatomic) IBOutlet NSButton *FSAccessResetButton;
@property(nonatomic) IBOutlet NSTextField *FSAccessLabel;
@property(nonatomic) IBOutlet NSButton *ImportUpstreamButton;
@property(nonatomic) IBOutlet NSTextField *ImportUpstreamLabel;

@end

@implementation PreferencesWindowGeneralTab {
    NCSettingsSystemIntegration *m_SystemIntegration;
    NCAppBundleLaunchSwitch *m_AppBundleLaunchSwitch;
}
@synthesize FSAccessResetButton;
@synthesize FSAccessLabel;
@synthesize ImportUpstreamButton;
@synthesize ImportUpstreamLabel;

- (void)loadView
{
    [super loadView];
    self.ImportUpstreamLabel.stringValue =
        NSLocalizedStringFromTable(@"Import Settings:",
                                   @"Preferences",
                                   "Label for the row importing the settings of the original Nimble Commander app");
    self.ImportUpstreamButton.title = NSLocalizedStringFromTable(
        @"Import…", @"Preferences", "Button title importing the settings of the original Nimble Commander app");
    if( !nc::base::AmISandboxed() ) {
        self.FSAccessResetButton.enabled = false;
        m_SystemIntegration = [[NCSettingsSystemIntegration alloc] init];
    }
    m_AppBundleLaunchSwitch = [[NCAppBundleLaunchSwitch alloc] initWithConfig:GlobalConfig()];
    self.view = NCModernizeGeneralPaneView(self.view,
                                           m_SystemIntegration.folderHandlerSwitch,
                                           m_SystemIntegration.fileViewerSwitch,
                                           m_AppBundleLaunchSwitch.launchSwitch);
}

- (void)viewWillAppear
{
    [super viewWillAppear];
    [m_SystemIntegration refresh];
    [m_AppBundleLaunchSwitch refresh];
}

- (NSString *)identifier
{
    return NSStringFromClass(self.class);
}

- (NSImage *)toolbarItemImage
{
    return [NSImage imageNamed:@"preferences.toolbar.general"];
}

- (NSString *)toolbarItemLabel
{
    return NSLocalizedStringFromTable(@"General", @"Preferences", "General preferences tab title");
}

- (IBAction)ResetToDefaults:(id) [[maybe_unused]] _sender
{
    [NCAppDelegate.me askToResetDefaults];
}

- (IBAction)ImportUpstreamSettings:(id) [[maybe_unused]] _sender
{
    nc::upstream::PromptToImport(NCAppDelegate.me.supportDirectory);
}

- (IBAction)OnFSAccessReset:(id) [[maybe_unused]] _sender
{
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText =
        NSLocalizedStringFromTable(@"Are you sure you want to reset granted filesystem access?",
                                   @"Preferences",
                                   "Message text asking if user really wants to reset current file system access");
    alert.informativeText = NSLocalizedStringFromTable(
        @"This will cause Das Commander to ask you for access when necessary.",
        @"Preferences",
        "Informative text saying that Das Commander will ask for filesystem access when need "
        "it");
    [alert addButtonWithTitle:NSLocalizedString(@"OK", "")];
    [alert addButtonWithTitle:NSLocalizedString(@"Cancel", "")];
    [[alert.buttons objectAtIndex:0] setKeyEquivalent:@""];
    if( [alert runModal] == NSAlertFirstButtonReturn )
        SandboxManager::Instance().ResetBookmarks();
}

@end
