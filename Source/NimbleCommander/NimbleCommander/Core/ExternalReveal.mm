// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "ExternalReveal.h"
#include <NimbleCommander/Bootstrap/AppDelegate.h>
#include <NimbleCommander/Bootstrap/AppDelegate+MainWindowCreation.h>
#include <NimbleCommander/Bootstrap/Config.h>
#include <NimbleCommander/States/MainWindowController.h>
#include <NimbleCommander/States/FilePanels/MainWindowFilePanelState.h>
#include <NimbleCommander/States/FilePanels/MainWindowFilePanelState+TabsSupport.h>
#include <NimbleCommander/States/FilePanels/PanelController.h>
#include <NimbleCommander/States/FilePanels/Views/FilePanelMainSplitView.h>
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

- (void)showExternalRequest:(const std::shared_ptr<nc::panel::DirectoryChangeRequest> &)_request inNewTab:(bool)_new_tab
{
    PanelController *panel = [self lastActivePanelForExternalRequest];
    if( panel == nil )
        return;

    if( _new_tab ) {
        NSTabView *const tab_view =
            [self isLeftController:panel] ? self.leftTabbedHolder.tabView : self.rightTabbedHolder.tabView;
        // The new tab starts as a copy of the current one, like Command-T, so it is never left empty if the
        // requested folder fails to load.
        panel = [self spawnNewTabInTabView:tab_view autoDirectoryLoading:true activateNewPanel:true];
        if( panel == nil )
            return;
    }
    else {
        [self ActivatePanelByController:panel];
    }
    (void)[panel GoToDirWithContext:_request];
}

@end

namespace nc::core {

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
    const auto plan = PlanExternalReveal(target, frontmost != nil);

    // A new window loads its default folders synchronously, so the request below is not overtaken by them.
    NCMainWindowController *const window =
        plan.use_frontmost_window ? frontmost : [NCAppDelegate.me allocateDefaultMainWindow];
    if( window == nil )
        return;

    [window.window makeKeyAndOrderFront:nil];
    [window.filePanelsState showExternalRequest:_request inNewTab:plan.open_new_tab];
}

} // namespace nc::core
