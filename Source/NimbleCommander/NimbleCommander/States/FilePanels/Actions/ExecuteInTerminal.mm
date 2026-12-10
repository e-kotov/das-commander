// Copyright (C) 2017-2026 Michael Kazakov. Subject to GNU General Public License version 3.
#include "ExecuteInTerminal.h"
#include "../PanelController.h"
#include "../PanelView.h"
#include "../PanelAux.h"
#include "../MainWindowFilePanelState.h"
#include "../Helpers/PanelCommandLine.h"
#include <NimbleCommander/Core/Alert.h>
#include <VFS/VFS.h>
#include <Base/debug.h>
#include <sys/xattr.h>

namespace nc::panel::actions {

bool HasQuarantineAttribute(const std::filesystem::path &_path) noexcept
{
    if( _path.empty() )
        return false;
    const char *const p = _path.c_str();
    if( getxattr(p, "com.apple.quarantine", nullptr, 0, 0, 0) >= 0 )
        return true;
    if( getxattr(p, "com.apple.quarantine", nullptr, 0, 0, XATTR_NOFOLLOW) >= 0 )
        return true;
    return false;
}

bool ExecuteInTerminal::CanExecute(const VFSListingItem &_item)
{
    if( base::AmISandboxed() )
        return false;

    if( !_item || !_item.Host()->IsNativeFS() )
        return false;

    const std::string_view filename = _item.Filename();
    if( filename.empty() || filename.contains('/') || !cmdline::IsSafeText(filename) )
        return false;

    if( !cmdline::IsSafeText(_item.Directory()) )
        return false;

    return IsEligbleToTryToExecuteInConsole(_item);
}

void ExecuteInTerminal::PerformForItem(const VFSListingItem &_item, PanelController *_target)
{
    if( !CanExecute(_item) ) {
        NSBeep();
        return;
    }

    __weak MainWindowFilePanelState *const weak_state = _target.state;
    const auto run = [weak_state, item = _item] {
        if( MainWindowFilePanelState *const state = weak_state ) {
            if( CanExecute(item) )
                [state requestTerminalExecution:std::string{item.Filename()} at:item.Directory()];
            else
                NSBeep();
        }
    };
    if( !HasQuarantineAttribute(_item.Path()) ) {
        run();
        return;
    }

    NSWindow *const window = _target.window;
    if( window == nil ) {
        NSBeep();
        return;
    }
    Alert *const alert = [[Alert alloc] init];
    alert.alertStyle = NSAlertStyleWarning;
    alert.messageText =
        [NSString localizedStringWithFormat:NSLocalizedString(@"“%@” is quarantined.", "Terminal execution warning"),
                                            _item.DisplayNameNS()];
    alert.informativeText = NSLocalizedString(
        @"Running this file gives it the same file access as Das Commander. Run it only if you trust it.",
        "Warning before running a quarantined executable");
    [alert addButtonWithTitle:NSLocalizedString(@"Cancel", "")];
    NSButton *const run_button =
        [alert addButtonWithTitle:NSLocalizedString(@"Run Anyway", "Confirm execution of a quarantined file")];
    run_button.hasDestructiveAction = YES;
    [alert beginSheetModalForWindow:window
                  completionHandler:[run](NSModalResponse _response) {
                      if( _response == NSAlertSecondButtonReturn )
                          run();
                  }];
}

bool ExecuteInTerminal::Predicate(PanelController *_target) const
{
    return CanExecute(_target.view.item);
}

bool ExecuteInTerminal::ValidateMenuItem(PanelController *_target, NSMenuItem *_item) const
{
    const auto vfs_item = _target.view.item;
    if( CanExecute(vfs_item) ) {
        _item.title =
            [NSString stringWithFormat:NSLocalizedString(@"Execute “%@” in Terminal", "Execute a binary in terminal"),
                                       vfs_item.DisplayNameNS()];
        return true;
    }
    _item.title = NSLocalizedString(@"Execute in Terminal", "Menu item title for executing a script in terminal");
    return false;
}

void ExecuteInTerminal::Perform(PanelController *_target, id /*_sender*/) const
{
    PerformForItem(_target.view.item, _target);
}

} // namespace nc::panel::actions
