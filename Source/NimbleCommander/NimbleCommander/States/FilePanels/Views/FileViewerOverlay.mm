// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "FileViewerOverlay.h"
#include "../MainWindowFilePanelState.h"
#include "../PanelController.h"
#include <NimbleCommander/Bootstrap/AppDelegate+ViewerCreation.h>
#include <Viewer/ViewerViewController.h>
#include <Base/dispatch_cpp.h>
#include <utility>

@implementation NCFileViewerOverlay {
    NCViewerViewController *m_Viewer;
    NSStackView *m_Header;
    NSTextField *m_Title;
    NSTextField *m_Status;
    VFSHostPtr m_Host;
    std::string m_Path;
    uint64_t m_Request;
    bool m_Opening;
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
    const VFSHostPtr host = is_file ? _item.Host() : nullptr;
    const std::string path = is_file ? _item.Path() : std::string{};
    if( host == m_Host && path == m_Path )
        return;

    m_Host = host;
    m_Path = path;
    ++m_Request;
    [self clearViewer];
    m_Status.hidden = false;
    if( !m_Host ) {
        m_Title.stringValue = NSLocalizedString(@"Viewer", "Viewer panel title");
        m_Status.stringValue = NSLocalizedString(@"Select a file to view", "Empty viewer panel");
        return;
    }

    m_Title.stringValue = _item.DisplayNameNS() ?: @"";
    m_Status.stringValue = NSLocalizedString(@"Loading…", "Viewer panel loading state");
    [self scheduleOpening];
}

- (void)scheduleOpening
{
    if( m_Opening || !m_Host )
        return;
    const auto request = m_Request;
    __weak NCFileViewerOverlay *const weak_self = self;
    // Coalesce cursor motion before opening a file, especially on remote volumes.
    dispatch_to_main_queue_after(std::chrono::milliseconds{100}, [=] {
        NCFileViewerOverlay *const overlay = weak_self;
        if( overlay && request == overlay->m_Request )
            [overlay openRequestedFile];
    });
}

- (void)openRequestedFile
{
    m_Opening = true;
    const auto request = m_Request;
    NCViewerViewController *viewer = [NCAppDelegate.me makeViewerController];
    [viewer setFile:m_Path at:m_Host];
    __weak NCFileViewerOverlay *const weak_self = self;
    dispatch_to_background([viewer, weak_self, request]() mutable {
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
        [self scheduleOpening];
        return;
    }
    if( !_opened ) {
        m_Status.stringValue = NSLocalizedString(@"Could not open this file", "Viewer panel open error");
        return;
    }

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
}

- (void)viewDidMoveToSuperview
{
    [super viewDidMoveToSuperview];
    if( self.superview == nil ) {
        ++m_Request;
        m_Host.reset();
        m_Path.clear();
        [self clearViewer];
    }
}

@end
