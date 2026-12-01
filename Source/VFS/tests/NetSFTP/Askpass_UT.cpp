// Copyright (C) 2026 Michael Kazakov. Subject to GNU General Public License version 3.
#include "../Tests.h"
#include "../../source/NetSFTP/Askpass.h"
#include <spawn.h>
#include <sys/wait.h>
#include <atomic>

#define PREFIX "nc::vfs::sftp::Askpass "

extern char **environ; // NOLINT

namespace SFTPAskpassTests {

using namespace nc::vfs::sftp;

struct HelperResult {
    int exit_code = -1;
    std::string output;
};

// Starts the askpass helper the way ssh does: SSH_ASKPASS with the prompt as the only argument.
static HelperResult RunHelper(const std::vector<std::string> &_env, const std::string &_prompt)
{
    std::vector<std::string> env_storage;
    for( char **e = environ; e && *e; ++e )
        env_storage.emplace_back(*e);
    env_storage.insert(env_storage.end(), _env.begin(), _env.end());
    std::vector<char *> envp;
    for( auto &e : env_storage )
        envp.push_back(e.data());
    envp.push_back(nullptr);

    std::string helper;
    for( const auto &e : _env )
        if( e.starts_with("SSH_ASKPASS=") )
            helper = e.substr(12);
    REQUIRE(!helper.empty());
    std::string prompt = _prompt;
    char *argv[] = {helper.data(), prompt.data(), nullptr};

    int out[2];
    REQUIRE(pipe(out) == 0);
    posix_spawn_file_actions_t actions;
    posix_spawn_file_actions_init(&actions);
    posix_spawn_file_actions_adddup2(&actions, out[1], STDOUT_FILENO);
    posix_spawn_file_actions_addclose(&actions, out[0]);
    pid_t pid = -1;
    const int rc = posix_spawn(&pid, helper.c_str(), &actions, nullptr, argv, envp.data());
    posix_spawn_file_actions_destroy(&actions);
    close(out[1]);
    REQUIRE(rc == 0);

    HelperResult result;
    char buf[256];
    ssize_t n = 0;
    while( (n = read(out[0], buf, sizeof(buf))) > 0 )
        result.output.append(buf, static_cast<size_t>(n));
    close(out[0]);
    int status = 0;
    waitpid(pid, &status, 0);
    result.exit_code = WIFEXITED(status) ? WEXITSTATUS(status) : -1;
    return result;
}

TEST_CASE(PREFIX "classification of prompts")
{
    AskpassRequest r;
    r.prompt = "user1@127.0.0.1's password: ";
    CHECK(r.IsPasswordOrPassphrase());
    CHECK(!r.IsKeyPassphrase());
    r.prompt = "Enter passphrase for key '/Users/u/.ssh/id_ed25519': ";
    CHECK(r.IsPasswordOrPassphrase());
    CHECK(r.IsKeyPassphrase());
    r.prompt = "(user@host) Password: ";
    CHECK(r.IsPasswordOrPassphrase());
    r.prompt = "Verification code: ";
    CHECK(!r.IsPasswordOrPassphrase());
    r.prompt = "The authenticity of host '[127.0.0.1]:9022' can't be established.\n"
               "ED25519 key fingerprint is SHA256:abc.\n"
               "Are you sure you want to continue connecting (yes/no/[fingerprint])? ";
    CHECK(r.IsYesNoQuestion());
    CHECK(!r.IsPasswordOrPassphrase());
    r.prompt = "Allow use of key? Password";
    r.kind = AskpassRequest::Kind::Confirm;
    CHECK(!r.IsPasswordOrPassphrase());
}

TEST_CASE(PREFIX "a secret travels over the socket and is printed for ssh")
{
    std::vector<AskpassRequest> requests;
    std::mutex lock;
    auto setup = PrepareAskpass(
        [&](const AskpassRequest &_r) -> std::optional<std::string> {
            const auto guard = std::lock_guard{lock};
            requests.push_back(_r);
            return "s3cret with spaces";
        },
        "my-host",
        true);
    REQUIRE(setup);
    // the secret is nowhere in the environment
    for( const auto &e : setup->environment )
        CHECK(!e.contains("s3cret"));
    CHECK(std::ranges::find(setup->environment, "SSH_ASKPASS_REQUIRE=force") != setup->environment.end());

    const HelperResult r1 = RunHelper(setup->environment, "Password: ");
    CHECK(r1.exit_code == 0);
    CHECK(r1.output == "s3cret with spaces\n");
    const HelperResult r2 = RunHelper(setup->environment, "Password: ");
    CHECK(r2.output == "s3cret with spaces\n");

    REQUIRE(requests.size() == 2);
    CHECK(requests[0].prompt == "Password: ");
    CHECK(requests[0].destination == "my-host");
    CHECK(requests[0].attempt == 1);
    CHECK(requests[0].interactive);
    CHECK(requests[0].kind == AskpassRequest::Kind::Secret);
    CHECK(requests[1].attempt == 2);
}

TEST_CASE(PREFIX "a declined question makes the helper fail")
{
    auto setup = PrepareAskpass([](const AskpassRequest &) { return std::nullopt; }, "h", false);
    REQUIRE(setup);
    const HelperResult r = RunHelper(setup->environment, "Password: ");
    CHECK(r.exit_code == 1);
    CHECK(r.output.empty());
}

TEST_CASE(PREFIX "a wrong or expired token is refused")
{
    std::atomic_int calls = 0;
    auto setup = PrepareAskpass(
        [&](const AskpassRequest &) -> std::optional<std::string> {
            ++calls;
            return "x";
        },
        "h",
        true);
    REQUIRE(setup);

    std::vector<std::string> forged = setup->environment;
    for( auto &e : forged )
        if( e.starts_with("NC_SFTP_ASKPASS_TOKEN=") )
            e = "NC_SFTP_ASKPASS_TOKEN=" + std::string(32, '0');
    const HelperResult r1 = RunHelper(forged, "Password: ");
    CHECK(r1.exit_code == 1);
    CHECK(r1.output.empty());

    const std::vector<std::string> env = setup->environment;
    setup->keepalive.reset(); // the ssh process is gone
    const HelperResult r2 = RunHelper(env, "Password: ");
    CHECK(r2.exit_code == 1);
    CHECK(calls == 0);
}

TEST_CASE(PREFIX "confirmations are answered by the exit status")
{
    std::atomic_bool accept = true;
    std::atomic_bool all_confirm = true;
    auto setup = PrepareAskpass(
        [&](const AskpassRequest &_r) -> std::optional<std::string> {
            if( _r.kind != AskpassRequest::Kind::Confirm )
                all_confirm = false;
            return accept ? std::optional<std::string>{""} : std::nullopt;
        },
        "h",
        true);
    REQUIRE(setup);
    std::vector<std::string> env = setup->environment;
    env.emplace_back("SSH_ASKPASS_PROMPT=confirm");
    const HelperResult yes = RunHelper(env, "Allow use of key?");
    CHECK(yes.exit_code == 0);
    CHECK(yes.output.empty());
    accept = false;
    const HelperResult no = RunHelper(env, "Allow use of key?");
    CHECK(no.exit_code == 1);
    CHECK(all_confirm);
}

TEST_CASE(PREFIX "without a helper executable ssh is told not to ask")
{
    const std::string helper = AskpassHelperPath();
    REQUIRE(!helper.empty()); // the test runner registers itself
    SetAskpassHelperPath("");
    auto setup = PrepareAskpass([](const AskpassRequest &) { return std::optional<std::string>{"x"}; }, "h", true);
    SetAskpassHelperPath(helper);
    REQUIRE(setup);
    CHECK(setup->environment == std::vector<std::string>{"SSH_ASKPASS_REQUIRE=never"});
}

} // namespace SFTPAskpassTests

#undef PREFIX
