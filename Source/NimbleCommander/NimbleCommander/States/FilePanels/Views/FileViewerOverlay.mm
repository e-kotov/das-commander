// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "FileViewerOverlay.h"
#include "FolderBriefInfoView.h"
#include "../Helpers/FolderBriefInfo.h"
#include "../MainWindowFilePanelState.h"
#include "../PanelController.h"
#include <NimbleCommander/Bootstrap/AppDelegate+ViewerCreation.h>
#include <NimbleCommander/Bootstrap/Config.h>
#include <Panel/PanelData.h>
#include <Viewer/ViewerViewController.h>
#include <Viewer/PreviewTiming.h>
#include <Viewer/PreviewPool.h>
#include <Base/dispatch_cpp.h>
#include <QuartzCore/QuartzCore.h>
#include <chrono>
#include <optional>
#include <os/log.h>
#include <utility>

namespace {

using Clock = std::chrono::steady_clock;

// Show "Loading…" only for opens that take noticeably long, so quick steps don't flash it.
constexpr std::chrono::milliseconds g_LoadingLabelDelay{100};

// Debug switch for timing comparisons: always wait the debounce, as before the immediate open.
bool AlwaysDebounce()
{
    return [NSUserDefaults.standardUserDefaults boolForKey:@"ViewerFollowAlwaysDebounce"];
}

os_log_t TimingLog()
{
    static const os_log_t log = os_log_create("pro.ekotov.dascommander", "PreviewTiming");
    return log;
}

double NowMS()
{
    return CACurrentMediaTime() * 1000.;
}

} // namespace

@implementation NCFileViewerOverlay {
    NCViewerViewController *m_Viewer;
    NCFolderBriefInfoView *m_FolderPreview;
    NSStackView *m_Header;
    NSTextField *m_Title;
    NSTextField *m_Status;
    VFSHostPtr m_Host;
    std::string m_Path;
    uint64_t m_Request;
    bool m_Opening;
    // The newest step opens without waiting.
    bool m_RequestImmediate;
    // The last cursor move, including items the Viewer can't open.
    std::optional<Clock::time_point> m_LastStep;
    VFSHost *m_LastCursorHost;
    std::string m_LastCursorPath;
}

@synthesize sourcePanel = _sourcePanel;

- (instancetype)initWithPanel:(PanelController *)_panel
{
    self = [super initWithFrame:NSMakeRect(0, 0, 100, 100)];
    if( !self )
        return nil;
    _sourcePanel = _panel;

    m_Title = [NSTextField labelWithString:NSLocalizedString(@"Viewer", "Viewer panel title")];
    m_Title.lineBreakMode = NSLineBreakByTruncatingMiddle;
    [m_Title setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                      forOrientation:NSLayoutConstraintOrientationHorizontal];
    NSButton *const close = [NSButton
        buttonWithImage:[NSImage imageWithSystemSymbolName:@"xmark"
                                  accessibilityDescription:NSLocalizedString(@"Close Viewer", "Close the viewer panel")]
                 target:self
                 action:@selector(close:)];
    close.bordered = false;
    m_Header = [NSStackView stackViewWithViews:@[m_Title, close]];
    m_Header.edgeInsets = NSEdgeInsetsMake(2, 8, 2, 4);
    m_Header.distribution = NSStackViewDistributionFill;
    m_Header.translatesAutoresizingMaskIntoConstraints = false;
    [self addSubview:m_Header];

    m_Status = [NSTextField labelWithString:NSLocalizedString(@"Select a file to view", "Empty viewer panel")];
    m_Status.alignment = NSTextAlignmentCenter;
    m_Status.translatesAutoresizingMaskIntoConstraints = false;
    [self addSubview:m_Status];
    [NSLayoutConstraint activateConstraints:@[
        [m_Header.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [m_Header.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [m_Header.topAnchor constraintEqualToAnchor:self.topAnchor],
        [m_Status.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
        [m_Status.centerYAnchor constraintEqualToAnchor:self.centerYAnchor]
    ]];
    return self;
}

- (void)close:(id) [[maybe_unused]] _sender
{
    PanelController *const panel = self.sourcePanel;
    [panel.state toggleFileViewerForPanel:panel];
    [panel.state ActivatePanelByController:panel];
}

- (void)clearViewer
{
    if( !m_Viewer )
        return;
    [m_Viewer saveFileState];
    [m_Viewer.view removeFromSuperview];
    m_Viewer = nil;
}

- (void)previewItem:(const VFSListingItem &)_item
{
    const bool is_file = _item && _item.IsReg();
    const bool is_folder = !is_file && nc::panel::ShouldShowFolderBriefInfo(_item);
    const VFSHostPtr host = is_file || is_folder ? _item.Host() : nullptr;
    const std::string path = host ? _item.Path() : std::string{};
    const auto now = Clock::now();
    const auto since_previous_step =
        m_LastStep ? std::optional<std::chrono::nanoseconds>{now - *m_LastStep} : std::nullopt;
    VFSHost *const cursor_host = _item ? _item.Host().get() : nullptr;
    if( std::string cursor_path = _item ? _item.Path() : std::string{};
        cursor_host != m_LastCursorHost || cursor_path != m_LastCursorPath ) {
        m_LastCursorHost = cursor_host;
        m_LastCursorPath = std::move(cursor_path);
        m_LastStep = now;
    }
    // The Viewer opens files itself; a background load queued before it opened is no longer needed.
    [NCViewerPreviewPool.shared cancelPending];
    if( host == m_Host && path == m_Path && is_folder == (m_FolderPreview != nil) ) {
        if( is_folder )
            [self showFolder:_item];
        return;
    }

    m_Host = host;
    m_Path = path;
    ++m_Request;
    // Never show the previous file's content beside the new selection.
    [self clearViewer];
    if( !is_folder ) {
        [m_FolderPreview removeFromSuperview];
        m_FolderPreview = nil;
    }
    m_Status.hidden = false;
    if( !m_Host ) {
        m_Title.stringValue = NSLocalizedString(@"Viewer", "Viewer panel title");
        m_Status.stringValue = NSLocalizedString(@"Select a file to view", "Empty viewer panel");
        return;
    }

    m_Title.stringValue = _item.DisplayNameNS() ?: @"";
    if( is_folder ) {
        m_Status.hidden = true;
        [self showFolder:_item];
        return;
    }
    m_Status.stringValue = NSLocalizedString(@"Loading…", "Viewer panel loading state");
    m_Status.hidden = true;
    [self revealLoadingLabelLater];

    NSEvent *const event = NSApp.currentEvent;
    const bool key_repeat = event.type == NSEventTypeKeyDown && event.isARepeat;
    const auto delay = AlwaysDebounce() ? std::chrono::nanoseconds{nc::viewer::FollowDebounce}
                                        : nc::viewer::FollowOpenDelay({.native_host = m_Host->IsNativeFS(),
                                                                       .key_repeat = key_repeat,
                                                                       .since_previous_step = since_previous_step});
    m_RequestImmediate = delay == std::chrono::nanoseconds{0};
    os_log_debug(TimingLog(),
                 "t=%.3f step %{public}s wait %lld ms",
                 NowMS(),
                 m_Title.stringValue.UTF8String,
                 static_cast<long long>(std::chrono::duration_cast<std::chrono::milliseconds>(delay).count()));
    [self scheduleOpeningAfter:delay];
}

- (void)showFolder:(const VFSListingItem &)_item
{
    if( !m_FolderPreview ) {
        m_FolderPreview = [[NCFolderBriefInfoView alloc] initWithFrame:self.bounds];
        m_FolderPreview.translatesAutoresizingMaskIntoConstraints = false;
        [self addSubview:m_FolderPreview];
        [NSLayoutConstraint activateConstraints:@[
            [m_FolderPreview.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
            [m_FolderPreview.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
            [m_FolderPreview.topAnchor constraintEqualToAnchor:m_Header.bottomAnchor],
            [m_FolderPreview.bottomAnchor constraintEqualToAnchor:self.bottomAnchor]
        ]];
    }
    PanelController *const panel = self.sourcePanel;
    if( panel )
        [m_FolderPreview previewFolder:_item showHidden:panel.data.HardFiltering().show_hidden];
}

- (void)revealLoadingLabelLater
{
    const auto request = m_Request;
    __weak NCFileViewerOverlay *const weak_self = self;
    dispatch_to_main_queue_after(g_LoadingLabelDelay, [=] {
        NCFileViewerOverlay *const overlay = weak_self;
        if( overlay && request == overlay->m_Request && !overlay->m_Viewer )
            overlay->m_Status.hidden = false;
    });
}

- (void)scheduleOpeningAfter:(std::chrono::nanoseconds)_delay
{
    if( m_Opening || !m_Host || m_FolderPreview )
        return;
    if( _delay <= std::chrono::nanoseconds{0} ) {
        [self openRequestedFile];
        return;
    }
    const auto request = m_Request;
    __weak NCFileViewerOverlay *const weak_self = self;
    dispatch_to_main_queue_after(_delay, [=] {
        NCFileViewerOverlay *const overlay = weak_self;
        if( overlay && request == overlay->m_Request && !overlay->m_Opening )
            [overlay openRequestedFile];
    });
}

- (void)openRequestedFile
{
    m_Opening = true;
    os_log_debug(TimingLog(), "t=%.3f open %{public}s", NowMS(), m_Title.stringValue.UTF8String);
    const auto request = m_Request;
    NCViewerViewController *viewer = [NCAppDelegate.me makeViewerController];
    [viewer setFile:m_Path at:m_Host];
    __weak NCFileViewerOverlay *const weak_self = self;
    nc::viewer::DispatchLoading(GlobalConfig(), [viewer, weak_self, request]() mutable {
        const bool opened = [viewer performBackgroundOpening];
        // Release stale controllers on the main queue as well.
        dispatch_to_main_queue([viewer = std::exchange(viewer, nil), weak_self, request, opened] {
            NCFileViewerOverlay *const overlay = weak_self;
            if( overlay )
                [overlay finishOpening:viewer request:request opened:opened];
        });
    });
}

- (void)finishOpening:(NCViewerViewController *)_viewer request:(uint64_t)_request opened:(bool)_opened
{
    m_Opening = false;
    if( _request != m_Request ) {
        // The cursor moved on while this file was opening.
        const auto since_last_step = m_LastStep ? Clock::now() - *m_LastStep : std::chrono::nanoseconds{0};
        [self scheduleOpeningAfter:nc::viewer::FollowRetryDelay(m_RequestImmediate, since_last_step)];
        return;
    }
    if( !_opened ) {
        m_Status.stringValue = NSLocalizedString(@"Could not open this file", "Viewer panel open error");
        m_Status.hidden = false;
        return;
    }

    os_log_debug(TimingLog(), "t=%.3f opened %{public}s", NowMS(), m_Title.stringValue.UTF8String);
    [self clearViewer];
    m_Viewer = _viewer;
    NCViewerView *const view = [NCAppDelegate.me makeViewerWithFrame:self.bounds];
    view.translatesAutoresizingMaskIntoConstraints = false;
    [self addSubview:view];
    [NSLayoutConstraint activateConstraints:@[
        [view.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [view.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [view.topAnchor constraintEqualToAnchor:m_Header.bottomAnchor],
        [view.bottomAnchor constraintEqualToAnchor:self.bottomAnchor]
    ]];
    m_Viewer.view = view;
    m_Status.hidden = true;
    [m_Viewer show];
    os_log_debug(TimingLog(), "t=%.3f shown %{public}s", NowMS(), m_Title.stringValue.UTF8String);
}

- (bool)canSwitchViewerMode
{
    return m_Viewer != nil && m_Viewer.isOpened && m_Viewer.view.superview == self;
}

- (void)selectNextViewerMode
{
    if( self.canSwitchViewerMode )
        [m_Viewer selectNextViewerMode];
}

- (void)viewDidMoveToSuperview
{
    [super viewDidMoveToSuperview];
    if( self.superview == nil ) {
        ++m_Request;
        m_Host.reset();
        m_Path.clear();
        [self clearViewer];
        [m_FolderPreview removeFromSuperview];
        m_FolderPreview = nil;
    }
}

@end
