// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
// Adapted from Nimble Commander-Fork (cfanmaoli) commit 273895cba.
#include "SettingsExternalTerminal.h"
#include "SettingsModernUI.h"
#include "../Core/ExternalTerminal.h"
#include <Base/dispatch_cpp.h>
#include <Config/Config.h>
#include <Utility/ObjCpp.h>
#include <Utility/StringExtras.h>
#include <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

using namespace nc::core;

namespace {

NSString *ToNSString(const std::string &_str)
{
    return [NSString stringWithUTF8StdStringFallback:_str] ?: @"";
}

NSMenuItem *AddItem(NSMenu *_menu, NSString *_title, const std::string &_value, const std::string &_icon_path)
{
    NSMenuItem *const item = [_menu addItemWithTitle:_title action:nil keyEquivalent:@""];
    item.representedObject = ToNSString(_value);
    if( !_icon_path.empty() ) {
        NSImage *const icon = [[NSWorkspace.sharedWorkspace iconForFile:ToNSString(_icon_path)] copy];
        icon.size = NSMakeSize(16., 16.);
        item.image = icon;
    }
    return item;
}

} // namespace

@implementation NCSettingsExternalTerminal {
    nc::config::Config *m_Config;
    nc::config::Token m_Observer;
}
@synthesize popup;

- (instancetype)initWithConfig:(nc::config::Config &)_config
{
    self = [super init];
    if( self ) {
        m_Config = &_config;
        popup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
        popup.translatesAutoresizingMaskIntoConstraints = NO;
        popup.lineBreakMode = NSLineBreakByTruncatingMiddle;
        [popup.widthAnchor constraintEqualToConstant:240.].active = YES;
        popup.target = self;
        popup.action = @selector(onSelect:);
        [self refresh];

        __weak NCSettingsExternalTerminal *weak_self = self;
        m_Observer = m_Config->Observe(g_ConfigExternalTerminalPath,
                                       [weak_self] { dispatch_to_main_queue([weak_self] { [weak_self refresh]; }); });
    }
    return self;
}

- (void)addSectionToForm:(NCSettingsFormView *)_form
{
    NCSettingsCard *const card = [[NCSettingsCard alloc] initWithFrame:NSZeroRect];
    [card addRow:[NCSettingsRow
                     rowWithTitle:NSLocalizedStringFromTable(@"Terminal application", @"Preferences", "")
                         subtitle:NSLocalizedStringFromTable(
                                      @"Used by “Open in Terminal” in menus and the path bar.", @"Preferences", "")
                     trailingView:popup]];
    [_form addSectionWithTitle:NSLocalizedStringFromTable(
                                   @"External Terminal", @"Preferences", "Terminal settings section")
                          card:card
                        footer:nil];
    [_form relayout];
}

- (void)refresh
{
    NSMenu *const menu = popup.menu;
    [menu removeAllItems];

    const auto configured = NormalizeExternalTerminalPath(m_Config->GetString(g_ConfigExternalTerminalPath));
    const auto configured_key = configured.empty() ? std::string{} : CanonicalExternalTerminalPathKey(configured);
    const std::string system_path = DefaultSystemTerminalPath();

    NSMenuItem *const system_item = AddItem(menu, @"Terminal (Default)", "", system_path);
    NSMenuItem *selected = nil;
    if( configured.empty() || configured_key == CanonicalExternalTerminalPathKey(system_path) )
        selected = system_item;

    for( const auto &app : DiscoverInstalledExternalTerminals() ) {
        if( app.is_system_default )
            continue;
        NSMenuItem *const item = AddItem(menu, ToNSString(app.display_name), app.bundle_path, app.bundle_path);
        if( selected == nil && CanonicalExternalTerminalPathKey(app.bundle_path) == configured_key )
            selected = item;
    }

    if( selected == nil ) {
        if( const auto custom = InspectExternalTerminalApp(configured) ) {
            selected = AddItem(menu, ToNSString(custom->display_name), configured, configured);
        }
        else {
            const std::string name = ExternalTerminalFallbackDisplayName(configured);
            selected =
                AddItem(menu,
                        [NSString stringWithFormat:@"%@ (Missing)", ToNSString(name.empty() ? configured : name)],
                        configured,
                        "");
        }
    }

    [menu addItem:NSMenuItem.separatorItem];
    // The only entry without a represented path.
    [menu addItemWithTitle:@"Choose…" action:nil keyEquivalent:@""];
    [popup selectItem:selected];
}

- (void)onSelect:(id) [[maybe_unused]] _sender
{
    if( NSString *const path = nc::objc_cast<NSString>(popup.selectedItem.representedObject) ) {
        m_Config->Set(g_ConfigExternalTerminalPath, path.UTF8String);
        return;
    }
    [self refresh]; // "Choose…" must not stay selected if the panel is cancelled
    [self chooseApplication];
}

- (void)chooseApplication
{
    NSOpenPanel *const panel = [NSOpenPanel openPanel];
    panel.allowedContentTypes = @[UTTypeApplicationBundle];
    panel.directoryURL = [NSURL fileURLWithPath:@"/Applications" isDirectory:YES];
    panel.message = NSLocalizedStringFromTable(@"Choose a terminal application", @"Preferences", "");

    __weak NCSettingsExternalTerminal *weak_self = self;
    const auto apply = ^(NSModalResponse _response) {
      NCSettingsExternalTerminal *const me = weak_self;
      if( me == nil || _response != NSModalResponseOK || panel.URL == nil )
          return;
      me->m_Config->Set(g_ConfigExternalTerminalPath, panel.URL.fileSystemRepresentation);
    };
    if( NSWindow *const window = popup.window )
        [panel beginSheetModalForWindow:window completionHandler:apply];
    else
        apply([panel runModal]);
}

@end
