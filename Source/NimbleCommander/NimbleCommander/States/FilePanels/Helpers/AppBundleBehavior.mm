// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
// Adapted from dajkim76/nimble-commander-ex commit f6245db91cda5d2aef443bb7e851495b97f14d4b.
#include "AppBundleBehavior.h"
#include "../PanelController.h"
#include <Base/dispatch_cpp.h>
#include <strings.h>

namespace nc::panel {

bool IsAppBundle(const VFSListingItem &_item) noexcept
{
    if( !_item || !_item.IsDir() || _item.IsDotDot() )
        return false;
    const auto &host = _item.Host();
    if( !host || !host->IsNativeFS() )
        return false;
    return _item.HasExtension() && strcasecmp(_item.Extension(), "app") == 0;
}

bool ShouldLaunchAppBundlesOnEnterFromConfig(const nc::config::Config &_config) noexcept
{
    return _config.GetBool(kConfigLaunchAppBundlesOnEnter);
}

bool ShouldLaunchAppBundleOnEnter(const VFSListingItem &_item, bool _launch_setting_enabled, bool _force_enter) noexcept
{
    return !_force_enter && _launch_setting_enabled && IsAppBundle(_item);
}

bool ShouldShowPackageContentsMenuItem(std::span<const VFSListingItem> _items) noexcept
{
    return _items.size() == 1 && IsAppBundle(_items.front());
}

bool AddShowPackageContentsMenuItemIfEligible(NSMenu *_menu,
                                              std::span<const VFSListingItem> _items,
                                              id _target,
                                              SEL _action)
{
    if( !_menu || !ShouldShowPackageContentsMenuItem(_items) )
        return false;

    NSMenuItem *const item = [NSMenuItem new];
    item.title = NSLocalizedStringFromTable(@"Show Package Contents",
                                            @"FilePanelsContextMenu",
                                            "Menu item title to enter an application bundle as a directory");
    item.target = _target;
    item.action = _action;
    [_menu addItem:item];
    return true;
}

void ShowPackageContentsInPanel(PanelController *_panel, const VFSListingItem &_item)
{
    if( !_panel || !IsAppBundle(_item) )
        return;

    const auto request = std::make_shared<DirectoryChangeRequest>();
    request->VFS = _item.Host();
    request->RequestedDirectory = _item.Path();
    request->PerformAsynchronous = true;
    request->InitiatedByUser = true;
    [_panel GoToDirWithContext:request];
}

} // namespace nc::panel

@implementation NCAppBundleLaunchSwitch {
    nc::config::Config *m_Config;
    nc::config::Token m_Token;
    NSSwitch *m_Switch;
}

- (instancetype)initWithConfig:(nc::config::Config &)_config
{
    self = [super init];
    if( self ) {
        m_Config = &_config;
        m_Switch = [[NSSwitch alloc] initWithFrame:NSZeroRect];
        m_Switch.target = self;
        m_Switch.action = @selector(onToggle:);
        [self refresh];

        __weak NCAppBundleLaunchSwitch *const weak_self = self;
        m_Token = _config.Observe(nc::panel::kConfigLaunchAppBundlesOnEnter, [weak_self] {
            dispatch_to_main_queue([weak_self] {
                if( NCAppBundleLaunchSwitch *const strong_self = weak_self )
                    [strong_self refresh];
            });
        });
    }
    return self;
}

- (void)dealloc
{
    [self invalidate];
}

- (void)invalidate
{
    m_Token = {};
    m_Config = nullptr;
    m_Switch.target = nil;
}

- (NSSwitch *)launchSwitch
{
    return m_Switch;
}

- (void)refresh
{
    const bool enabled = m_Config ? nc::panel::ShouldLaunchAppBundlesOnEnterFromConfig(*m_Config) : false;
    m_Switch.state = enabled ? NSControlStateValueOn : NSControlStateValueOff;
}

- (void)onToggle:(NSSwitch *)_sender
{
    if( !m_Config )
        return;
    const bool turn_on = (_sender.state == NSControlStateValueOn);
    m_Config->Set(nc::panel::kConfigLaunchAppBundlesOnEnter, turn_on);
}

@end
