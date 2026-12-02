// Copyright (C) 2013-2025 Michael Kazakov. Subject to GNU General Public License version 3.
#pragma once

@class NSWindow;

namespace nc::term {

class ShellTask;

void ConfigureTerminalShell(ShellTask &_shell);
void ReportTerminalLaunchFailure(NSWindow *_window, bool _supported_shell);

} // namespace nc::term
