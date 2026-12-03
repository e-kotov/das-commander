// Copyright (C) 2013-2025 Michael Kazakov. Subject to GNU General Public License version 3.
#include "TerminalLaunch.h"
#import <AppKit/AppKit.h>
#include <NimbleCommander/Bootstrap/Config.h>
#include <Term/ShellTask.h>

namespace nc::term {

static const auto g_UseDefault = "terminal.useDefaultLoginShell";
static const auto g_CustomPath = "terminal.customShellPath";

void ConfigureTerminalShell(ShellTask &_shell)
{
    if( _shell.State() == ShellTask::TaskState::Dead )
        _shell.Terminate();
    const auto &config = GlobalConfig();
    if( !config.GetBool(g_UseDefault) && config.Has(g_CustomPath) )
        _shell.SetShellPath(config.GetString(g_CustomPath));
    else
        _shell.SetShellPath(ShellTask::DefaultShellPath());
}

void ReportTerminalLaunchFailure(NSWindow *_window, bool _supported_shell)
{
    NSAlert *const alert = [[NSAlert alloc] init];
    alert.messageText = NSLocalizedString(@"Das Commander couldn’t start the terminal", "Terminal startup error");
    alert.informativeText = _supported_shell
                                ? NSLocalizedString(@"Check the shell path in Das Commander Settings → Terminal.",
                                                    "Invalid terminal shell path")
                                : NSLocalizedString(@"In Das Commander Settings → Terminal, set Command (complete "
                                                    @"path) to /bin/zsh or choose bash or tcsh.",
                                                    "Unsupported terminal shell");
    [alert addButtonWithTitle:NSLocalizedString(@"OK", "")];
    if( _window )
        [alert beginSheetModalForWindow:_window completionHandler:nil];
    else
        [alert runModal];
}

} // namespace nc::term
