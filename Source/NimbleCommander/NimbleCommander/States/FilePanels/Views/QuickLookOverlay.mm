// Copyright (C) 2013-2022 Michael Kazakov. Subject to GNU General Public License version 3.
#include "QuickLookOverlay.h"
#include "../PanelController.h"
#include "../PanelView.h"
#include <Quartz/Quartz.h>
#include <Utility/NativeFSManager.h>
#include <Utility/SystemInformation.h>
#include <Base/dispatch_cpp.h>
#include <Utility/StringExtras.h>
#include <Utility/ExtensionLowercaseComparison.h>
#include <Utility/PathManip.h>
#include <Utility/ObjCpp.h>
#include "QuickLookVFSBridge.h"
#include <atomic>
#include <chrono>
#include <filesystem>
#include <sys/stat.h>

static const std::chrono::nanoseconds g_Delay = std::chrono::milliseconds{130};
static const std::chrono::nanoseconds g_NativeDebounceDelay = std::chrono::milliseconds{110};
static const std::chrono::nanoseconds g_RapidNativeScrubWindow = std::chrono::milliseconds{200};
static const auto g_HazardousExtensionsList = "filePanel.presentation.quickLookHazardousExtensionsList";

static dispatch_queue_t QuickLookVFSSerialQueue() noexcept
{
    static dispatch_queue_t q =
        dispatch_queue_create("com.magnumbytes.NimbleCommander.QuickLookVFS", DISPATCH_QUEUE_SERIAL);
    return q;
}

static bool IsOverlayPathUnderMount(std::string_view _path, std::string_view _mount) noexcept
{
    if( _path.empty() || _mount.empty() )
        return false;
    while( _mount.size() > 1 && _mount.back() == '/' )
        _mount.remove_suffix(1);
    if( _mount == "/" )
        return _path.starts_with('/');
    return _path == _mount ||
           (_path.size() > _mount.size() && _path.starts_with(_mount) && _path[_mount.size()] == '/');
}

// static NSImage *CaptureViewHierarcy(NSView *_view)
//{
//    if( _view.superview == nil )
//        return nil;
//    NSWindow *window = _view.window;
//    if( window == nil )
//        return nil;
//    NSScreen *screen = window.screen;
//    if( screen == nil )
//        return nil;
//
//    auto wnd_rc = [_view convertRect:_view.bounds toView:nil];
//    auto scr_rc = [_view.window convertRectToScreen:wnd_rc];
//    scr_rc.origin.y = screen.frame.size.height - scr_rc.origin.y - scr_rc.size.height;
//    auto win_num = static_cast<CGWindowID>(_view.window.windowNumber);
//    CGImageRef img =  CGWindowListCreateImage(scr_rc,
//                                       kCGWindowListOptionIncludingWindow,
//                                       win_num,
//                                       0);
//    NSImage *ns_img = [[NSImage alloc] initWithCGImage:img size:NSZeroSize];
//    return ns_img;
//};

@interface NCPanelQLOverlayWrapper : QLPreviewView

- (void)previewItem:(const std::filesystem::path &)_path
                 at:(const VFSHostPtr &)_host
          unixFlags:(uint32_t)_unix_flags
           hasFlags:(bool)_has_flags
           debounce:(bool)_debounce
     statusCallback:(void (^)(NSString *))_status_callback;
- (void)releaseIfUnderMount:(std::string_view)_mount_path;
- (void)clearPreview;

@end

@implementation NCPanelQLOverlayWrapper {
    std::string m_CurrentPath;
    std::filesystem::path m_PinnedVFSPath;
    VFSHostWeakPtr m_CurrentHost;
    uint32_t m_CurrentUnixFlags;
    bool m_CurrentHasFlags;
    // Shared with the background work, which must not retain this view: its last release has to happen on the
    // main thread.
    std::shared_ptr<std::atomic_bool> m_Closed;
    std::shared_ptr<std::atomic_ullong> m_CurrentTicket;
    nc::panel::QuickLookVFSBridge *m_Bridge;
    // It's a workaround for the macOS bug reported in FB9809109/FB5352643.
    bool m_Hazard;
    std::optional<nc::utility::ExtensionsLowercaseList> m_HazardousExtsList;
}

- (id)initWithFrame:(NSRect)frameRect
             bridge:(nc::panel::QuickLookVFSBridge &)_vfs_bridge
             config:(nc::config::Config &)_config
{
    self = [super initWithFrame:frameRect style:QLPreviewViewStyleNormal];
    if( self ) {
        m_Bridge = &_vfs_bridge;
        m_CurrentUnixFlags = 0;
        m_CurrentHasFlags = false;
        m_Closed = std::make_shared<std::atomic_bool>(false);
        m_Hazard = false;
        m_CurrentTicket = std::make_shared<std::atomic_ullong>(0);
        self.shouldCloseWithWindow = false;

        auto hazard_list = _config.GetString(g_HazardousExtensionsList);
        if( hazard_list != "*" ) {
            m_HazardousExtsList.emplace(hazard_list);
        }
    }
    return self;
}

- (BOOL)acceptsFirstResponder
{
    return false;
}

- (void)updatePinnedVFSURL:(NSURL *)_url
{
    std::filesystem::path next_path;
    if( _url != nil && _url.isFileURL ) {
        if( const char *const fs_rep = _url.fileSystemRepresentation )
            next_path = fs_rep;
    }
    if( next_path == m_PinnedVFSPath )
        return;
    if( !next_path.empty() && m_Bridge != nullptr )
        m_Bridge->PinPath(next_path);
    if( !m_PinnedVFSPath.empty() && m_Bridge != nullptr )
        m_Bridge->UnpinPath(m_PinnedVFSPath);
    m_PinnedVFSPath = std::move(next_path);
}

- (void)close
{
    if( m_Closed->exchange(true, std::memory_order_acq_rel) )
        return;
    m_CurrentTicket->fetch_add(1, std::memory_order_acq_rel);
    self.previewItem = nil;
    [self updatePinnedVFSURL:nil];
    [super close];
}

- (void)clearPreview
{
    dispatch_assert_main_queue();
    m_CurrentTicket->fetch_add(1, std::memory_order_acq_rel);
    m_CurrentPath.clear();
    m_CurrentHost.reset();
    m_CurrentUnixFlags = 0;
    m_CurrentHasFlags = false;
    m_Hazard = false;
    if( !m_Closed->load(std::memory_order_acquire) )
        self.previewItem = nil;
    [self updatePinnedVFSURL:nil];
}

- (void)releaseIfUnderMount:(std::string_view)_mount_path
{
    dispatch_assert_main_queue();
    // The item still on screen can differ from the latest (debounced, still pending) request.
    if( NSURL *const shown = nc::objc_cast<NSURL>(self.previewItem); shown != nil && shown.isFileURL ) {
        if( const char *const shown_path = shown.fileSystemRepresentation;
            shown_path != nullptr && IsOverlayPathUnderMount(shown_path, _mount_path) ) {
            self.previewItem = nil;
            m_Hazard = false;
        }
    }
    const auto host = m_CurrentHost.lock();
    if( !host || !host->IsNativeFS() )
        return;
    if( IsOverlayPathUnderMount(m_CurrentPath, _mount_path) ) {
        [self clearPreview];
    }
}

- (void)viewDidMoveToSuperview
{
    [super viewDidMoveToSuperview];

    if( self.superview == nil )
        [self close];
}

- (void)previewItem:(const std::filesystem::path &)_path
                 at:(const VFSHostPtr &)_host
          unixFlags:(uint32_t)_unix_flags
           hasFlags:(bool)_has_flags
           debounce:(bool)_debounce
     statusCallback:(void (^)(NSString *))_status_callback
{
    dispatch_assert_main_queue();

    if( m_Closed->load(std::memory_order_acquire) )
        return;

    if( !_host || _path.empty() ) {
        [self clearPreview];
        return;
    }

    if( _path == m_CurrentPath && _host == m_CurrentHost.lock() && _has_flags == m_CurrentHasFlags &&
        (!_has_flags || _unix_flags == m_CurrentUnixFlags) )
        return;

    if( m_Hazard ) {
        self.previewItem = nil;
        m_Hazard = false;
    }

    m_CurrentPath = _path;
    m_CurrentHost = _host;
    m_CurrentUnixFlags = _unix_flags;
    m_CurrentHasFlags = _has_flags;
    const uint64_t ticket =
        m_CurrentTicket->fetch_add(1, std::memory_order_acq_rel) + 1; // Discard any previous request

    if( _host->IsNativeFS() )
        [self doNativeNative:_path
                      ticket:ticket
                   unixFlags:_unix_flags
                    hasFlags:_has_flags
                    debounce:_debounce
              statusCallback:_status_callback];
    else
        [self doVFSPreview:_path host:_host ticket:ticket statusCallback:_status_callback];
}

- (void)commitNativeURL:(NSURL *)_url forPath:(const std::filesystem::path &)_path isVFS:(bool)_is_vfs
{
    dispatch_assert_main_queue();
    if( m_Closed->load(std::memory_order_acquire) )
        return;
    [self updatePinnedVFSURL:_is_vfs ? _url : nil];
    self.previewItem = _url;
    if( _url != nil && [self isHazardousPath:_path] ) {
        m_Hazard = true;
    }
}

- (void)doNativeNative:(const std::filesystem::path &)_path
                ticket:(uint64_t)_ticket
             unixFlags:(uint32_t)_unix_flags
              hasFlags:(bool)_has_flags
              debounce:(bool)_debounce
        statusCallback:(void (^)(NSString *))_status_callback
{
    if( _has_flags && (_unix_flags & SF_DATALESS) != 0 ) {
        [self commitNativeURL:nil forPath:_path isVFS:false];
        if( _status_callback )
            _status_callback(NSLocalizedString(@"Cloud-only file (not downloaded locally).",
                                               "QuickLook status for dataless cloud file"));
        return;
    }

    if( !_debounce && _has_flags ) {
        if( _status_callback )
            _status_callback(nil);
        if( const auto path = [NSString stringWithUTF8StdString:_path] ) {
            [self commitNativeURL:[NSURL fileURLWithPath:path] forPath:_path isVFS:false];
        }
        return;
    }

    __weak NCPanelQLOverlayWrapper *const weak_self = self;
    const auto closed = m_Closed;
    const auto ticket_ref = m_CurrentTicket;
    auto check_and_commit = [weak_self, closed, ticket_ref, _path, _ticket, _has_flags, _unix_flags, _status_callback] {
        if( closed->load(std::memory_order_acquire) || _ticket != ticket_ref->load(std::memory_order_acquire) )
            return;

        uint32_t flags = _unix_flags;
        if( !_has_flags ) {
            struct stat st{};
            if( ::lstat(_path.c_str(), &st) == 0 )
                flags = st.st_flags;
        }
        const bool dataless = (flags & SF_DATALESS) != 0;
        dispatch_to_main_queue([weak_self, closed, ticket_ref, _path, _ticket, dataless, _status_callback] {
            if( closed->load(std::memory_order_acquire) || _ticket != ticket_ref->load(std::memory_order_acquire) )
                return;
            NCPanelQLOverlayWrapper *const main_me = weak_self;
            if( main_me == nil )
                return;
            if( dataless ) {
                [main_me commitNativeURL:nil forPath:_path isVFS:false];
                if( _status_callback )
                    _status_callback(NSLocalizedString(@"Cloud-only file (not downloaded locally).",
                                                       "QuickLook status for dataless cloud file"));
                return;
            }
            if( _status_callback )
                _status_callback(nil);
            if( const auto ns_path = [NSString stringWithUTF8StdString:_path] ) {
                [main_me commitNativeURL:[NSURL fileURLWithPath:ns_path] forPath:_path isVFS:false];
            }
        });
    };

    const auto q = dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0);
    if( _debounce )
        dispatch_after(g_NativeDebounceDelay, q, std::move(check_and_commit));
    else
        dispatch_async(q, std::move(check_and_commit));
}

- (void)doVFSPreview:(const std::filesystem::path &)_path
                host:(const VFSHostPtr &)_host
              ticket:(uint64_t)_ticket
      statusCallback:(void (^)(NSString *))_status_callback
{
    __weak NCPanelQLOverlayWrapper *const weak_self = self;
    const auto closed = m_Closed;
    const auto ticket_ref = m_CurrentTicket;
    nc::panel::QuickLookVFSBridge *const bridge = m_Bridge;
    // Debounce expensive VFS extractions (130 ms) and serialize them on a single-flight queue so rapid
    // scrubbing never spawns competing archive/SFTP extractions.
    dispatch_after(
        g_Delay,
        QuickLookVFSSerialQueue(),
        [weak_self, closed, ticket_ref, bridge, _path, _host, _ticket, _status_callback] {
            const auto is_cancelled = [&] {
                return closed->load(std::memory_order_acquire) ||
                       _ticket != ticket_ref->load(std::memory_order_acquire);
            };
            if( is_cancelled() )
                return;

            NSURL *const url = bridge->FetchItem(_path, *_host, is_cancelled);

            if( is_cancelled() )
                return;

            dispatch_to_main_queue([weak_self, closed, ticket_ref, _path, _ticket, url, _status_callback] {
                if( closed->load(std::memory_order_acquire) || _ticket != ticket_ref->load(std::memory_order_acquire) )
                    return;
                NCPanelQLOverlayWrapper *const main_me = weak_self;
                if( main_me == nil )
                    return;
                [main_me commitNativeURL:url forPath:_path isVFS:true];
                if( _status_callback ) {
                    _status_callback(url == nil
                                         ? NSLocalizedString(@"Preview unavailable for this remote or archive item.",
                                                             "QuickLook status when VFS preview cannot be extracted")
                                         : nil);
                }
            });
        });
}

- (bool)isHazardousPath:(const std::filesystem::path &)_path
{
    if( m_HazardousExtsList == std::nullopt )
        return true;
    return m_HazardousExtsList->contains(nc::utility::PathManip::Extension(_path.native()));
}

@end

@implementation NCPanelQLOverlay {
    NCPanelQLOverlayWrapper *m_QL;
    NSTextField *m_StatusLabel;
    nc::panel::QuickLookVFSBridge *m_Bridge;
    nc::config::Config *m_Config;
    std::chrono::steady_clock::time_point m_LastPreviewActivityTime;
    bool m_Closed;
}

- (instancetype)initWithFrame:(NSRect)frameRect
                       bridge:(nc::panel::QuickLookVFSBridge &)_vfs_bridge
                       config:(nc::config::Config &)_config
{
    self = [super initWithFrame:frameRect];
    if( self ) {
        m_Bridge = &_vfs_bridge;
        m_Config = &_config;
        m_LastPreviewActivityTime = {};
        m_Closed = false;
        [self createQLView];

        NSString *const unmount_notif =
            [[NSString alloc] initWithBytes:nc::utility::NativeFSManager::VolumeWillUnmountNotification.data()
                                     length:nc::utility::NativeFSManager::VolumeWillUnmountNotification.size()
                                   encoding:NSUTF8StringEncoding];
        [NSNotificationCenter.defaultCenter addObserver:self
                                               selector:@selector(volumeWillUnmount:)
                                                   name:unmount_notif
                                                 object:nil];
    }
    return self;
}

- (id)initWithFrame:(NSRect) [[maybe_unused]] _frame_rect
{
    assert(0);
    return nil;
}

- (void)dealloc
{
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (void)shutdownPreviewResources
{
    m_Closed = true;
    [m_QL close];
}

- (void)volumeWillUnmount:(NSNotification *)_notification
{
    dispatch_assert_main_queue();
    NSString *const mount_ns = _notification.userInfo[@"path"];
    if( mount_ns == nil )
        return;
    const std::string mount_path = mount_ns.fileSystemRepresentationSafe;
    [m_QL releaseIfUnderMount:mount_path];
}

- (void)viewDidMoveToSuperview
{
    [super viewDidMoveToSuperview];
    if( self.superview == nil )
        [self shutdownPreviewResources];
}

- (void)createQLView
{
    if( m_QL ) {
        [m_QL removeFromSuperviewWithoutNeedingDisplay];
        m_QL = nil;
    }

    auto ql = [[NCPanelQLOverlayWrapper alloc] initWithFrame:self.frame bridge:*m_Bridge config:*m_Config];
    ql.translatesAutoresizingMaskIntoConstraints = false;
    [self addSubview:ql];

    NSDictionary *views = NSDictionaryOfVariableBindings(ql);
    [self addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"|-(==0)-[ql]-(==0)-|"
                                                                 options:0
                                                                 metrics:nil
                                                                   views:views]];
    [self addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"V:|-(==0)-[ql]-(==0)-|"
                                                                 options:0
                                                                 metrics:nil
                                                                   views:views]];

    m_QL = ql;
}

- (void)setStatusMessage:(NSString *)_message
{
    if( _message.length == 0 ) {
        if( m_StatusLabel )
            m_StatusLabel.hidden = true;
        return;
    }
    if( m_StatusLabel == nil ) {
        m_StatusLabel = [NSTextField labelWithString:@""];
        m_StatusLabel.translatesAutoresizingMaskIntoConstraints = false;
        m_StatusLabel.alignment = NSTextAlignmentCenter;
        m_StatusLabel.textColor = NSColor.secondaryLabelColor;
        m_StatusLabel.lineBreakMode = NSLineBreakByWordWrapping;
        m_StatusLabel.maximumNumberOfLines = 0;
        [self addSubview:m_StatusLabel];
        [NSLayoutConstraint activateConstraints:@[
            [m_StatusLabel.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
            [m_StatusLabel.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [m_StatusLabel.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.leadingAnchor constant:24.],
            [m_StatusLabel.trailingAnchor constraintLessThanOrEqualToAnchor:self.trailingAnchor constant:-24.],
        ]];
    }
    m_StatusLabel.stringValue = _message;
    m_StatusLabel.hidden = false;
}

- (void)previewVFSItem:(const nc::vfs::VFSPath &)_path forPanel:(PanelController *)_panel
{
    dispatch_assert_main_queue();

    if( m_Closed )
        return;

    if( !_path ) {
        [m_QL clearPreview];
        [self setStatusMessage:nil];
        return;
    }

    const auto now = std::chrono::steady_clock::now();
    const bool rapid_native_scrub = now - m_LastPreviewActivityTime < g_RapidNativeScrubWindow;
    m_LastPreviewActivityTime = now;

    uint32_t unix_flags = 0;
    bool has_flags = false;
    if( _panel != nil ) {
        const auto item = _panel.view.item;
        if( item && item.Host() == _path.Host() && item.Path() == _path.Path() ) {
            unix_flags = item.UnixFlags();
            has_flags = true;
        }
    }

    __weak NCPanelQLOverlay *const weak_overlay = self;
    [m_QL previewItem:_path.Path()
                    at:_path.Host()
             unixFlags:unix_flags
              hasFlags:has_flags
              debounce:rapid_native_scrub
        statusCallback:^(NSString *_status) {
          if( NCPanelQLOverlay *const overlay = weak_overlay )
              [overlay setStatusMessage:_status];
        }];
}

- (BOOL)acceptsFirstResponder
{
    return false;
}

- (BOOL)isOpaque
{
    return true;
}

- (void)drawRect:(NSRect)dirtyRect
{
    if( self.window.isKeyWindow ) {
        [NSColor.windowBackgroundColor set];
        NSRectFill(dirtyRect);
    }
    else {
        NSDrawWindowBackground(dirtyRect);
    }
}

- (void)viewWillMoveToWindow:(NSWindow *)_wnd
{
    [super viewWillMoveToWindow:_wnd];

    if( !_wnd )
        return;
    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(windowKeyChanged)
                                               name:NSWindowDidBecomeKeyNotification
                                             object:_wnd];
    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(windowKeyChanged)
                                               name:NSWindowDidResignKeyNotification
                                             object:_wnd];
}

- (void)windowKeyChanged
{
    self.needsDisplay = true;
}

@end
