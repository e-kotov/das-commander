// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "QuickLookHost.h"
#include <Viewer/PreviewPool.h>
#include <Base/dispatch_cpp.h>
#include <Quartz/Quartz.h>
#include <QuartzCore/QuartzCore.h>
#include <QuickLookThumbnailing/QuickLookThumbnailing.h>
#include <algorithm>

os_log_t NCViewerPreviewTimingLog()
{
    static const os_log_t log = os_log_create("pro.ekotov.dascommander", "PreviewTiming");
    return log;
}

namespace {

constexpr NSTimeInterval g_ContentPollInterval = 0.004;
constexpr CFTimeInterval g_ContentWaitLimit = 3.0;
// A preview that appears sooner than this needs no placeholder.
constexpr CFTimeInterval g_PlaceholderDelay = 0.05;

// Debug switch for checking the placeholder on screen: hand the file to Quick Look this many
// milliseconds late, so the thumbnail stays up long enough to see.
NSTimeInterval DebugPreviewDelay()
{
    return [NSUserDefaults.standardUserDefaults doubleForKey:@"ViewerPreviewDebugDelayMs"] / 1000.;
}

} // namespace

@implementation NCViewerQuickLookHost {
    QLPreviewView *m_Preview;
    // The file as it was when m_Preview started loading it.
    std::optional<nc::viewer::ultra::FileIdentity> m_PreviewFile;
    NSImageView *m_Placeholder;
    NSURL *m_Item;
    NSTimer *m_ContentTimer;
    QLThumbnailGenerationRequest *m_Thumbnail;
    CFTimeInterval m_ItemShownAt;
    uint64_t m_Ticket;
    // Changes when the wait for an item's content ends, so a late thumbnail can't appear afterwards.
    uint64_t m_PlaceholderTicket;
    bool m_ContentShown;
}

- (instancetype)initWithFrame:(NSRect)_frame
{
    self = [super initWithFrame:_frame];
    if( self )
        self.translatesAutoresizingMaskIntoConstraints = false;
    return self;
}

- (void)dealloc
{
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [m_ContentTimer invalidate];
    if( m_Thumbnail )
        [QLThumbnailGenerator.sharedGenerator cancelRequest:m_Thumbnail];
}

- (NSURL *)item
{
    return m_Item;
}

- (void)setItem:(NSURL *)_item
{
    m_Item = _item;
    if( self.isActive )
        [self showItem];
}

- (void)viewWillMoveToWindow:(NSWindow *)_new_window
{
    if( self.window && _new_window != self.window ) {
        [NSNotificationCenter.defaultCenter removeObserver:self name:nil object:self.window];
        if( self.isActive )
            [self dropPreview];
    }
    if( _new_window && _new_window != self.window ) {
        NSNotificationCenter *const center = NSNotificationCenter.defaultCenter;
        [center addObserver:self
                   selector:@selector(windowWillClose:)
                       name:NSWindowWillCloseNotification
                     object:_new_window];
        for( NSNotificationName name in
             @[NSWindowDidBecomeKeyNotification, NSWindowDidChangeOcclusionStateNotification] )
            [center addObserver:self selector:@selector(windowMayHaveReappeared:) name:name object:_new_window];
    }
    [super viewWillMoveToWindow:_new_window];
}

// The Quick Look view is handed over here rather than closed by the window: a view closed by its window
// aborts when closed again on removal.
- (void)windowWillClose:(NSNotification *) [[maybe_unused]] _notification
{
    if( self.isActive )
        [self dropPreview];
}

// A closed window can be shown again with this view still in it.
- (void)windowMayHaveReappeared:(NSNotification *) [[maybe_unused]] _notification
{
    if( !self.isActive && self.window.isVisible )
        [self makePreview];
}

- (void)viewDidMoveToWindow
{
    [super viewDidMoveToWindow];
    if( self.window && !self.isActive )
        [self makePreview];
}

- (void)makePreview
{
    // The preview stays transparent until its content arrives, so the placeholder shows through it.
    m_Placeholder = [[NSImageView alloc] initWithFrame:self.bounds];
    m_Placeholder.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    // Quick Look fits images to the view, scaling small ones up: match it so the hand-over doesn't jump.
    m_Placeholder.imageScaling = NSImageScaleProportionallyUpOrDown;
    m_Placeholder.imageAlignment = NSImageAlignCenter;
    m_Placeholder.hidden = true;
    [self addSubview:m_Placeholder];
    [self showItem];
}

- (void)dropPreview
{
    [self releasePreview];
    [m_Placeholder removeFromSuperview];
    m_Placeholder = nil;
}

// Hands the Quick Look view to UltraViewer's pool, which keeps a slow preview for later or closes it.
// Still in the window here: closing it after removal aborts.
- (void)releasePreview
{
    [self stopWaitingForContent];
    if( !m_Preview )
        return;
    if( m_PreviewFile ) {
        [NCViewerPreviewPool.shared keepPreview:m_Preview of:*m_PreviewFile];
    }
    else {
        [m_Preview close];
        [m_Preview removeFromSuperview];
    }
    m_Preview = nil;
    m_PreviewFile.reset();
}

// In a window and showing previews.
- (bool)isActive
{
    return m_Placeholder != nil;
}

- (void)showItem
{
    [self releasePreview];
    const auto ticket = ++m_Ticket;
    m_ContentShown = false;
    // This Viewer loads the file itself; a background load queued for it would only duplicate the work.
    [NCViewerPreviewPool.shared cancelPending];
    if( !m_Item )
        return;
    m_ItemShownAt = CACurrentMediaTime();
    // A preview held back for debugging is never kept: it would be kept before it is given its file.
    if( DebugPreviewDelay() > 0 || ![NCViewerPreviewPool.shared mayKeep:m_Item] ) {
        [self presentItemOf:std::nullopt ticket:ticket];
        return;
    }
    // Only for files whose preview could be kept, the file's attributes are read to find a kept preview,
    // away from the main queue: the file may be on a slow network volume.
    NSURL *const item = m_Item;
    __weak NCViewerQuickLookHost *const weak_self = self;
    dispatch_async(dispatch_get_global_queue(NCViewerPreviewPool.shared.loadingQOS, 0), [item, weak_self, ticket] {
        auto file = NCViewerFileIdentity(item);
        dispatch_to_main_queue([weak_self, ticket, file = std::move(file)] {
            NCViewerQuickLookHost *const host = weak_self;
            if( host && host->m_Ticket == ticket && host.isActive )
                [host presentItemOf:file ticket:ticket];
        });
    });
}

// Shows m_Item from its kept preview if there is one, otherwise from a new one, which is kept afterwards
// if _file is known.
- (void)presentItemOf:(const std::optional<nc::viewer::ultra::FileIdentity> &)_file ticket:(uint64_t)_ticket
{
    m_PreviewFile = _file;
    QLPreviewView *const kept = m_PreviewFile ? [NCViewerPreviewPool.shared takePreviewOf:*m_PreviewFile] : nil;
    m_Preview = kept ?: [[QLPreviewView alloc] initWithFrame:self.bounds style:QLPreviewViewStyleNormal];
    m_Preview.frame = self.bounds;
    m_Preview.shouldCloseWithWindow = false;
    m_Preview.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    m_Preview.hidden = false;
    [self addSubview:m_Preview];
    // A kept preview may still be loading; the thumbnail only shows if its content takes a while.
    [self requestPlaceholder];
    if( !kept ) {
        if( m_PreviewFile )
            [NCViewerPreviewPool.shared loadStartedFor:*m_PreviewFile];
        if( const NSTimeInterval delay = DebugPreviewDelay(); delay > 0 ) {
            __weak NCViewerQuickLookHost *const weak_self = self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, static_cast<int64_t>(delay * NSEC_PER_SEC)),
                           dispatch_get_main_queue(),
                           ^{
                             NCViewerQuickLookHost *const host = weak_self;
                             if( host && host->m_Ticket == _ticket )
                                 host->m_Preview.previewItem = host->m_Item;
                           });
        }
        else {
            m_Preview.previewItem = m_Item;
        }
    }
    __weak NCViewerQuickLookHost *const weak_self = self;
    m_ContentTimer = [NSTimer timerWithTimeInterval:g_ContentPollInterval
                                            repeats:true
                                              block:^(NSTimer *) {
                                                [weak_self checkForContent];
                                              }];
    [NSRunLoop.currentRunLoop addTimer:m_ContentTimer forMode:NSRunLoopCommonModes];
}

- (void)requestPlaceholder
{
    const NSSize size = self.bounds.size;
    if( size.width < 1 || size.height < 1 )
        return;
    const auto ticket = m_PlaceholderTicket;
    const CGFloat scale = self.window ? self.window.backingScaleFactor : 2.;
    m_Thumbnail = [[QLThumbnailGenerationRequest alloc]
          initWithFileAtURL:m_Item
                       size:size
                      scale:scale
        representationTypes:QLThumbnailGenerationRequestRepresentationTypeThumbnail];
    __weak NCViewerQuickLookHost *const weak_self = self;
    [QLThumbnailGenerator.sharedGenerator
        generateBestRepresentationForRequest:m_Thumbnail
                           completionHandler:^(QLThumbnailRepresentation *_thumbnail, NSError *) {
                             NSImage *const image = _thumbnail.NSImage;
                             if( !image )
                                 return;
                             dispatch_async(dispatch_get_main_queue(), ^{
                               [weak_self placeholderArrived:image ticket:ticket];
                             });
                           }];
}

- (void)placeholderArrived:(NSImage *)_image ticket:(uint64_t)_ticket
{
    if( _ticket != m_PlaceholderTicket || m_ContentShown || !m_Placeholder )
        return;
    m_Thumbnail = nil;
    m_Placeholder.image = _image;
    const CFTimeInterval wait = g_PlaceholderDelay - (CACurrentMediaTime() - m_ItemShownAt);
    if( wait <= 0 ) {
        [self revealPlaceholder:_ticket];
        return;
    }
    __weak NCViewerQuickLookHost *const weak_self = self;
    dispatch_after(
        dispatch_time(DISPATCH_TIME_NOW, static_cast<int64_t>(wait * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
          [weak_self revealPlaceholder:_ticket];
        });
}

- (void)revealPlaceholder:(uint64_t)_ticket
{
    if( _ticket != m_PlaceholderTicket || m_ContentShown || !m_Placeholder.image )
        return;
    m_Placeholder.hidden = false;
    os_log_debug(NCViewerPreviewTimingLog(),
                 "t=%.3f placeholder %{public}s after %.1f ms",
                 CACurrentMediaTime() * 1000.,
                 m_Item.lastPathComponent.UTF8String,
                 (CACurrentMediaTime() - m_ItemShownAt) * 1000.);
}

- (void)checkForContent
{
    // Quick Look adds the drawn preview, local or remote, to its container view once it's ready.
    NSView *const container = m_Preview.subviews.firstObject;
    const CFTimeInterval elapsed = CACurrentMediaTime() - m_ItemShownAt;
    if( container.subviews.count > 0 ) {
        os_log_debug(NCViewerPreviewTimingLog(),
                     "t=%.3f content %{public}s after %.1f ms",
                     CACurrentMediaTime() * 1000.,
                     m_Item.lastPathComponent.UTF8String,
                     elapsed * 1000.);
        m_ContentShown = true;
        [self stopWaitingForContent];
    }
    else if( elapsed > g_ContentWaitLimit ) {
        [self stopWaitingForContent];
    }
}

// Also hides the placeholder: once the preview is there, a thumbnail would show through
// transparent content such as a PNG with an alpha channel.
- (void)stopWaitingForContent
{
    [m_ContentTimer invalidate];
    m_ContentTimer = nil;
    ++m_PlaceholderTicket;
    if( m_Thumbnail ) {
        [QLThumbnailGenerator.sharedGenerator cancelRequest:m_Thumbnail];
        m_Thumbnail = nil;
    }
    m_Placeholder.hidden = true;
    m_Placeholder.image = nil;
}

@end
