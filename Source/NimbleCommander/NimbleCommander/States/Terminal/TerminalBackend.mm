// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "TerminalBackend.h"

#include <NimbleCommander/Bootstrap/Config.h>
#include <Utility/ObjCpp.h>

#include <cstdlib>
#include <optional>
#include <string>
#include <string_view>

namespace nc::term {

namespace {

constexpr std::string_view kConfigTerminalBackend = "terminal.backend";
constexpr const char *kEnvTerminalBackend = "DAS_TERMINAL_BACKEND";

[[nodiscard]] std::optional<std::string_view> EnvironmentBackendOverride() noexcept
{
    const char *const raw = std::getenv(kEnvTerminalBackend);
    if( raw == nullptr || raw[0] == '\0' )
        return std::nullopt;
    return std::string_view(raw);
}

[[nodiscard]] std::string ConfiguredBackendValue()
{
    const auto &config = GlobalConfig();
    if( config.Has(kConfigTerminalBackend) )
        return config.GetString(kConfigTerminalBackend);
    return "default";
}

} // namespace

TerminalBackend SelectedTerminalBackend()
{
    const std::string configured = ConfiguredBackendValue();
    return ResolveTerminalBackend(configured, EnvironmentBackendOverride());
}

} // namespace nc::term

#if defined(DAS_ENABLE_GHOSTTY) && DAS_ENABLE_GHOSTTY

@interface NCTerminalBackendPreferencesHelper ()
- (void)onSelectTerminalBackend:(id)_sender;
@end

@implementation NCTerminalBackendPreferencesHelper

+ (nullable instancetype)attachToPreferencesView:(nullable NSView *)_view
{
    if( _view == nil )
        return nil;

    // Anchor below the lowest checkbox in PreferencesWindowTerminalTab.xib so we do not need XIB edits.
    NSView *lowest_checkbox = nil;
    for( NSView *subview in _view.subviews ) {
        if( ![subview isKindOfClass:NSButton.class] )
            continue;
        if( lowest_checkbox == nil || subview.frame.origin.y < lowest_checkbox.frame.origin.y )
            lowest_checkbox = subview;
    }
    if( lowest_checkbox == nil )
        return nil;

    NCTerminalBackendPreferencesHelper *const helper = [[NCTerminalBackendPreferencesHelper alloc] init];
    NSPopUpButton *const popup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    popup.translatesAutoresizingMaskIntoConstraints = NO;
    [popup addItemWithTitle:NSLocalizedStringFromTable(
                                @"Ghostty", @"Preferences", "Terminal preferences: Ghostty terminal backend option")];
    popup.lastItem.tag = static_cast<NSInteger>(nc::term::TerminalBackend::Ghostty);
    [popup addItemWithTitle:NSLocalizedStringFromTable(
                                @"Legacy", @"Preferences", "Terminal preferences: Legacy terminal backend option")];
    popup.lastItem.tag = static_cast<NSInteger>(nc::term::TerminalBackend::Legacy);
    [popup selectItemWithTag:static_cast<NSInteger>(nc::term::SelectedTerminalBackend())];
    popup.target = helper;
    popup.action = @selector(onSelectTerminalBackend:);

    if( const auto env_override = nc::term::EnvironmentBackendOverride(); env_override.has_value() ) {
        const auto via_env_ghostty = nc::term::ResolveTerminalBackendForBuild("legacy", env_override, true, false);
        const auto via_env_legacy = nc::term::ResolveTerminalBackendForBuild("ghostty", env_override, true, true);
        if( via_env_ghostty == via_env_legacy ) {
            popup.enabled = NO;
            popup.toolTip = NSLocalizedStringFromTable(
                @"Overridden by the DAS_TERMINAL_BACKEND environment variable.",
                @"Preferences",
                "Terminal preferences: tooltip when backend is controlled by environment variable");
        }
    }

    [_view addSubview:popup];
    [NSLayoutConstraint activateConstraints:@[
        [popup.leadingAnchor constraintEqualToAnchor:lowest_checkbox.leadingAnchor],
        [popup.topAnchor constraintEqualToAnchor:lowest_checkbox.bottomAnchor constant:8.0],
    ]];

    return helper;
}

- (void)onSelectTerminalBackend:(id)_sender
{
    NSPopUpButton *const popup = nc::objc_cast<NSPopUpButton>(_sender);
    if( !popup )
        return;
    const bool enable_ghostty = (popup.selectedTag == static_cast<NSInteger>(nc::term::TerminalBackend::Ghostty));
    GlobalConfig().Set(nc::term::kConfigTerminalBackend, enable_ghostty ? "ghostty" : "legacy");
}

@end

#else

@implementation NCTerminalBackendPreferencesHelper

+ (nullable instancetype)attachToPreferencesView:(nullable NSView *) [[maybe_unused]] _view
{
    return nil;
}

@end

#endif
