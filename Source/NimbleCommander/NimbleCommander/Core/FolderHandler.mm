// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
// Adapted from Nimble Commander-wl by lidwt721 (e93cd2a24..6ac28745f).
#include "FolderHandler.h"

namespace nc::core {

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

} // namespace nc::core
