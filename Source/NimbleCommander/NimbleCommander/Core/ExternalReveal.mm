// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "ExternalReveal.h"
#include <NimbleCommander/Bootstrap/AppDelegate.h>
#include <NimbleCommander/Bootstrap/AppDelegate+MainWindowCreation.h>
#include <NimbleCommander/Bootstrap/Config.h>
#include <NimbleCommander/States/MainWindowController.h>
#include <NimbleCommander/States/FilePanels/MainWindowFilePanelState.h>
#include <NimbleCommander/States/FilePanels/MainWindowFilePanelState+OverlappedTerminalSupport.h>
#include <NimbleCommander/States/FilePanels/MainWindowFilePanelState+TabsSupport.h>
#include <NimbleCommander/States/FilePanels/PanelController.h>
#include <NimbleCommander/States/FilePanels/Views/FilePanelMainSplitView.h>
#include <NimbleCommander/States/FilePanels/Views/FilePanelOverlappedTerminal.h>
#include <NimbleCommander/States/FilePanels/Views/FilePanelsTabbedHolder.h>
#include <Utility/ObjCpp.h>

@interface MainWindowFilePanelState (ExternalReveal)
- (void)showExternalRequest:(const std::shared_ptr<nc::panel::DirectoryChangeRequest> &)_request
                   inNewTab:(bool)_new_tab;
@end

@implementation MainWindowFilePanelState (ExternalReveal)

- (bool)isSideHidden:(bool)_left
{
    return _left ? (m_SplitView.isLeftCollapsed || m_SplitView.isLeftOverlayed)
                 : (m_SplitView.isRightCollapsed || m_SplitView.isRightOverlayed);
}

// The pane with keyboard focus, or the one that had it last if a terminal or another view has it now.
- (PanelController *)lastActivePanelForExternalRequest
{
    PanelController *panel = self.activePanelController;
    if( panel == nil )
        panel = m_LastFocusedPanelController;
    if( panel == nil )
        panel = self.leftPanelController;

    const bool left = [self isLeftController:panel];
    if( [self isSideHidden:left] && ![self isSideHidden:!left] )
        panel = left ? self.rightPanelController : self.leftPanelController;
    return panel;
}

// Shows the panels and opens or activates the tab for an external request; returns the panel to navigate.
- (PanelController *)panelForExternalRequestInNewTab:(bool)_new_tab
{
    // The panels may be hidden behind the full-height terminal (View > Hide Panels).
    if( self.isPanelsSplitViewHidden )
        [self showPanelsSplitView];

    PanelController *panel = [self lastActivePanelForExternalRequest];
    if( panel == nil )
        return nil;

    if( !_new_tab ) {
        [self ActivatePanelByController:panel];
        return panel;
    }

    const bool left = [self isLeftController:panel];
    NSTabView *const tab_view = left ? self.leftTabbedHolder.tabView : self.rightTabbedHolder.tabView;
    // Selecting a tab closes the views shown in place of the panels. Keep a terminal shown in place of the
    // other pane: the user may have just been typing in it.
    FilePanelOverlappedTerminal *const terminal =
        nc::objc_cast<FilePanelOverlappedTerminal>(left ? m_SplitView.rightOverlay : m_SplitView.leftOverlay);
    // The new tab starts as a copy of the current one, like Command-T, so it is never left empty if the
    // requested folder fails to load.
    panel = [self spawnNewTabInTabView:tab_view autoDirectoryLoading:true activateNewPanel:true];
    if( terminal != nil && (left ? m_SplitView.rightOverlay : m_SplitView.leftOverlay) == nil ) {
        if( left )
            m_SplitView.rightOverlay = terminal;
        else
            m_SplitView.leftOverlay = terminal;
    }
    return panel;
}

- (void)showExternalRequest:(const std::shared_ptr<nc::panel::DirectoryChangeRequest> &)_request inNewTab:(bool)_new_tab
{
    // Showing the panels and switching tabs focus a panel that still shows its current folder. Terminals don't
    // follow it there: a pending `cd` could keep them from following the requested folder once it loads.
    m_SkipTerminalFolderSync = true;
    PanelController *const panel = [self panelForExternalRequestInNewTab:_new_tab];
    m_SkipTerminalFolderSync = false;
    if( panel == nil )
        return;
    (void)[panel GoToDirWithContext:_request];
}

@end

namespace nc::core {

namespace {

struct WindowOpenedAtLaunch {
    __weak NCMainWindowController *window = nil;
    std::chrono::steady_clock::time_point when;
};

WindowOpenedAtLaunch &OpenedAtLaunch()
{
    [[clang::no_destroy]] static WindowOpenedAtLaunch instance;
    return instance;
}

} // namespace

void NoteWindowOpenedAtLaunch(NCMainWindowController *_window)
{
    OpenedAtLaunch() = {.window = _window, .when = std::chrono::steady_clock::now()};
}

// Only the first request after launch, within the grace period, can claim the window the app opened itself.
static ExternalRevealWindow ClassifyFrontmostWindow(NCMainWindowController *_frontmost)
{
    auto &launch = OpenedAtLaunch();
    NCMainWindowController *const launch_window = launch.window;
    const bool fresh = launch_window != nil && launch_window == _frontmost &&
                       std::chrono::steady_clock::now() - launch.when < g_ExternalRevealLaunchGrace;
    launch = {};
    if( _frontmost == nil )
        return ExternalRevealWindow::None;
    return fresh ? ExternalRevealWindow::OpenedAtLaunch : ExternalRevealWindow::Existing;
}

static NCMainWindowController *FrontmostFilePanelsWindow()
{
    for( NSWindow *window in NSApp.orderedWindows )
        if( auto controller = nc::objc_cast<NCMainWindowController>(window.windowController) )
            if( [controller.topmostState isKindOfClass:MainWindowFilePanelState.class] )
                return controller;
    return nil;
}

void RevealExternally(const std::shared_ptr<panel::DirectoryChangeRequest> &_request)
{
    if( !_request )
        return;

    const auto target = ExternalRevealTargetFromConfigValue(GlobalConfig().GetInt(g_ConfigExternalRevealTarget));
    NCMainWindowController *const frontmost = FrontmostFilePanelsWindow();
    const auto plan = PlanExternalReveal(target, ClassifyFrontmostWindow(frontmost));

    // A new window loads its default folders synchronously, so the request below is not overtaken by them.
    NCMainWindowController *const window =
        plan.use_frontmost_window ? frontmost : [NCAppDelegate.me allocateDefaultMainWindow];
    if( window == nil )
        return;

    if( window.window.isMiniaturized )
        [window.window deminiaturize:nil];
    [window.window makeKeyAndOrderFront:nil];
    [window.filePanelsState showExternalRequest:_request inNewTab:plan.open_new_tab];
}

} // namespace nc::core
