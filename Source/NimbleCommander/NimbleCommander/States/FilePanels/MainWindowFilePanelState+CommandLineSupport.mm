// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "MainWindowFilePanelState+CommandLineSupport.h"
#include "MainWindowFilePanelState+OverlappedTerminalSupport.h"
#include "Helpers/PanelCommandLine.h"
#include "Views/FilePanelMainSplitView.h"
#include "Views/FilePanelOverlappedTerminal.h"
#include "PanelController.h"
#include "PanelController+DataAccess.h"
#include "PanelHistory.h"
#include "PanelView.h"
#include <Panel/PanelData.h>
#include <NimbleCommander/Bootstrap/Config.h>
#include <NimbleCommander/Bootstrap/NativeVFSHostInstance.h>
#include <NimbleCommander/States/MainWindowController.h>
#include <NimbleCommander/States/Terminal/ShellState.h>
#include <Config/RapidJSON.h>
#include <Base/CommonPaths.h>
#include <Base/debug.h>
#include <Base/dispatch_cpp.h>
#include <Utility/ObjCpp.h>
#include <Utility/StringExtras.h>
#include <VFS/VFS.h>
#include <filesystem>
#include <optional>

using namespace nc;
using namespace nc::panel;
namespace cmdline = nc::panel::cmdline;

static const auto g_ConfigShowCommandLine = "filePanel.general.showCommandLine";
static const auto g_StateHistoryPath = "filePanel.commandLineHistory";

// One history for all windows, kept in the state file between launches.
static cmdline::History &SharedHistory()
{
    [[clang::no_destroy]] static cmdline::History history = [] {
        cmdline::History h;
        std::vector<std::string> entries;
        const auto json = StateConfig().Get(g_StateHistoryPath);
        if( json.GetType() == rapidjson::kArrayType )
            for( auto i = json.Begin(), e = json.End(); i != e; ++i )
                if( i->GetType() == rapidjson::kStringType )
                    entries.emplace_back(i->GetString(), i->GetStringLength());
        h.Assign(entries);
        return h;
    }();
    return history;
}

static void SaveSharedHistory()
{
    config::Value json(rapidjson::kArrayType);
    for( const auto &entry : SharedHistory().Entries() )
        json.PushBack(
            config::Value(entry.c_str(), static_cast<rapidjson::SizeType>(entry.size()), config::g_CrtAllocator),
            config::g_CrtAllocator);
    StateConfig().Set(g_StateHistoryPath, json);
}

static NSString *ToNS(std::string_view _s)
{
    NSString *const s = [NSString stringWithUTF8StdStringView:_s];
    return s ? s : @"";
}

// Where a "!command" runs.
enum class CommandDestination : uint8_t {
    OverlappedTerminal, // the terminal below the panels, when it is shown and idle
    OppositePanel,      // the terminal shown in place of the inactive panel, when it is idle
    TerminalWindow      // the full-window terminal
};

@implementation MainWindowFilePanelState (CommandLineSupport)

- (NCCommandLineBar *)createCommandLineBar
{
    m_CommandLineBar = [[NCCommandLineBar alloc] initWithHistory:SharedHistory()];
    m_CommandLineBar.translatesAutoresizingMaskIntoConstraints = false;
    m_CommandLineBar.delegate = self;
    [self addSubview:m_CommandLineBar];

    const auto views = NSDictionaryOfVariableBindings(m_CommandLineBar);
    [self addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"|-(0)-[m_CommandLineBar]-(0)-|"
                                                                 options:0
                                                                 metrics:nil
                                                                   views:views]];
    [self addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"V:[m_CommandLineBar]-(0)-|"
                                                                 options:0
                                                                 metrics:nil
                                                                   views:views]];
    m_CommandLineBarHeight = [NSLayoutConstraint constraintWithItem:m_CommandLineBar
                                                          attribute:NSLayoutAttributeHeight
                                                          relatedBy:NSLayoutRelationEqual
                                                             toItem:nil
                                                          attribute:NSLayoutAttributeNotAnAttribute
                                                         multiplier:1
                                                           constant:0];
    [self addConstraint:m_CommandLineBarHeight];

    // Observers may fire on a background thread, e.g. when the settings file is reloaded.
    m_ConfigTickets.emplace_back(GlobalConfig().Observe(
        g_ConfigShowCommandLine, nc::objc_callback_to_main_queue(self, @selector(updateCommandLineVisibility))));
    [self updateCommandLineVisibility];
    return m_CommandLineBar;
}

- (bool)commandLineEnabled
{
    return GlobalConfig().GetBool(g_ConfigShowCommandLine);
}

- (bool)isCommandLineFocused
{
    return m_CommandLineBar != nil && m_CommandLineBar.isEditing;
}

- (PanelController *)commandLineTargetPanel
{
    if( PanelController *const active = self.activePanelController )
        return active;
    PanelController *const last = m_LastFocusedPanelController;
    if( last != nil && (last == self.leftPanelController || last == self.rightPanelController) )
        return last;
    return self.leftPanelController;
}

- (void)updateCommandLineVisibility
{
    if( m_CommandLineBar == nil )
        return;
    const bool visible = self.commandLineEnabled && !self.isPanelsSplitViewHidden;
    if( !visible && self.isCommandLineFocused ) {
        // Hand the focus over first: hiding a focused view makes AppKit move the focus elsewhere.
        if( PanelController *const panel = self.commandLineTargetPanel )
            [self ActivatePanelByController:panel];
    }
    m_CommandLineBar.hidden = !visible;
    m_CommandLineBarHeight.constant = visible ? m_CommandLineBar.preferredHeight : 0.;
    if( visible )
        [self updateCommandLinePrompt];
}

- (void)updateCommandLinePrompt
{
    if( m_CommandLineBar == nil || m_CommandLineBar.hidden )
        return;
    PanelController *const panel = self.commandLineTargetPanel;
    if( panel == nil ) {
        m_CommandLineBar.prompt = @"";
        return;
    }
    std::string folder;
    if( panel.isUniform && panel.vfs->IsNativeFS() )
        folder = cmdline::PromptPath(panel.currentDirectoryPath, base::CommonPaths::Home());
    else
        folder = cmdline::PromptPath(panel.data.VerboseDirectoryFullPath(), "");
    m_CommandLineBar.prompt = [ToNS(folder) stringByAppendingString:@">"];
}

- (void)toggleCommandLine
{
    GlobalConfig().Set(g_ConfigShowCommandLine, !self.commandLineEnabled);
    [self updateCommandLineVisibility];
}

- (void)focusCommandLine
{
    if( self.isPanelsSplitViewHidden ) {
        NSBeep();
        return;
    }
    if( PanelController *const active = self.activePanelController )
        m_LastFocusedPanelController = active;
    if( !self.commandLineEnabled )
        GlobalConfig().Set(g_ConfigShowCommandLine, true);
    [self updateCommandLineVisibility];
    [self updateCommandLinePrompt];
    [m_CommandLineBar focus];
}

// Shows an error without a dialog; the text stays in the field so that it can be corrected.
- (void)reportCommandLineError:(NSString *)_message
{
    NSBeep();
    [m_CommandLineBar showMessage:_message];
}

// The line was carried out: remember it, clear the field and give the focus back to the panel.
- (void)acceptCommandLine:(const std::string &)_line forPanel:(PanelController *)_panel
{
    SharedHistory().Add(_line);
    SaveSharedHistory();
    m_CommandLineBar.text = @"";
    [m_CommandLineBar clearMessage];
    [self ActivatePanelByController:_panel];
}

- (void)commandLineBarDidCancel:(NCCommandLineBar *) [[maybe_unused]] _bar
{
    // Like in Total Commander, Escape clears the command line.
    ++m_CommandLineRequest;
    SharedHistory().ResetNavigation();
    m_CommandLineBar.text = @"";
    [m_CommandLineBar clearMessage];
    if( PanelController *const panel = self.commandLineTargetPanel )
        [self ActivatePanelByController:panel];
}

- (void)commandLineBar:(NCCommandLineBar *) [[maybe_unused]] _bar didSubmitLine:(NSString *)_line
{
    ++m_CommandLineRequest;
    PanelController *const panel = self.commandLineTargetPanel;
    if( panel == nil ) {
        NSBeep();
        return;
    }

    const std::string line = _line.UTF8String ? _line.UTF8String : "";
    const cmdline::ParsedLine parsed = cmdline::Parse(line);
    switch( parsed.kind ) {
        case cmdline::ParsedLine::Kind::Empty:
            [self commandLineBarDidCancel:m_CommandLineBar];
            return;
        case cmdline::ParsedLine::Kind::Navigate:
            [self navigateFromCommandLineTo:parsed.argument line:line panel:panel];
            return;
        case cmdline::ParsedLine::Kind::Run:
            [self runFromCommandLine:parsed.argument line:line panel:panel];
            return;
    }
}

- (void)navigateFromCommandLineTo:(const std::string &)_path
                             line:(const std::string &)_line
                            panel:(PanelController *)_panel
{
    if( _path.empty() ) {
        [self reportCommandLineError:NSLocalizedString(@"Type the path of a folder or file.",
                                                       "Error in the command line below the panels")];
        return;
    }
    if( cmdline::HasControlCharacters(_path) ) {
        [self reportCommandLineError:NSLocalizedString(@"The path contains a line break or another control character.",
                                                       "Error in the command line below the panels")];
        return;
    }

    // Where to look for the path, in this order.
    struct Candidate {
        VFSHostPtr host;
        std::string path;
    };
    std::vector<Candidate> candidates;
    const std::string &home = base::CommonPaths::Home();
    const VFSHostPtr native = nc::bootstrap::NativeVFSHostInstance().SharedPtr();
    if( cmdline::IsHomeRelative(_path) ) {
        // "~" is always the home folder on this Mac, even when the panel shows an archive or a server.
        candidates.push_back({native, cmdline::Resolve(_path, "/", home)});
    }
    else if( _panel.isUniform ) {
        // Paths are resolved in the location the panel shows, like Go > Go to Folder does: relative paths and
        // ".." move inside an archive or on a server. An absolute path that doesn't exist there is looked up on
        // this Mac, so that "/Users" leaves an archive.
        const VFSHostPtr &host = _panel.vfs;
        candidates.push_back({host, cmdline::Resolve(_path, _panel.currentDirectoryPath, home)});
        if( !host->IsNativeFS() && _path.front() == '/' )
            candidates.push_back({native, cmdline::Resolve(_path, "/", home)});
    }
    else {
        // A panel with items from several folders, e.g. search results: relative paths start in the last folder of
        // this Mac the panel showed.
        std::string base_folder = _panel.history.LastNativeDirectoryVisited();
        if( base_folder.empty() )
            base_folder = home;
        candidates.push_back({native, cmdline::Resolve(_path, base_folder, home)});
    }

    const uint64_t request = m_CommandLineRequest;
    __weak MainWindowFilePanelState *weak_self = self;
    __weak PanelController *weak_panel = _panel;
    dispatch_to_background([=] {
        // Stat() may take a while on a server, so it runs in the background.
        std::optional<Candidate> found;
        bool is_directory = false;
        std::optional<Error> error;
        for( const Candidate &candidate : candidates ) {
            const std::expected<VFSStat, Error> st = candidate.host->Stat(candidate.path, 0);
            if( st ) {
                found = candidate;
                is_directory = (st->mode & S_IFMT) == S_IFDIR;
                break;
            }
            if( !error )
                error = st.error();
        }
        dispatch_to_main_queue([=] {
            MainWindowFilePanelState *const me = weak_self;
            PanelController *const panel = weak_panel;
            if( me == nil || panel == nil || me->m_CommandLineRequest != request ||
                ![me->m_CommandLineBar.text isEqualToString:ToNS(_line)] )
                return; // the user has moved on or edited the line meanwhile
            if( !found ) {
                [me reportCommandLineNotFound:candidates.front().path error:error];
                return;
            }
            [me goFromCommandLineTo:found->path on:found->host isDirectory:is_directory line:_line panel:panel];
        });
    });
}

- (void)reportCommandLineNotFound:(const std::string &)_path error:(const std::optional<Error> &)_error
{
    const bool missing =
        !_error || (_error->Domain() == Error::POSIX && (_error->Code() == ENOENT || _error->Code() == ENOTDIR));
    if( missing ) {
        [self reportCommandLineError:[NSString stringWithFormat:NSLocalizedString(@"No such folder or file: %@",
                                                                                  "Error in the command line below "
                                                                                  "the panels, with the path"),
                                                                ToNS(_path)]];
    }
    else {
        [self reportCommandLineError:[NSString stringWithFormat:NSLocalizedString(@"Can't open %@: %@",
                                                                                  "Error in the command line below "
                                                                                  "the panels, with the path and "
                                                                                  "the reason"),
                                                                ToNS(_path),
                                                                ToNS(_error->LocalizedFailureReason())]];
    }
}

- (void)goFromCommandLineTo:(const std::string &)_path
                         on:(const VFSHostPtr &)_host
                isDirectory:(bool)_is_directory
                       line:(const std::string &)_line
                      panel:(PanelController *)_panel
{
    const auto request = std::make_shared<DirectoryChangeRequest>();
    request->VFS = _host;
    request->PerformAsynchronous = true;
    request->InitiatedByUser = true;
    if( _is_directory || _path == "/" ) {
        request->RequestedDirectory = _path;
    }
    else {
        // A file: go to its folder and put the cursor on it.
        const std::filesystem::path path = _path;
        request->RequestedDirectory = path.parent_path();
        request->RequestFocusedEntry = path.filename();
    }

    __weak MainWindowFilePanelState *weak_self = self;
    request->LoadingResultCallback = [weak_self, line = _line](const std::expected<void, Error> &_result) {
        // Called on the main queue.
        MainWindowFilePanelState *const me = weak_self;
        if( me == nil || _result || IsCancellation(_result.error()) )
            return;
        // E.g. no permission to read the folder: show why, and give the line back for correcting it.
        if( me->m_CommandLineBar.text.length == 0 )
            me->m_CommandLineBar.text = ToNS(line);
        [me reportCommandLineError:[NSString stringWithFormat:NSLocalizedString(@"Can't open %@: %@",
                                                                                "Error in the command line below the "
                                                                                "panels, with the path and the reason"),
                                                              ToNS(line),
                                                              ToNS(_result.error().LocalizedFailureReason())]];
    };

    [self acceptCommandLine:_line forPanel:_panel];
    [_panel GoToDirWithContext:request];
}

- (void)runFromCommandLine:(const std::string &)_command line:(const std::string &)_line panel:(PanelController *)_panel
{
    if( _command.empty() ) {
        [self reportCommandLineError:NSLocalizedString(@"Type a command after “!”.",
                                                       "Error in the command line below the panels")];
        return;
    }
    if( cmdline::HasControlCharacters(_command) ) {
        [self
            reportCommandLineError:NSLocalizedString(@"The command contains a line break or another control character.",
                                                     "Error in the command line below the panels")];
        return;
    }
    if( base::AmISandboxed() ) {
        [self reportCommandLineError:NSLocalizedString(@"This version of Das Commander can't run commands.",
                                                       "Error in the command line below the panels")];
        return;
    }
    if( !_panel.isUniform || !_panel.vfs->IsNativeFS() ) {
        // A command works with files on this Mac; running it somewhere else than the folder that is shown would
        // be surprising, and possibly harmful.
        [self reportCommandLineError:NSLocalizedString(@"Commands run only in folders on this Mac, not in an "
                                                       @"archive, on a server or in search results.",
                                                       "Error in the command line below the panels")];
        return;
    }

    const std::string folder = _panel.currentDirectoryPath;
    FilePanelOverlappedTerminal *const overlapped = m_OverlappedTerminal->terminal;
    FilePanelOverlappedTerminal *const opposite = self.terminalInOppositePanel;
    const auto idle = [](FilePanelOverlappedTerminal *_terminal) {
        return _terminal != nil && _terminal.state == nc::term::ShellTask::TaskState::Shell && _terminal.isShellVirgin;
    };

    // A terminal that is already visible is preferred, so that the output appears next to the panels. A terminal
    // that is busy or has something typed in it is left alone.
    CommandDestination destination = CommandDestination::TerminalWindow;
    if( self.overlappedTerminalVisible && idle(overlapped) )
        destination = CommandDestination::OverlappedTerminal;
    else if( opposite != nil && self.panelOwningTerminalInOppositePanel == _panel && idle(opposite) )
        destination = CommandDestination::OppositePanel;

    NCMainWindowController *const window_controller = self.mainWindowController;
    if( destination == CommandDestination::TerminalWindow ) {
        if( window_controller == nil ) {
            NSBeep();
            return;
        }
        if( window_controller.terminalState != nil && window_controller.terminalState.isAnythingRunning ) {
            [self reportCommandLineError:NSLocalizedString(@"The terminal is busy: a program is still running in it.",
                                                           "Error in the command line below the panels")];
            return;
        }
    }

    // The focus goes back to the panel before the terminal window replaces the panels, so that the panel is
    // active again when the panels come back.
    [self acceptCommandLine:_line forPanel:_panel];

    switch( destination ) {
        case CommandDestination::OverlappedTerminal:
            [overlapped runCommandLine:cmdline::ComposeShellInput(_command, folder, overlapped.cwd)];
            break;
        case CommandDestination::OppositePanel:
            [opposite runCommandLine:cmdline::ComposeShellInput(_command, folder, opposite.cwd)];
            break;
        case CommandDestination::TerminalWindow:
            if( ![window_controller requestTerminalCommandLine:_command at:folder] )
                NSBeep();
            break;
    }
}

@end
