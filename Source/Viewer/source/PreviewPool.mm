// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include <Viewer/PreviewPool.h>
#include <Viewer/PreviewTiming.h>
#include <Viewer/FileTypeMode.h>
#include <Config/Config.h>
#include <Base/dispatch_cpp.h>
#include <QuartzCore/QuartzCore.h>
#include <os/log.h>
#include <sys/stat.h>
#include <chrono>
#include <string>
#include <unordered_map>

using namespace nc::viewer::ultra;

std::optional<FileIdentity> NCViewerFileIdentity(NSURL *_file)
{
    if( !_file.isFileURL )
        return std::nullopt;
    const char *const path = _file.fileSystemRepresentation;
    struct stat st;
    if( !path || stat(path, &st) != 0 || !S_ISREG(st.st_mode) )
        return std::nullopt;
    return FileIdentity{.path = path,
                        .modified_ns =
                            (static_cast<int64_t>(st.st_mtimespec.tv_sec) * 1'000'000'000) + st.st_mtimespec.tv_nsec,
                        .size = static_cast<uint64_t>(st.st_size),
                        .device = static_cast<uint64_t>(st.st_dev)};
}

namespace {

using Clock = std::chrono::steady_clock;

// Kept views are checked for expiry this often while there are any.
constexpr NSTimeInterval g_ExpiryCheckInterval = 60.;

os_log_t TimingLog()
{
    static const os_log_t log = os_log_create("pro.ekotov.dascommander", "PreviewTiming");
    return log;
}

bool IsUserEvent(NSEvent *_event)
{
    switch( _event.type ) {
        case NSEventTypeKeyDown:
        case NSEventTypeLeftMouseDown:
        case NSEventTypeLeftMouseUp:
        case NSEventTypeRightMouseDown:
        case NSEventTypeOtherMouseDown:
            return true;
        default:
            return false;
    }
}

PreviewKind KindOf(const FileIdentity &_file)
{
    return PreviewKindFor(_file.path, _file.size);
}

} // namespace

@implementation NCViewerPreviewPool {
    nc::config::Config *m_Config;
    std::vector<nc::config::Token> m_Observations;
    // Holds kept views. It is never shown: Quick Look loads and draws in it all the same.
    NSWindow *m_Window;
    KeptPreviews m_Kept;
    struct Kept {
        QLPreviewView *view;
        std::string path;
    };
    std::unordered_map<uint64_t, Kept> m_Views;
    uint64_t m_NextId;
    uint64_t m_Ticket;
    std::optional<Clock::time_point> m_LastBookLoad;
    NSTimer *m_ExpiryTimer;
    dispatch_source_t m_MemoryPressure;
}

+ (NCViewerPreviewPool *)shared
{
    static NCViewerPreviewPool *const pool = [NCViewerPreviewPool new];
    return pool;
}

- (instancetype)init
{
    self = [super init];
    if( !self )
        return nil;
    __weak NCViewerPreviewPool *const weak_self = self;

    m_MemoryPressure = dispatch_source_create(DISPATCH_SOURCE_TYPE_MEMORYPRESSURE,
                                              0,
                                              DISPATCH_MEMORYPRESSURE_WARN | DISPATCH_MEMORYPRESSURE_CRITICAL,
                                              dispatch_get_main_queue());
    dispatch_source_set_event_handler(m_MemoryPressure, ^{
      [weak_self dropAll:"memory pressure"];
    });
    dispatch_resume(m_MemoryPressure);

    [NSWorkspace.sharedWorkspace.notificationCenter addObserver:self
                                                       selector:@selector(volumeWillUnmount:)
                                                           name:NSWorkspaceWillUnmountNotification
                                                         object:nil];
    // Posted on any thread.
    [NSNotificationCenter.defaultCenter addObserverForName:NSProcessInfoPowerStateDidChangeNotification
                                                    object:nil
                                                     queue:NSOperationQueue.mainQueue
                                                usingBlock:^(NSNotification *) {
                                                  [weak_self settingsChanged];
                                                }];
    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(windowWillClose:)
                                               name:NSWindowWillCloseNotification
                                             object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(appWillTerminate:)
                                               name:NSApplicationWillTerminateNotification
                                             object:nil];
    return self;
}

- (void)useConfig:(nc::config::Config &)_config
{
    dispatch_assert_main_queue();
    if( m_Config == &_config )
        return;
    m_Config = &_config;
    m_Observations.clear();
    __weak NCViewerPreviewPool *const weak_self = self;
    const auto changed = [weak_self] { dispatch_to_main_queue([weak_self] { [weak_self settingsChanged]; }); };
    for( const char *const key : {KeptPreviewsKey, InLowPowerModeKey} )
        m_Observations.push_back(_config.Observe(key, changed));
}

- (qos_class_t)loadingQOS
{
    dispatch_assert_main_queue();
    return m_Config ? nc::viewer::LoadingQOS(*m_Config) : QOS_CLASS_USER_INITIATED;
}

- (size_t)capacity
{
    if( !m_Config )
        return 0;
    if( !AllowedInPowerState(NSProcessInfo.processInfo.lowPowerModeEnabled, m_Config->GetBool(InLowPowerModeKey)) )
        return 0;
    return static_cast<size_t>(
        EffectiveKeptPreviews(m_Config->GetInt(KeptPreviewsKey), NSProcessInfo.processInfo.physicalMemory));
}

- (void)settingsChanged
{
    [self drop:m_Kept.Trim(self.capacity) reason:"settings"];
}

- (NSWindow *)window
{
    if( !m_Window ) {
        m_Window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 800, 1000)
                                               styleMask:NSWindowStyleMaskBorderless
                                                 backing:NSBackingStoreBuffered
                                                   defer:false];
        m_Window.releasedWhenClosed = false;
        m_Window.excludedFromWindowsMenu = true;
    }
    return m_Window;
}

- (QLPreviewView *)takePreviewOf:(const FileIdentity &)_file
{
    dispatch_assert_main_queue();
    const auto taken = m_Kept.Take(_file, Clock::now(), KeptPreviewIdleLimit);
    if( taken.stale )
        [self drop:{*taken.stale} reason:"file changed"];
    if( !taken.match )
        return nil;
    const auto it = m_Views.find(*taken.match);
    if( it == m_Views.end() )
        return nil;
    QLPreviewView *const view = it->second.view;
    m_Views.erase(it);
    [view removeFromSuperview];
    os_log_debug(TimingLog(), "t=%.3f kept preview used %{public}s", CACurrentMediaTime() * 1000., _file.path.c_str());
    return view;
}

- (void)keepPreview:(QLPreviewView *)_view of:(const FileIdentity &)_file
{
    dispatch_assert_main_queue();
    if( !_view )
        return;
    const size_t capacity = self.capacity;
    if( capacity == 0 || KindOf(_file) == PreviewKind::Fast ) {
        [self close:_view];
        return;
    }
    const uint64_t id = ++m_NextId;
    m_Views[id] = {.view = _view, .path = _file.path};
    [_view removeFromSuperview];
    _view.frame = self.window.contentView.bounds;
    [self.window.contentView addSubview:_view];
    [self drop:m_Kept.Keep(_file, id, Clock::now(), capacity) reason:"capacity"];
    [self scheduleExpiry];
}

- (bool)mayKeep:(NSURL *)_file
{
    const char *const path = _file.isFileURL ? _file.fileSystemRepresentation : nullptr;
    return path && self.capacity > 0 && PreviewKindFor(path, UINT64_MAX) != PreviewKind::Fast;
}

- (void)loadStartedFor:(const FileIdentity &)_file
{
    if( KindOf(_file) == PreviewKind::Book )
        m_LastBookLoad = Clock::now();
}

- (void)cursorMovedTo:(const VFSListingItem &)_item config:(nc::config::Config &)_config
{
    dispatch_assert_main_queue();
    [self useConfig:_config];
    const auto ticket = ++m_Ticket;
    if( !_item || !_item.IsReg() )
        return;
    const std::string path = _item.Path();
    if( PreviewKindFor(path, _item.Size()) == PreviewKind::Fast )
        return;
    const bool native_host = _item.Host()->IsNativeFS();
    const bool user_initiated = IsUserEvent(NSApp.currentEvent);
    // The state can change while waiting, so check again before each step.
    __weak NCViewerPreviewPool *const weak_self = self;
    auto eligible = [weak_self, path, native_host, user_initiated, ticket](const FileIdentity &_file) {
        NCViewerPreviewPool *const pool = weak_self;
        if( !pool || pool->m_Ticket != ticket || !pool->m_Config )
            return false;
        const auto &config = *pool->m_Config;
        return ShouldPreload(
            {.enabled = config.GetBool(PreparePreviewsKey),
             .low_power = NSProcessInfo.processInfo.lowPowerModeEnabled,
             .allowed_in_low_power = config.GetBool(InLowPowerModeKey),
             .native_host = native_host,
             .user_initiated = user_initiated,
             // Before the file's attributes are read, its identity is incomplete and matches nothing.
             .already_kept = pool->m_Kept.Holds(_file),
             .can_keep = pool.capacity > 0,
             .kind = KindOf(_file),
             // The mode set for the file type or extension; a mode remembered for one file isn't considered.
             .mode = nc::viewer::InitialFileTypeMode(config, path, std::nullopt),
             .since_last_book_load =
                 pool->m_LastBookLoad ? std::optional{Clock::now() - *pool->m_LastBookLoad} : std::nullopt});
    };
    // The listing's attributes are enough to rule a file out; the file's own are read once the cursor rests.
    const uint64_t listed_size = _item.Size();
    if( !eligible(FileIdentity{.path = path, .size = listed_size}) )
        return;

    dispatch_to_main_queue_after(RestDelay, [eligible, path, listed_size] {
        if( !eligible(FileIdentity{.path = path, .size = listed_size}) )
            return;
        // Reading the file's attributes can block on a network volume.
        dispatch_to_background([eligible, path] {
            NSURL *const url = [NSURL fileURLWithFileSystemRepresentation:path.c_str()
                                                              isDirectory:false
                                                            relativeToURL:nil];
            const auto file = NCViewerFileIdentity(url);
            if( !file )
                return;
            dispatch_to_main_queue([eligible, url, file = *file] {
                if( eligible(file) )
                    [NCViewerPreviewPool.shared preload:url of:file];
            });
        });
    });
}

- (void)cancelPending
{
    dispatch_assert_main_queue();
    ++m_Ticket;
}

- (void)preload:(NSURL *)_url of:(const FileIdentity &)_file
{
    QLPreviewView *const view = [[QLPreviewView alloc] initWithFrame:self.window.contentView.bounds
                                                               style:QLPreviewViewStyleNormal];
    view.shouldCloseWithWindow = false;
    view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [self.window.contentView addSubview:view];
    view.previewItem = _url;
    [self loadStartedFor:_file];
    os_log_debug(TimingLog(), "t=%.3f preload %{public}s", CACurrentMediaTime() * 1000., _file.path.c_str());
    // Hand it over as kept: a Viewer that opens the file now takes it, loaded or still loading.
    const uint64_t id = ++m_NextId;
    m_Views[id] = {.view = view, .path = _file.path};
    [self drop:m_Kept.Keep(_file, id, Clock::now(), self.capacity) reason:"capacity"];
    [self scheduleExpiry];
}

- (void)scheduleExpiry
{
    if( m_ExpiryTimer || m_Kept.Size() == 0 )
        return;
    __weak NCViewerPreviewPool *const weak_self = self;
    m_ExpiryTimer = [NSTimer scheduledTimerWithTimeInterval:g_ExpiryCheckInterval
                                                    repeats:true
                                                      block:^(NSTimer *) {
                                                        [weak_self expire];
                                                      }];
    m_ExpiryTimer.tolerance = 10.;
}

- (void)expire
{
    [self drop:m_Kept.Expire(Clock::now(), KeptPreviewIdleLimit) reason:"unused"];
    if( m_Kept.Size() == 0 ) {
        [m_ExpiryTimer invalidate];
        m_ExpiryTimer = nil;
    }
}

// Files are matched by their volume, not their path, so a file reached through a link is dropped too.
- (void)volumeWillUnmount:(NSNotification *)_notification
{
    [self cancelPending];
    NSURL *const volume = _notification.userInfo[NSWorkspaceVolumeURLKey];
    struct stat st;
    if( const char *const path = volume.fileSystemRepresentation; path && stat(path, &st) == 0 ) {
        const auto device = static_cast<uint64_t>(st.st_dev);
        [self drop:m_Kept.RemoveOnDevice(device) reason:"volume ejected"];
        // Other observers of the same notification (a Viewer letting go of its file) may hand a preview
        // of that volume to the pool after this one ran: look again once they all have.
        __weak NCViewerPreviewPool *const weak_self = self;
        dispatch_async(dispatch_get_main_queue(), ^{
          if( NCViewerPreviewPool *const me = weak_self )
              [me drop:me->m_Kept.RemoveOnDevice(device) reason:"volume ejected"];
        });
    }
    else { // Which views are on it is unknown: none may keep the volume busy.
        [self dropAll:"volume ejected"];
        __weak NCViewerPreviewPool *const weak_self = self;
        dispatch_async(dispatch_get_main_queue(), ^{
          [weak_self dropAll:"volume ejected"];
        });
    }
}

// A background load queued from a window that is closing is no longer wanted.
- (void)windowWillClose:(NSNotification *) [[maybe_unused]] _notification
{
    [self cancelPending];
}

- (void)appWillTerminate:(NSNotification *) [[maybe_unused]] _notification
{
    [self dropAll:"quit"];
}

- (void)dropAll:(const char *)_reason
{
    [self drop:m_Kept.Clear() reason:_reason];
}

- (void)drop:(const std::vector<uint64_t> &)_ids reason:(const char *)_reason
{
    for( const uint64_t id : _ids ) {
        const auto it = m_Views.find(id);
        if( it == m_Views.end() )
            continue;
        const Kept kept = std::move(it->second);
        m_Views.erase(it);
        os_log_debug(TimingLog(),
                     "t=%.3f kept preview dropped (%{public}s) %{public}s",
                     CACurrentMediaTime() * 1000.,
                     _reason,
                     kept.path.c_str());
        [self close:kept.view];
    }
}

// Quick Look leaks a preview unless it is closed, and aborts when it is closed outside a window.
- (void)close:(QLPreviewView *)_view
{
    if( _view.window )
        [_view close];
    else
        _view.previewItem = nil;
    [_view removeFromSuperview];
}

@end
