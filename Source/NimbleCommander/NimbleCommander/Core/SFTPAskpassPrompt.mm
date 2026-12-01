// Copyright (C) 2026 Michael Kazakov. Subject to GNU General Public License version 3.
#include "SFTPAskpassPrompt.h"
#include <VFS/NetSFTP.h>
#include <Utility/StringExtras.h>
#include <Cocoa/Cocoa.h>
#include <optional>
#include <string>

namespace nc::core {

using vfs::sftp::AskpassRequest;

// Runs on the main thread, returns nil when the user declines.
static NSString *RunPrompt(AskpassRequest::Kind _kind, bool _yes_no, NSString *_prompt, NSString *_destination)
{
    NSAlert *const alert = [[NSAlert alloc] init];
    alert.informativeText = _prompt;

    if( _kind == AskpassRequest::Kind::Confirm ) {
        alert.messageText = [NSString
            stringWithFormat:NSLocalizedString(@"SSH confirmation for “%@”", "SFTP askpass, confirmation title"),
                             _destination];
        [alert addButtonWithTitle:NSLocalizedString(@"Allow", "SFTP askpass, accept a confirmation")];
        [alert addButtonWithTitle:NSLocalizedString(@"Deny", "SFTP askpass, decline a confirmation")];
        return [alert runModal] == NSAlertFirstButtonReturn ? @"" : nil;
    }

    if( _yes_no ) {
        // e.g. "The authenticity of host ... can't be established ... (yes/no/[fingerprint])?"
        alert.messageText =
            [NSString stringWithFormat:NSLocalizedString(@"Connect to “%@”?", "SFTP askpass, unknown host key title"),
                                       _destination];
        alert.alertStyle = NSAlertStyleWarning;
        [alert addButtonWithTitle:NSLocalizedString(@"Connect", "SFTP askpass, accept an unknown host key")];
        [alert addButtonWithTitle:NSLocalizedString(@"Cancel", "")];
        return [alert runModal] == NSAlertFirstButtonReturn ? @"yes" : @"no";
    }

    alert.messageText = [NSString
        stringWithFormat:NSLocalizedString(@"SSH authentication for “%@”", "SFTP askpass, secret title"), _destination];
    NSSecureTextField *const field = [[NSSecureTextField alloc] initWithFrame:NSMakeRect(0, 0, 280, 22)];
    alert.accessoryView = field;
    [alert addButtonWithTitle:NSLocalizedString(@"OK", "")];
    [alert addButtonWithTitle:NSLocalizedString(@"Cancel", "")];
    [alert layout];
    alert.window.initialFirstResponder = field;
    if( [alert runModal] != NSAlertFirstButtonReturn )
        return nil;
    return field.stringValue;
}

static std::optional<std::string> Ask(const AskpassRequest &_request)
{
    if( _request.kind == AskpassRequest::Kind::Notice )
        return std::nullopt; // nothing to answer

    NSString *const prompt = [NSString stringWithUTF8StdString:_request.prompt];
    NSString *const destination = [NSString stringWithUTF8StdString:_request.destination];
    const AskpassRequest::Kind kind = _request.kind;
    const bool yes_no = _request.IsYesNoQuestion();

    // The request arrives on a background thread which waits here while the main thread shows the prompt.
    // Connections started on the main thread never get here (see AskpassRequest::interactive).
    __block NSString *answer = nil;
    const dispatch_semaphore_t done = dispatch_semaphore_create(0);
    dispatch_async(dispatch_get_main_queue(), ^{
      answer = RunPrompt(kind, yes_no, prompt, destination);
      dispatch_semaphore_signal(done);
    });
    dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);

    if( answer == nil )
        return std::nullopt;
    return std::string(answer.UTF8String ? answer.UTF8String : "");
}

void InstallSFTPAskpassPrompt()
{
    vfs::sftp::SetInteractiveAskpassHandler(&Ask);
}

} // namespace nc::core
