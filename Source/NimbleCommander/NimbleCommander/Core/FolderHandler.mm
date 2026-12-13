// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
// Adapted from Nimble Commander-wl by lidwt721 (e93cd2a24..6ac28745f).
#include "FolderHandler.h"
#include <CoreServices/CoreServices.h>
#include <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

namespace nc::core {

namespace {

UTType *FolderContentType()
{
    static UTType *const type = [UTType typeWithIdentifier:@"public.folder"];
    return type;
}

NSString *BundleIDForAppURL(NSURL *_url)
{
    if( _url == nil )
        return nil;
    NSBundle *const bundle = [NSBundle bundleWithURL:_url];
    return bundle.bundleIdentifier;
}

void RequestFolderHandlerAsync(NSURL *_app_url)
{
    UTType *const type = FolderContentType();
    if( _app_url == nil || type == nil )
        return;
    [NSWorkspace.sharedWorkspace setDefaultApplicationAtURL:_app_url
                                          toOpenContentType:type
                                          completionHandler:^(NSError * [[maybe_unused]] _error) {
                                            // Fire and forget on launch; Settings surfaces errors interactively.
                                          }];
}

} // namespace

bool FolderHandler::IsEnabled(NSUserDefaults *_defaults)
{
    return [_defaults boolForKey:@(g_EnabledKey)];
}

void FolderHandler::SetEnabled(bool _on, NSUserDefaults *_defaults)
{
    [_defaults setBool:_on forKey:@(g_EnabledKey)];
}

NSString *FolderHandler::StoredPreviousBundleID(NSUserDefaults *_defaults)
{
    return [_defaults stringForKey:@(g_PreviousKey)];
}

NSString *FolderHandler::RestoreTargetBundleID(NSUserDefaults *_defaults)
{
    NSString *const stored = StoredPreviousBundleID(_defaults);
    return stored.length > 0 ? stored : @(g_DefaultFallbackBundleID);
}

void FolderHandler::RememberPrevious(NSString *_bundle_id, NSString *_self_bundle_id, NSUserDefaults *_defaults)
{
    if( _bundle_id.length == 0 )
        return;
    // Never record ourselves as the previous handler, or turning the switch off would be a no-op.
    if( _self_bundle_id.length > 0 && [_bundle_id isEqualToString:_self_bundle_id] )
        return;
    [_defaults setObject:_bundle_id forKey:@(g_PreviousKey)];
}

void FolderHandler::ForgetPrevious(NSUserDefaults *_defaults)
{
    [_defaults removeObjectForKey:@(g_PreviousKey)];
}

NSString *FolderHandler::CurrentHandlerBundleID()
{
    UTType *const type = FolderContentType();
    if( type == nil )
        return nil;
    return BundleIDForAppURL([NSWorkspace.sharedWorkspace URLForApplicationToOpenContentType:type]);
}

void FolderHandler::RegisterCurrentBundleWithLaunchServices()
{
    if( NSURL *const bundle_url = NSBundle.mainBundle.bundleURL )
        LSRegisterURL((__bridge CFURLRef)bundle_url, true);
}

void FolderHandler::ApplyStoredPreference()
{
    ApplyStoredPreference(
        NSUserDefaults.standardUserDefaults,
        NSBundle.mainBundle.bundleIdentifier,
        [] { return CurrentHandlerBundleID(); },
        [] {
            RegisterCurrentBundleWithLaunchServices();
            RequestFolderHandlerAsync(NSBundle.mainBundle.bundleURL);
        });
}

void FolderHandler::ApplyStoredPreference(NSUserDefaults *_defaults,
                                          NSString *_self_bundle_id,
                                          const std::function<NSString *()> &_current_handler,
                                          const std::function<void()> &_request_self)
{
    if( !IsEnabled(_defaults) ) {
        if( StoredPreviousBundleID(_defaults).length > 0 )
            ForgetPrevious(_defaults);
        return;
    }

    if( _self_bundle_id.length == 0 || !_current_handler || !_request_self )
        return;

    if( ![_current_handler() isEqualToString:_self_bundle_id] )
        _request_self();
}

} // namespace nc::core
