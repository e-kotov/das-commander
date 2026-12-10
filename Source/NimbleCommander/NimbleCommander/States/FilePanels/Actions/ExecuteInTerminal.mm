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
#include <sys/stat.h>
#include <sys/xattr.h>

namespace nc::panel::actions {

namespace {

bool SameFileVersion(const struct stat &_a, const struct stat &_b)
{
    return _a.st_dev == _b.st_dev && _a.st_ino == _b.st_ino && _a.st_size == _b.st_size &&
           _a.st_ctimespec.tv_sec == _b.st_ctimespec.tv_sec && _a.st_ctimespec.tv_nsec == _b.st_ctimespec.tv_nsec;
}

} // namespace

QuarantineStatus ReadQuarantineStatus(const std::filesystem::path &_path) noexcept
{
    const char *const path = _path.c_str();
    if( getxattr(path, "com.apple.quarantine", nullptr, 0, 0, 0) >= 0 )
        return QuarantineStatus::Present;
    const int target_error = errno;
    if( getxattr(path, "com.apple.quarantine", nullptr, 0, 0, XATTR_NOFOLLOW) >= 0 )
        return QuarantineStatus::Present;
    return target_error == ENOATTR && errno == ENOATTR ? QuarantineStatus::Absent : QuarantineStatus::Unknown;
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

    if( !_item.Directory().starts_with('/') || !cmdline::IsSafeText(_item.Directory()) )
        return false;

    return IsEligbleToTryToExecuteInConsole(_item);
}

std::optional<PreparedTerminalExecution> ExecuteInTerminal::Prepare(const VFSListingItem &_item)
{
    if( !CanExecute(_item) )
        return std::nullopt;

    const std::string path = _item.Path();
    struct stat target{};
    struct stat link{};
    if( stat(path.c_str(), &target) != 0 || lstat(path.c_str(), &link) != 0 )
        return std::nullopt;
    const auto quarantine = ReadQuarantineStatus(path);
    auto is_current = [item = _item, path, target, link, quarantine] {
        struct stat current_target{};
        struct stat current_link{};
        return CanExecute(item) && ReadQuarantineStatus(path) == quarantine &&
               stat(path.c_str(), &current_target) == 0 && SameFileVersion(target, current_target) &&
               lstat(path.c_str(), &current_link) == 0 && SameFileVersion(link, current_link);
    };
    return PreparedTerminalExecution{.item = _item,
                                     .command = cmdline::QuoteForShell(path),
                                     .quarantine = quarantine,
                                     .isCurrent = std::move(is_current)};
}

void ExecuteInTerminal::PerformForItem(const VFSListingItem &_item, PanelController *_target)
{
    if( const auto execution = Prepare(_item) )
        PerformPrepared(*execution, _target);
    else
        NSBeep();
}

void ExecuteInTerminal::PerformPrepared(const PreparedTerminalExecution &_execution, PanelController *_target)
{
    if( !_execution.isCurrent() ) {
        NSBeep();
        return;
    }

    __weak PanelController *const weak_panel = _target;
    const auto run = [weak_panel, execution = _execution] {
        if( PanelController *const source = weak_panel )
            [source.state requestTerminalExecution:execution.command
                                                at:execution.item.Directory()
                                         fromPanel:source
                                        validating:execution.isCurrent];
    };
    if( _execution.quarantine == QuarantineStatus::Absent ) {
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
    NSString *const warning =
        _execution.quarantine == QuarantineStatus::Present
            ? NSLocalizedString(@"“%@” is quarantined.", "Terminal execution warning")
            : NSLocalizedString(@"Could not check the quarantine status of “%@”.", "Terminal execution warning");
    alert.messageText = [NSString localizedStringWithFormat:warning, _execution.item.DisplayNameNS()];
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
