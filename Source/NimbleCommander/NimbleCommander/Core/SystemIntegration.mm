// Copyright (C) 2026 Michael Kazakov and Nimble Commander-Fork contributors. Subject to GNU General Public License
// version 3.
// Adapted for Das Commander from Nimble Commander-Fork (cfanmaoli) commit 01d64a154: turning a switch off puts back
// the exact earlier state, and nothing is changed when another app has taken over in the meantime.
#include "SystemIntegration.h"
#include "FolderHandler.h"
#include <CoreServices/CoreServices.h>
#include <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include <Utility/ObjCpp.h>

namespace nc::core {

namespace {

using Handlers = NSArray<NSDictionary<NSString *, id> *> *;

const CFStringRef g_NSFileViewerKey = CFSTR("NSFileViewer");
const CFStringRef g_LaunchServicesDomain = CFSTR("com.apple.LaunchServices/com.apple.launchservices.secure");
const CFStringRef g_LSHandlersKey = CFSTR("LSHandlers");

UTType *FolderContentType()
{
    static UTType *const type = [UTType typeWithIdentifier:@"public.folder"];
    return type;
}

NSString *BundleIDForAppURL(NSURL *_url)
{
    if( _url == nil )
        return nil;
    return [NSBundle bundleWithURL:_url].bundleIdentifier;
}

// Returns the stored array as it is, including entries this code does not understand, so that writing it back
// changes only the public.folder entries.
Handlers ReadSecureLSHandlers()
{
    const CFPropertyListRef raw = CFPreferencesCopyValue(
        g_LSHandlersKey, g_LaunchServicesDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    if( raw == nullptr )
        return @[];
    NSArray *const handlers = nc::objc_cast<NSArray>(CFBridgingRelease(raw));
    return handlers != nil ? handlers : @[];
}

bool WriteSecureLSHandlers(Handlers _handlers)
{
    CFPreferencesSetValue(g_LSHandlersKey,
                          (__bridge CFArrayRef)_handlers,
                          g_LaunchServicesDomain,
                          kCFPreferencesCurrentUser,
                          kCFPreferencesAnyHost);
    return CFPreferencesSynchronize(g_LaunchServicesDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
}

bool IsFolderEntry(id _entry)
{
    NSDictionary *const dict = nc::objc_cast<NSDictionary>(_entry);
    NSString *const content_type = nc::objc_cast<NSString>(dict[@"LSHandlerContentType"]);
    return content_type != nil && [content_type caseInsensitiveCompare:@"public.folder"] == NSOrderedSame;
}

Handlers FolderEntries(Handlers _handlers)
{
    NSMutableArray *const result = [NSMutableArray array];
    for( id entry in _handlers )
        if( IsFolderEntry(entry) )
            [result addObject:entry];
    return result;
}

// Replaces all public.folder entries with _replacement at the position of the first one (or at the end), keeping
// every other entry and its order.
Handlers ReplaceFolderEntries(Handlers _handlers, Handlers _replacement)
{
    NSMutableArray *const result = [NSMutableArray arrayWithCapacity:_handlers.count + _replacement.count];
    bool replaced = false;
    for( id entry in _handlers ) {
        if( !IsFolderEntry(entry) ) {
            [result addObject:entry];
            continue;
        }
        if( !replaced ) {
            [result addObjectsFromArray:_replacement];
            replaced = true;
        }
    }
    if( !replaced )
        [result addObjectsFromArray:_replacement];
    return result;
}

bool BundleIDsEqual(NSString *_lhs, NSString *_rhs)
{
    return _lhs.length > 0 && _rhs.length > 0 && [_lhs caseInsensitiveCompare:_rhs] == NSOrderedSame;
}

NSString *CanonicalLSBundleID(NSString *_bundle_id)
{
    static NSLocale *const posix_locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    return [_bundle_id lowercaseStringWithLocale:posix_locale];
}

NSDictionary<NSString *, id> *MakeFolderHandlerEntry(NSString *_bundle_id)
{
    return @{
        @"LSHandlerContentType": @"public.folder",
        @"LSHandlerRoleAll": CanonicalLSBundleID(_bundle_id),
        @"LSHandlerPreferredVersions": @{@"LSHandlerRoleAll": @"-"},
    };
}

// What turning the switch off puts back: the recorded entries, or for a switch turned on by Das Commander 2.8,
// which recorded only the bundle ID that NSWorkspace reported, an entry for that app. 2.8 recorded Finder also when
// no handler was set, so Finder, like no record at all, means no entry.
Handlers FolderHandlerRestoreEntries(NSUserDefaults *_defaults, NSString *_self_bundle_id)
{
    const Handlers snapshot = SystemIntegration::StoredFolderHandlerSnapshot(_defaults);
    if( snapshot != nil )
        return snapshot;
    NSString *const legacy = FolderHandler::StoredPreviousBundleID(_defaults);
    if( legacy.length > 0 && !BundleIDsEqual(legacy, _self_bundle_id) &&
        !BundleIDsEqual(legacy, @(SystemIntegration::g_FinderBundleID)) )
        return @[MakeFolderHandlerEntry(legacy)];
    return @[];
}

void ForgetFolderHandlerState(NSUserDefaults *_defaults)
{
    [_defaults removeObjectForKey:@(SystemIntegration::g_FolderHandlerSnapshotKey)];
    FolderHandler::ForgetPrevious(_defaults);
    FolderHandler::SetEnabled(false, _defaults);
}

NSString *ReadGlobalFileViewer()
{
    const CFPropertyListRef raw = CFPreferencesCopyValue(
        g_NSFileViewerKey, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    if( raw == nullptr )
        return nil;
    NSString *const value = nc::objc_cast<NSString>(CFBridgingRelease(raw));
    return value.length > 0 ? value : nil;
}

bool WriteGlobalFileViewer(NSString *_bundle_id)
{
    const CFStringRef value = (_bundle_id.length > 0) ? (__bridge CFStringRef)_bundle_id : nullptr;
    CFPreferencesSetValue(
        g_NSFileViewerKey, value, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    return CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
}

void ForgetFileViewerState(NSUserDefaults *_defaults)
{
    [_defaults removeObjectForKey:@(SystemIntegration::g_PreviousFileViewerKey)];
    [_defaults removeObjectForKey:@(SystemIntegration::g_FileViewerKey)];
}

} // namespace

// ============================================================================
// Default folder handler (public.folder)
// ============================================================================

NSString *SystemIntegration::CurrentFolderHandlerBundleID()
{
    if( NSString *const from_prefs = FolderHandlerInHandlers(ReadSecureLSHandlers()); from_prefs.length > 0 )
        return from_prefs;
    UTType *const type = FolderContentType();
    if( type == nil )
        return nil;
    return BundleIDForAppURL([NSWorkspace.sharedWorkspace URLForApplicationToOpenContentType:type]);
}

bool SystemIntegration::IsDefaultFolderHandler(NSString *_self_bundle_id)
{
    if( _self_bundle_id.length == 0 )
        return false;
    return BundleIDsEqual(CurrentFolderHandlerBundleID(), _self_bundle_id);
}

NSString *SystemIntegration::FolderHandlerInHandlers(NSArray<NSDictionary<NSString *, id> *> *_handlers)
{
    NSString *found = nil;
    for( id entry in _handlers ) {
        if( !IsFolderEntry(entry) )
            continue;
        NSDictionary *const dict = nc::objc_cast<NSDictionary>(entry);
        NSString *const role_all = nc::objc_cast<NSString>(dict[@"LSHandlerRoleAll"]);
        NSString *const role_viewer = nc::objc_cast<NSString>(dict[@"LSHandlerRoleViewer"]);
        NSString *const candidate = role_all.length > 0 ? role_all : role_viewer;
        if( candidate.length > 0 )
            found = candidate;
    }
    return found;
}

NSArray<NSDictionary<NSString *, id> *> *SystemIntegration::StoredFolderHandlerSnapshot(NSUserDefaults *_defaults)
{
    return [_defaults arrayForKey:@(g_FolderHandlerSnapshotKey)];
}

void SystemIntegration::RegisterCurrentBundleWithLaunchServices()
{
    if( NSURL *const bundle_url = NSBundle.mainBundle.bundleURL )
        LSRegisterURL((__bridge CFURLRef)bundle_url, true);
}

bool SystemIntegration::SetDefaultFolderHandler(bool _enable)
{
    if( _enable )
        RegisterCurrentBundleWithLaunchServices();
    return SetDefaultFolderHandler(
        _enable,
        NSBundle.mainBundle.bundleIdentifier,
        NSUserDefaults.standardUserDefaults,
        [] { return ReadSecureLSHandlers(); },
        [](NSArray<NSDictionary<NSString *, id> *> *_h) { return WriteSecureLSHandlers(_h); });
}

bool SystemIntegration::SetDefaultFolderHandler(bool _enable,
                                                NSString *_self_bundle_id,
                                                NSUserDefaults *_defaults,
                                                const HandlersReader &_read_handlers,
                                                const HandlersWriter &_write_handlers)
{
    if( _self_bundle_id.length == 0 || _defaults == nil || !_read_handlers || !_write_handlers )
        return false;

    const Handlers current = _read_handlers() ?: @[];
    const bool handled_by_self = BundleIDsEqual(FolderHandlerInHandlers(current), _self_bundle_id);

    if( _enable ) {
        // Already the handler: keep the record from the first time, which holds the state to restore.
        if( handled_by_self )
            return true;
        const Handlers previous = FolderEntries(current);
        if( !_write_handlers(ReplaceFolderEntries(current, @[MakeFolderHandlerEntry(_self_bundle_id)])) )
            return false;
        [_defaults setObject:previous forKey:@(g_FolderHandlerSnapshotKey)];
        FolderHandler::ForgetPrevious(_defaults);
        FolderHandler::SetEnabled(true, _defaults);
        return BundleIDsEqual(FolderHandlerInHandlers(_read_handlers() ?: @[]), _self_bundle_id);
    }

    // Another app has taken over since: leave its choice alone and drop the outdated record.
    if( !handled_by_self ) {
        ForgetFolderHandlerState(_defaults);
        return true;
    }

    const Handlers restore = FolderHandlerRestoreEntries(_defaults, _self_bundle_id);
    if( !_write_handlers(ReplaceFolderEntries(current, restore)) )
        return false;
    ForgetFolderHandlerState(_defaults);
    return [FolderEntries(_read_handlers() ?: @[]) isEqualToArray:restore];
}

// ============================================================================
// Global NSFileViewer ("Reveal in Finder")
// ============================================================================

NSString *SystemIntegration::CurrentFileViewerBundleID()
{
    return ReadGlobalFileViewer();
}

bool SystemIntegration::IsDefaultFileViewer(NSString *_self_bundle_id)
{
    if( _self_bundle_id.length == 0 )
        return false;
    return BundleIDsEqual(CurrentFileViewerBundleID(), _self_bundle_id);
}

NSString *SystemIntegration::StoredPreviousFileViewer(NSUserDefaults *_defaults)
{
    return [_defaults stringForKey:@(g_PreviousFileViewerKey)];
}

bool SystemIntegration::SetDefaultFileViewer(bool _enable)
{
    return SetDefaultFileViewer(
        _enable,
        NSBundle.mainBundle.bundleIdentifier,
        NSUserDefaults.standardUserDefaults,
        [] { return ReadGlobalFileViewer(); },
        [](NSString *_val) { return WriteGlobalFileViewer(_val); });
}

bool SystemIntegration::SetDefaultFileViewer(bool _enable,
                                             NSString *_self_bundle_id,
                                             NSUserDefaults *_defaults,
                                             const FileViewerReader &_read_global,
                                             const FileViewerWriter &_write_global)
{
    if( _self_bundle_id.length == 0 || _defaults == nil || !_read_global || !_write_global )
        return false;

    NSString *const current = _read_global();
    const bool viewer_is_self = BundleIDsEqual(current, _self_bundle_id);

    if( _enable ) {
        // Already the file viewer: keep the record from the first time.
        if( viewer_is_self )
            return true;
        if( !_write_global(_self_bundle_id) )
            return false;
        if( current.length > 0 )
            [_defaults setObject:current forKey:@(g_PreviousFileViewerKey)];
        else
            [_defaults removeObjectForKey:@(g_PreviousFileViewerKey)];
        [_defaults setObject:@(g_FinderBundleID) forKey:@(g_FileViewerKey)];
        return BundleIDsEqual(_read_global(), _self_bundle_id);
    }

    // Another app has taken over since: leave its choice alone and drop the outdated record.
    if( !viewer_is_self ) {
        ForgetFileViewerState(_defaults);
        return true;
    }

    NSString *const previous = StoredPreviousFileViewer(_defaults);
    NSString *const restore = (previous.length > 0 && !BundleIDsEqual(previous, _self_bundle_id)) ? previous : nil;
    if( !_write_global(restore) )
        return false;
    ForgetFileViewerState(_defaults);

    NSString *const verified = _read_global();
    if( restore == nil )
        return verified.length == 0;
    return [verified isEqualToString:restore];
}

} // namespace nc::core
