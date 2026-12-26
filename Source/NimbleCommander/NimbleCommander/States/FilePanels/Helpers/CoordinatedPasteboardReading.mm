// Copyright (C) 2017-2026 Michael Kazakov. Subject to GNU General Public License version 3.
#include "Pasteboard.h"
#include <Panel/Log.h>
#include <algorithm>
#include <cerrno>
#include <chrono>
#include <condition_variable>
#include <memory>
#include <mutex>

namespace nc::panel {

using namespace std::literals;

static bool IsCancellation(NSError *_error)
{
    return [_error.domain isEqualToString:NSCocoaErrorDomain] && _error.code == NSUserCancelledError;
}

// Waits until a coordinated read of the items is granted, i.e. until their presenters have relinquished them.
static bool WaitForCoordinatedReading(NSArray<NSURL *> *_urls, const VFSCancelChecker &_cancel_checker)
{
    if( _cancel_checker != nullptr && _cancel_checker() )
        return false;
    if( _urls.count == 0 )
        return true;

    static NSOperationQueue *const queue = [] {
        NSOperationQueue *const q = [[NSOperationQueue alloc] init];
        q.name = @"pro.ekotov.dascommander.coordinated-reading";
        return q;
    }();

    struct State {
        std::mutex mutex;
        std::condition_variable granted_cv;
        bool finished = false;
        bool succeeded = false;
    };
    const auto state = std::make_shared<State>();

    NSMutableArray<NSFileAccessIntent *> *const intents = [[NSMutableArray alloc] initWithCapacity:_urls.count];
    for( NSURL *const url in _urls )
        [intents addObject:[NSFileAccessIntent readingIntentWithURL:url options:0]];

    NSFileCoordinator *const coordinator = [[NSFileCoordinator alloc] initWithFilePresenter:nil];
    [coordinator coordinateAccessWithIntents:intents
                                       queue:queue
                                  byAccessor:^(NSError *_error) {
                                    (void)coordinator; // keep it alive until the access is granted or cancelled
                                    if( _error != nil && !IsCancellation(_error) )
                                        Log::Warn("Coordinated reading failed: {}", _error.description.UTF8String);
                                    const std::lock_guard lock{state->mutex};
                                    state->succeeded = _error == nil;
                                    state->finished = true;
                                    state->granted_cv.notify_all();
                                  }];

    std::unique_lock lock{state->mutex};
    while( !state->granted_cv.wait_for(lock, 100ms, [&] { return state->finished; }) ) {
        if( _cancel_checker != nullptr && _cancel_checker() ) {
            lock.unlock();
            [coordinator cancel];
            return false;
        }
    }
    return state->succeeded && (_cancel_checker == nullptr || !_cancel_checker());
}

// Foundation can return a partial resource dictionary. Never interpret missing metadata as a negative answer.
static bool HasRequiredMetadata(NSDictionary<NSURLResourceKey, id> *_values)
{
    const auto has_number = [_values](NSURLResourceKey _key) { return [_values[_key] isKindOfClass:NSNumber.class]; };
    if( !has_number(NSURLIsSymbolicLinkKey) )
        return false;
    if( [_values[NSURLIsSymbolicLinkKey] boolValue] )
        return true;
    if( !has_number(NSURLIsRegularFileKey) || !has_number(NSURLIsDirectoryKey) )
        return false;
    if( [_values[NSURLIsRegularFileKey] boolValue] )
        return has_number(NSURLFileSizeKey);
    if( [_values[NSURLIsDirectoryKey] boolValue] )
        return has_number(NSURLVolumeIsLocalKey);
    return true;
}

static bool IsSkippableEnumerationError(NSError *_error)
{
    NSError *err = _error;
    for( int depth = 0; err != nil && depth < 8; ++depth ) {
        if( [err.domain isEqualToString:NSCocoaErrorDomain] &&
            (err.code == NSFileReadNoPermissionError || err.code == NSFileReadNoSuchFileError) )
            return true;
        if( [err.domain isEqualToString:NSPOSIXErrorDomain] &&
            (err.code == EACCES || err.code == EPERM || err.code == ENOENT) )
            return true;
        const id underlying = err.userInfo[NSUnderlyingErrorKey];
        err = [underlying isKindOfClass:NSError.class] ? static_cast<NSError *>(underlying) : nil;
    }
    return false;
}

static bool FindEmptyFiles(NSURL *_directory, NSMutableArray<NSURL *> *_found, const VFSCancelChecker &_cancel_checker)
{
    static NSArray<NSURLResourceKey> *const keys =
        @[NSURLIsRegularFileKey, NSURLIsDirectoryKey, NSURLIsSymbolicLinkKey, NSURLFileSizeKey, NSURLVolumeIsLocalKey];
    __block bool enumeration_failed = false;
    NSDirectoryEnumerator<NSURL *> *const enumerator =
        [NSFileManager.defaultManager enumeratorAtURL:_directory
                           includingPropertiesForKeys:keys
                                              options:0
                                         errorHandler:^BOOL(NSURL *_url, NSError *_error) {
                                           if( IsSkippableEnumerationError(_error) ) {
                                               Log::Warn("Skipping unreadable or vanished entry during coordinated "
                                                         "reading scan ({}): {}",
                                                         _url.path.UTF8String ?: "",
                                                         _error.description.UTF8String ?: "");
                                               return YES;
                                           }
                                           Log::Warn("Could not enumerate entry during coordinated reading scan ({}): "
                                                     "{}",
                                                     _url.path.UTF8String ?: "",
                                                     _error.description.UTF8String ?: "");
                                           enumeration_failed = true;
                                           return NO;
                                         }];
    if( enumerator == nil )
        return false;
    for( NSURL *const url in enumerator ) {
        @autoreleasepool {
            if( _cancel_checker != nullptr && _cancel_checker() )
                return false;
            NSError *err = nil;
            NSDictionary<NSURLResourceKey, id> *const values = [url resourceValuesForKeys:keys error:&err];
            if( !HasRequiredMetadata(values) ) {
                if( err == nil )
                    [url checkResourceIsReachableAndReturnError:&err];
                if( IsSkippableEnumerationError(err) ) {
                    Log::Warn("Skipping entry with unavailable metadata during coordinated reading scan ({}): {}",
                              url.path.UTF8String ?: "",
                              err.description.UTF8String ?: "");
                    continue;
                }
                Log::Warn("Could not inspect nested entry for coordinated reading ({}): {}",
                          url.path.UTF8String ?: "",
                          err ? err.description.UTF8String : "incomplete metadata");
                return false;
            }
            if( [values[NSURLIsSymbolicLinkKey] boolValue] )
                continue;
            if( [values[NSURLIsDirectoryKey] boolValue] && ![values[NSURLVolumeIsLocalKey] boolValue] ) {
                [enumerator skipDescendants];
                continue;
            }
            if( [values[NSURLIsRegularFileKey] boolValue] && [values[NSURLFileSizeKey] unsignedLongLongValue] == 0 )
                [_found addObject:url];
        }
    }
    return !enumeration_failed;
}

bool PasteboardSupport::CoordinateReading(NSArray<NSURL *> *_urls, const VFSCancelChecker &_cancel_checker)
{
    // Empty files can be placeholders, and since only the files get presenters, look for them inside the directories
    // as well. That's skipped on network volumes where traversing is slow and such placeholders aren't expected.
    static NSArray<NSURLResourceKey> *const keys =
        @[NSURLIsRegularFileKey, NSURLIsDirectoryKey, NSURLIsSymbolicLinkKey, NSURLFileSizeKey, NSURLVolumeIsLocalKey];
    NSMutableArray<NSURL *> *const files = [[NSMutableArray alloc] init];
    NSMutableArray<NSURL *> *const placeholders = [[NSMutableArray alloc] init];
    for( NSURL *const url in _urls ) {
        if( _cancel_checker != nullptr && _cancel_checker() )
            return false;
        if( !url.isFileURL )
            return false;
        // Retry must inspect the current sources, not a cached NSURL snapshot from the previous attempt.
        [url removeAllCachedResourceValues];
        NSDictionary<NSURLResourceKey, id> *const values = [url resourceValuesForKeys:keys error:nil];
        if( !HasRequiredMetadata(values) ) {
            Log::Warn("Could not inspect a selected file for coordinated reading");
            return false;
        }
        if( [values[NSURLIsSymbolicLinkKey] boolValue] )
            continue;
        if( [values[NSURLIsRegularFileKey] boolValue] ) {
            if( [values[NSURLFileSizeKey] unsignedLongLongValue] == 0 )
                [placeholders addObject:url];
            else
                [files addObject:url];
        }
        else if( [values[NSURLIsDirectoryKey] boolValue] && [values[NSURLVolumeIsLocalKey] boolValue] ) {
            if( !FindEmptyFiles(url, placeholders, _cancel_checker) ) {
                if( _cancel_checker == nullptr || !_cancel_checker() )
                    Log::Warn("Could not inspect a selected folder for coordinated reading");
                return false;
            }
        }
    }

    constexpr NSUInteger max_batch = 256;
    for( NSUInteger first = 0; first < files.count; ) {
        const NSUInteger count = std::min(max_batch, files.count - first);
        if( !WaitForCoordinatedReading([files subarrayWithRange:NSMakeRange(first, count)], _cancel_checker) )
            return false;
        first += count;
    }

    // Start with a single placeholder and take more of them at once while the presenters respond quickly. A slow
    // response means that the contents was actually transferred, e.g. by an RDP client, so go back to one at a time
    // to not make it transfer lots of files simultaneously.
    NSUInteger batch = 1;
    for( NSUInteger first = 0; first < placeholders.count; ) {
        const NSUInteger count = std::min(batch, placeholders.count - first);
        const auto started = std::chrono::steady_clock::now();
        if( !WaitForCoordinatedReading([placeholders subarrayWithRange:NSMakeRange(first, count)], _cancel_checker) )
            return false;
        first += count;
        batch = std::chrono::steady_clock::now() - started < 100ms ? std::min<NSUInteger>(batch * 2, max_batch) : 1;
    }
    return true;
}

} // namespace nc::panel
