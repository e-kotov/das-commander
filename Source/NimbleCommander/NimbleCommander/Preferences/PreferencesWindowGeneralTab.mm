// Copyright (C) 2013-2025 Michael Kazakov. Subject to GNU General Public License version 3.
#include "PreferencesWindowGeneralTab.h"
#include "SettingsModernPanes.h"
#include "../Core/FolderHandler.h"
#include "../Core/SandboxManager.h"
#include "../Core/UpstreamSettingsImport.h"
#include "../Bootstrap/AppDelegate.h"
#include <Base/dispatch_cpp.h>
#include <Base/debug.h>
#include <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

using namespace std::literals;

@interface PreferencesWindowGeneralTab ()

@property(nonatomic) IBOutlet NSButton *FSAccessResetButton;
@property(nonatomic) IBOutlet NSTextField *FSAccessLabel;
@property(nonatomic) IBOutlet NSButton *ImportUpstreamButton;
@property(nonatomic) IBOutlet NSTextField *ImportUpstreamLabel;

@end

@implementation PreferencesWindowGeneralTab {
    NSSwitch *m_FolderHandlerSwitch;
    bool m_FolderHandlerUpdateInFlight;
    NSString *m_CommandToCopy;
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
        m_FolderHandlerSwitch = [[NSSwitch alloc] initWithFrame:NSZeroRect];
        m_FolderHandlerSwitch.target = self;
        m_FolderHandlerSwitch.action = @selector(onToggleFolderHandler:);
        m_FolderHandlerSwitch.state =
            nc::core::FolderHandler::IsEnabled() ? NSControlStateValueOn : NSControlStateValueOff;
    }
    self.view = NCModernizeGeneralPaneView(self.view, m_FolderHandlerSwitch);
}

- (void)viewWillAppear
{
    [super viewWillAppear];
    if( m_FolderHandlerSwitch != nil && !m_FolderHandlerUpdateInFlight ) {
        m_FolderHandlerSwitch.enabled = YES;
        m_FolderHandlerSwitch.state =
            nc::core::FolderHandler::IsEnabled() ? NSControlStateValueOn : NSControlStateValueOff;
    }
}

- (void)onToggleFolderHandler:(NSSwitch *)_sender
{
    const bool turn_on = _sender.state == NSControlStateValueOn;
    const auto revert = ^{
      _sender.state = turn_on ? NSControlStateValueOff : NSControlStateValueOn;
    };

    UTType *const type = [UTType typeWithIdentifier:@"public.folder"];
    if( type == nil ) {
        revert();
        [self showFolderHandlerFailure:NSLocalizedStringFromTable(
                                           @"macOS did not provide the folder content type (public.folder).",
                                           @"Preferences",
                                           "")];
        return;
    }

    NSString *const target_id =
        turn_on ? NSBundle.mainBundle.bundleIdentifier : nc::core::FolderHandler::RestoreTargetBundleID();
    NSURL *const app_url = turn_on ? NSBundle.mainBundle.bundleURL
                                   : [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:target_id];
    if( target_id.length == 0 || app_url == nil ) {
        revert();
        [self showFolderHandlerFailure:NSLocalizedStringFromTable(
                                           @"The target application could not be found.", @"Preferences", "")];
        return;
    }

    if( turn_on )
        nc::core::FolderHandler::RegisterCurrentBundleWithLaunchServices();

    NSString *const previous_id = turn_on ? nc::core::FolderHandler::CurrentHandlerBundleID() : nil;
    m_FolderHandlerUpdateInFlight = true;
    _sender.enabled = NO;

    __weak PreferencesWindowGeneralTab *const weak_self = self;
    [NSWorkspace.sharedWorkspace
        setDefaultApplicationAtURL:app_url
                 toOpenContentType:type
                 completionHandler:^(NSError *_error) {
                   dispatch_to_main_queue([weak_self, _sender, turn_on, target_id, previous_id, _error] {
                       PreferencesWindowGeneralTab *const me = weak_self;
                       if( me == nil )
                           return;
                       me->m_FolderHandlerUpdateInFlight = false;
                       _sender.enabled = YES;

                       if( _error != nil ) {
                           _sender.state = turn_on ? NSControlStateValueOff : NSControlStateValueOn;
                           NSString *const reason =
                               [NSString stringWithFormat:@"macOS returned an error: %@ (%@ %ld).",
                                                          _error.localizedDescription ?: @"Unknown error",
                                                          _error.domain,
                                                          static_cast<long>(_error.code)];
                           [me showFolderHandlerFailure:reason];
                           return;
                       }

                       NSString *const now_id = nc::core::FolderHandler::CurrentHandlerBundleID();
                       if( ![now_id isEqualToString:target_id] ) {
                           _sender.state = turn_on ? NSControlStateValueOff : NSControlStateValueOn;
                           NSString *const reason = [NSString
                               stringWithFormat:@"macOS accepted the request, but folders are still handled by %@.",
                                                now_id.length > 0 ? now_id : @"(unknown)"];
                           [me showFolderHandlerFailure:reason];
                           return;
                       }

                       if( turn_on ) {
                           nc::core::FolderHandler::RememberPrevious(previous_id, target_id);
                           nc::core::FolderHandler::SetEnabled(true);
                       }
                       else {
                           nc::core::FolderHandler::ForgetPrevious();
                           nc::core::FolderHandler::SetEnabled(false);
                       }
                   });
                 }];
}

- (void)showFolderHandlerFailure:(NSString *)_reason
{
    NSAlert *const alert = [[NSAlert alloc] init];
    alert.alertStyle = NSAlertStyleWarning;
    alert.messageText = NSLocalizedStringFromTable(@"Could not change the default folder handler", @"Preferences", "");
    alert.informativeText = [NSString
        stringWithFormat:@"%@\n\nYou can ask Launch Services to re-register Das Commander, then relaunch and try again:",
                         _reason];

    NSString *const command =
        [NSString stringWithFormat:@"/System/Library/Frameworks/CoreServices.framework/Versions/A/Frameworks/"
                                   @"LaunchServices.framework/Versions/A/Support/lsregister -f \"%@\"",
                                   NSBundle.mainBundle.bundlePath];
    m_CommandToCopy = command;

    NSTextField *const field = [NSTextField labelWithString:command];
    field.font = [NSFont monospacedSystemFontOfSize:10 weight:NSFontWeightRegular];
    field.selectable = YES;
    field.lineBreakMode = NSLineBreakByTruncatingMiddle;

    NSButton *const copy = [NSButton buttonWithImage:[NSImage imageWithSystemSymbolName:@"doc.on.doc"
                                                               accessibilityDescription:@"Copy command"]
                                              target:self
                                              action:@selector(onCopyLsregisterCommand:)];
    copy.bordered = NO;
    copy.toolTip = @"Copy command to clipboard";

    NSStackView *const stack = [NSStackView stackViewWithViews:@[field, copy]];
    stack.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    stack.spacing = 6;
    stack.frame = NSMakeRect(0, 0, 430, 24);
    stack.autoresizingMask = NSViewWidthSizable;
    alert.accessoryView = stack;

    [alert runModal];
}

- (void)onCopyLsregisterCommand:(NSButton *)_sender
{
    if( m_CommandToCopy.length == 0 )
        return;
    NSPasteboard *const pasteboard = NSPasteboard.generalPasteboard;
    [pasteboard clearContents];
    [pasteboard setString:m_CommandToCopy forType:NSPasteboardTypeString];
    _sender.image = [NSImage imageWithSystemSymbolName:@"checkmark" accessibilityDescription:@"Copied"];
    _sender.toolTip = @"Copied to clipboard";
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
