// Copyright (C) 2015-2024 Michael Kazakov. Subject to GNU General Public License version 3.
#include "MainWindowFilePanelState+OverlappedTerminalSupport.h"
#include "MainWindowFilePanelState+CommandLineSupport.h"
#include <Utility/NativeFSManager.h>
#include <VFS/Native.h>
#include "Views/FilePanelOverlappedTerminal.h"
#include <NimbleCommander/States/Terminal/ShellState.h>
#include <NimbleCommander/States/Terminal/TerminalLaunch.h>
#include "Views/FilePanelMainSplitView.h"
#include "PanelView.h"
#include <Panel/PanelViewKeystrokeSink.h>
#include "PanelController.h"
#include <Panel/PanelData.h>
#include "PanelAux.h"
#include "PanelHistory.h"
#include "Helpers/PanelCommandLine.h"
#include <NimbleCommander/Bootstrap/Config.h>
#include <NimbleCommander/Bootstrap/NativeVFSHostInstance.h>
#include <Term/Task.h>
#include <filesystem>

using namespace nc::panel;
using namespace nc::term;
using namespace std::literals;

static const auto g_ConfigGapPath = "filePanel.general.bottomGapForOverlappedTerminal";

@implementation MainWindowFilePanelState (OverlappedTerminalSupport)

- (void)moveFocusToOverlappedTerminal
{
    if( self.isPanelActive )
        m_LastFocusedPanelController = self.activePanelController;
    [m_OverlappedTerminal->terminal focusTerminal];
}

- (void)moveFocusBackToPanels
{
    if( !self.isPanelActive ) {
        if( auto p = static_cast<PanelController *>(m_LastFocusedPanelController) )
            [self ActivatePanelByController:p];
        else
            [self ActivatePanelByController:self.leftPanelController];
    }
}

// The command line is hidden together with the panels; the panel it works on keeps the focus.
- (void)moveFocusOutOfCommandLine
{
    if( self.isCommandLineFocused )
        if( PanelController *const panel = self.commandLineTargetPanel )
            [self ActivatePanelByController:panel];
}

- (bool)isOverlappedTerminalRunning
{
    if( !m_OverlappedTerminal->terminal )
        return false;
    auto s = m_OverlappedTerminal->terminal.state;
    return (s != ShellTask::TaskState::Inactive) && (s != ShellTask::TaskState::Dead);
}

- (bool)canIncreaseBootomTerminalGap
{
    if( !m_OverlappedTerminal->terminal || self.isPanelsSplitViewHidden )
        return false;

    if( m_OverlappedTerminal->bottom_gap >= m_OverlappedTerminal->terminal.totalScreenLines )
        return false;

    return true;
}

- (void)increaseBottomTerminalGap
{
    if( !self.canIncreaseBootomTerminalGap )
        return;
    m_OverlappedTerminal->bottom_gap++;
    m_OverlappedTerminal->bottom_gap =
        std::min(m_OverlappedTerminal->bottom_gap, m_OverlappedTerminal->terminal.totalScreenLines);
    [self updateBottomConstraint];
    if( ![self activateOverlappedTerminal:true] ) {
        --m_OverlappedTerminal->bottom_gap;
        [self updateBottomConstraint];
        return;
    }
    if( m_OverlappedTerminal->bottom_gap == 1 ) {
        [self moveFocusToOverlappedTerminal];
    }
}

- (bool)canDecreaseBottomTerminalGap
{
    if( !m_OverlappedTerminal->terminal || self.isPanelsSplitViewHidden )
        return false;
    if( m_OverlappedTerminal->bottom_gap == 0 )
        return false;
    return true;
}

- (void)decreaseBottomTerminalGap
{
    if( !m_OverlappedTerminal->terminal || self.isPanelsSplitViewHidden )
        return;
    if( m_OverlappedTerminal->bottom_gap == 0 )
        return;
    m_OverlappedTerminal->bottom_gap =
        std::min(m_OverlappedTerminal->bottom_gap, m_OverlappedTerminal->terminal.totalScreenLines);
    if( m_OverlappedTerminal->bottom_gap > 0 )
        m_OverlappedTerminal->bottom_gap--;
    [self updateBottomConstraint];
    if( m_OverlappedTerminal->bottom_gap == 0 )
        [self moveFocusBackToPanels];
}

- (bool)activateOverlappedTerminal:(bool)_report_error
{
    auto s = m_OverlappedTerminal->terminal.state;
    if( s == ShellTask::TaskState::Inactive || s == ShellTask::TaskState::Dead ) {
        std::string wd;
        if( auto p = self.activePanelController )
            wd = p.history.LastNativeDirectoryVisited();

        if( ![m_OverlappedTerminal->terminal runShell:wd] ) {
            if( _report_error )
                ReportTerminalLaunchFailure(self.window, m_OverlappedTerminal->terminal.hasSupportedShell);
            return false;
        }

        __weak MainWindowFilePanelState *weakself = self;
        m_OverlappedTerminal->terminal.onShellCWDChanged = [=] {
            [static_cast<MainWindowFilePanelState *>(weakself) onOverlappedTerminalShellCWDChanged];
        };
        m_OverlappedTerminal->terminal.onShellFirstPrompt = [=] {
            [static_cast<MainWindowFilePanelState *>(weakself) onOverlappedTerminalShellFirstPrompt];
        };
        m_OverlappedTerminal->terminal.onLongTaskStarted = [=] {
            [static_cast<MainWindowFilePanelState *>(weakself) onOverlappedTerminalLongTaskStarted];
        };
        m_OverlappedTerminal->terminal.onLongTaskFinished = [=] {
            [static_cast<MainWindowFilePanelState *>(weakself) onOverlappedTerminalLongTaskFinished];
        };
    }
    return true;
}

- (void)onOverlappedTerminalShellCWDChanged
{
    auto pc = self.activePanelController;
    if( !pc )
        pc = m_LastFocusedPanelController;
    if( pc ) {
        auto cwd = m_OverlappedTerminal->terminal.cwd;
        if( cwd != pc.currentDirectoryPath || !pc.vfs->IsNativeFS() ) {
            auto r = std::make_shared<nc::panel::DirectoryChangeRequest>();
            r->RequestedDirectory = cwd;
            r->VFS = nc::bootstrap::NativeVFSHostInstance().SharedPtr();
            [pc GoToDirWithContext:r];
        }
    }
}

- (void)onOverlappedTerminalShellFirstPrompt
{
    // Any panel activation or navigation that happened while the shell was starting up was skipped.
    // Sync now that the first prompt is ready.
    auto pc = self.activePanelController;
    if( !pc )
        pc = m_LastFocusedPanelController;
    if( pc )
        [self synchronizeOverlappedTerminalWithPanel:pc];
}

- (void)onOverlappedTerminalLongTaskStarted
{
    if( self.overlappedTerminalVisible && !self.isPanelsSplitViewHidden ) {
        m_OverlappedTerminal->did_hide_panels_for_long_task = true;
        m_OverlappedTerminal->terminal_was_focused_before_long_task = m_OverlappedTerminal->terminal.isTerminalFocused;
        [self hidePanelsSplitView];
    }
}

- (void)onOverlappedTerminalLongTaskFinished
{
    if( self.isPanelsSplitViewHidden && m_OverlappedTerminal->did_hide_panels_for_long_task ) {
        m_OverlappedTerminal->did_hide_panels_for_long_task = false;
        if( m_OverlappedTerminal->terminal_was_focused_before_long_task ) {
            // The task was started from the terminal itself: bring the panels back without stealing focus.
            [self setPanelViewsHidden:false];
            [self updateCommandLineVisibility];
            [self updateOverlappedTerminalVisibility];
        }
        else {
            [self showPanelsSplitView];
        }
    }
}

- (void)hidePanelsSplitView
{
    // The focus leaves the command line first, so that a terminal started now opens in the active panel's folder.
    [self moveFocusOutOfCommandLine];
    if( ![self activateOverlappedTerminal:true] )
        return;
    [self setPanelViewsHidden:true];
    [self updateCommandLineVisibility];
    [self updateOverlappedTerminalVisibility];
    [self moveFocusToOverlappedTerminal];
}

- (void)showPanelsSplitView
{
    // Whoever shows the panels ends a hide for a long task, so that its end doesn't show panels hidden later.
    m_OverlappedTerminal->did_hide_panels_for_long_task = false;
    [self setPanelViewsHidden:false];
    [self updateCommandLineVisibility];
    [self updateOverlappedTerminalVisibility];
    [self moveFocusBackToPanels];
}

- (void)updateOverlappedTerminalVisibility
{
    if( m_OverlappedTerminal->terminal == nullptr )
        return;

    if( m_OverlappedTerminal->bottom_gap == 0 && !m_SplitView.hidden ) {
        m_OverlappedTerminal->terminal.hidden = true;
    }
    else {
        m_OverlappedTerminal->terminal.hidden = false;
    }

    if( m_OverlappedTerminal->did_hide_panels_for_long_task ) {
        [m_OverlappedTerminal->terminal setFullNonOverlappedHeight];
    }
    else {
        const double gap = [m_OverlappedTerminal->terminal bottomGapForLines:m_OverlappedTerminal->bottom_gap];
        [m_OverlappedTerminal->terminal setNonOverlappedHeight:gap];
    }
}

- (bool)overlappedTerminalVisible
{
    return m_OverlappedTerminal->terminal && (m_OverlappedTerminal->bottom_gap > 0 || self.isPanelsSplitViewHidden);
}

- (void)synchronizeOverlappedTerminalWithPanel:(PanelController *)_pc
{
    if( _pc.isUniform && _pc.vfs->IsNativeFS() && self.overlappedTerminalVisible &&
        (m_OverlappedTerminal->terminal.isShellVirgin || m_OverlappedTerminal->terminal.isChDirInProgress) )
        [m_OverlappedTerminal->terminal changeWorkingDirectory:_pc.currentDirectoryPath];
}

- (void)handleCtrlAltTab
{
    // Switch between a terminal shown in place of the inactive panel and the panel next to it.
    if( self.terminalInOppositePanel ) {
        [self switchFocusBetweenTerminalInOppositePanelAndPanel];
        return;
    }

    if( !self.overlappedTerminalVisible )
        return;

    if( self.isPanelActive )
        [self moveFocusToOverlappedTerminal];
    else
        [self moveFocusBackToPanels];
}

- (void)feedOverlappedTerminalWithCurrentFilename
{
    if( !self.overlappedTerminalVisible || m_OverlappedTerminal->terminal.state != ShellTask::TaskState::Shell )
        return;

    auto pc = self.activePanelController;
    if( !pc )
        pc = m_LastFocusedPanelController;
    if( pc && pc.isUniform && pc.vfs->IsNativeFS() )
        if( auto entry = pc.view.item ) {
            // Das Commander: an entry of an expanded folder is given relative to the panel's folder
            std::string name{entry.Filename()};
            if( const auto &root = pc.currentDirectoryPath; pc.data.IsTreeComposed() && entry.Path().starts_with(root) )
                name = entry.Path().substr(root.size());
            if( IsEligbleToTryToExecuteInConsole(entry) && m_OverlappedTerminal->terminal.isShellVirgin )
                [m_OverlappedTerminal->terminal feedShellWithInput:"./"s + name];
            else
                [m_OverlappedTerminal->terminal feedShellWithInput:name];
        }
}

- (void)feedOverlappedTerminalWithFilenamesMenu
{
    if( !self.overlappedTerminalVisible || m_OverlappedTerminal->terminal.state != ShellTask::TaskState::Shell )
        return;

    auto cpc = self.activePanelController;
    if( !cpc )
        cpc = m_LastFocusedPanelController;
    if( cpc ) {
        auto opc = cpc == self.leftPanelController ? self.rightPanelController : self.leftPanelController;

        std::vector<std::string> strings;
        auto add = [&](const std::string &_s) {
            if( !_s.empty() )
                strings.emplace_back(_s);
        };

        if( cpc.isUniform && cpc.vfs->IsNativeFS() ) {
            add(cpc.currentFocusedEntryFilename);
            add(cpc.currentFocusedEntryPath);
        }
        if( opc && opc.isUniform && opc.vfs->IsNativeFS() ) {
            add(opc.currentFocusedEntryFilename);
            add(opc.currentFocusedEntryPath);
        }

        if( !strings.empty() )
            [m_OverlappedTerminal->terminal runPasteMenu:strings];
    }
}

- (bool)executeInOverlappedTerminalIfPossible:(const std::string &)_filename at:(const std::string &)_path
{
    // Das Commander: "./name" below runs in the panel's directory, which an entry of an expanded
    // folder isn't in - that one goes to a terminal started in its own folder instead
    if( PanelController *const pc = self.activePanelController;
        pc && pc.data.IsTreeComposed() && _path != pc.currentDirectoryPath )
        return false;
    if( !self.overlappedTerminalVisible || m_OverlappedTerminal->terminal.state != ShellTask::TaskState::Shell )
        return false;

    if( _filename.empty() || _filename.contains('/') || !Task::IsSafeForShellFeed(_filename) || _path.empty() )
        return false;

    // assumes that _filename is eligible to execute in terminal (checked by caller)
    // Das Commander: sent like a command-line command, so it is refused whenever anything was typed at the prompt
    // (e.g. Escape in a vi-mode line editor, which leaves the screen unchanged) and written in one checked step,
    // changing to the item's folder first if the shell is elsewhere.
    const auto rc = [m_OverlappedTerminal->terminal runCommandLine:"./"s + Task::EscapeShellFeed(_filename)
                                                          inFolder:_path];
    return rc == nc::panel::cmdline::RunResult::Sent;
}

- (bool)isAnythingRunningInOverlappedTerminal
{
    if( !m_OverlappedTerminal->terminal )
        return false;
    auto s = m_OverlappedTerminal->terminal.state;
    return s == ShellTask::TaskState::ProgramInternal || s == ShellTask::TaskState::ProgramExternal;
}

- (int)bidForHandlingRoutedIntoOTKeyDown:(NSEvent *)_event
{
    if( !self.overlappedTerminalVisible )
        return nc::panel::view::BiddingPriority::Skip;

    const auto keycode = _event.keyCode;
    if( keycode == 36 ) { // Return button
        if( m_OverlappedTerminal->terminal.state == ShellTask::TaskState::Shell &&
            !m_OverlappedTerminal->terminal.isShellVirgin ) {
            // if user has entered something in overlapped terminal, then executing this stuff
            // via Enter should be in high priority
            return nc::panel::view::BiddingPriority::Max;
        }
    }

    if( [m_OverlappedTerminal->terminal canFeedShellWithKeyDown:_event] )
        return nc::panel::view::BiddingPriority::Default;

    return nc::panel::view::BiddingPriority::Skip;
}

- (void)handleRoutedIntoOTKeyDown:(NSEvent *)_event
{
    const auto keycode = _event.keyCode;
    if( keycode == 36 ) { // Return button
        if( m_OverlappedTerminal->terminal.state == ShellTask::TaskState::Shell &&
            !m_OverlappedTerminal->terminal.isShellVirgin ) {
            [m_OverlappedTerminal->terminal commitShell];
            return;
        }
    }

    [m_OverlappedTerminal->terminal feedShellWithKeyDown:_event];
}

- (void)saveOverlappedTerminalSettings
{
    if( !m_OverlappedTerminal->terminal )
        return;

    GlobalConfig().Set(g_ConfigGapPath, m_OverlappedTerminal->bottom_gap);
}

- (void)loadOverlappedTerminalSettingsAndRunIfNecessary
{
    if( !m_OverlappedTerminal->terminal )
        return;
    int gap = GlobalConfig().GetInt(g_ConfigGapPath);
    if( gap > 0 ) {
        m_OverlappedTerminal->bottom_gap = gap;
        m_OverlappedTerminal->bottom_gap =
            std::min(m_OverlappedTerminal->bottom_gap, m_OverlappedTerminal->terminal.totalScreenLines);
        [self updateBottomConstraint];
        if( ![self activateOverlappedTerminal:false] ) {
            m_OverlappedTerminal->bottom_gap = 0;
            [self updateBottomConstraint];
        }
    }
}

@end
