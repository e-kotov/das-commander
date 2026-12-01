// Copyright (C) 2026 Michael Kazakov. Subject to GNU General Public License version 3.
#pragma once

#include "OpenSSHSession.h"
#include <functional>
#include <memory>
#include <optional>
#include <string>

// Routing of ssh's questions (passwords, key passphrases, one-time codes, host key confirmations) to the
// application. ssh runs with SSH_ASKPASS_REQUIRE=force and SSH_ASKPASS pointing at an executable that, when
// started with NC_SFTP_ASKPASS_SOCKET in its environment, acts as a tiny helper: it connects to a Unix socket
// in a private (0700) directory owned by the application, presents a one-time token that identifies the ssh
// process, forwards the prompt and prints the answer for ssh. Secrets never appear in argv or the environment.
namespace nc::vfs::sftp {

struct AskpassRequest {
    enum class Kind : uint8_t {
        Secret = 0,  // a password, a passphrase, a one-time code or a yes/no question asked as text
        Confirm = 1, // SSH_ASKPASS_PROMPT=confirm: answered by accepting or declining
        Notice = 2   // SSH_ASKPASS_PROMPT=none: informational, e.g. "touch your security key"
    };
    Kind kind = Kind::Secret;
    std::string prompt;      // as printed by ssh
    std::string destination; // the server as the user specified it
    int attempt = 1;         // how many times this ssh process has asked this exact question
    bool interactive = true; // false when nobody may be asked, e.g. the connection was started on the main thread

    // A heuristic for the questions that the stored password answers.
    [[nodiscard]] bool IsPasswordOrPassphrase() const noexcept;
    // "Enter passphrase for key '...'": asked by ssh to decrypt a local key, unlike a password for the server.
    [[nodiscard]] bool IsKeyPassphrase() const noexcept;
    // ssh asks "Are you sure you want to continue connecting (yes/no/[fingerprint])?" as a text question.
    [[nodiscard]] bool IsYesNoQuestion() const noexcept;
};

// Answers a single question. std::nullopt declines it, which makes ssh fail the corresponding step.
// For Kind::Confirm any value accepts.
using AskpassHandler = std::function<std::optional<std::string>(const AskpassRequest &_request)>;

// The application's way of asking the user. Without it, only stored passwords are used.
// The handler is invoked on a background thread and may block until the user answers.
void SetInteractiveAskpassHandler(AskpassHandler _handler);
AskpassHandler InteractiveAskpassHandler();

// The executable started by ssh as SSH_ASKPASS. There is none by default, and then ssh can't ask anything.
// An executable that calls AskpassHelperMain() early in main() when IsAskpassHelperInvocation() returns true
// registers itself with UseThisExecutableAsAskpassHelper().
void SetAskpassHelperPath(std::string _path);
std::string AskpassHelperPath();
void UseThisExecutableAsAskpassHelper();

[[nodiscard]] bool IsAskpassHelperInvocation() noexcept;
int AskpassHelperMain(int _argc, char *_argv[]);

// Prepares the askpass environment for one ssh process. _responder answers its questions for as long as
// the returned AskpassSetup::keepalive exists. Without a helper executable ssh is told not to ask at all.
std::expected<AskpassSetup, Error>
PrepareAskpass(AskpassHandler _responder, std::string _destination, bool _interactive);

} // namespace nc::vfs::sftp
