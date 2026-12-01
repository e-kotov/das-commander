// Copyright (C) 2026 Michael Kazakov. Subject to GNU General Public License version 3.
#include "../Tests.h"
#include "../../source/NetSFTP/OpenSSHSession.h"

#define PREFIX "nc::vfs::sftp::OpenSSHSession "

namespace SFTPOpenSSHSessionTests {

using nc::vfs::sftp::OpenSSHSession;
using Args = std::vector<std::string>;

[[clang::no_destroy]] static const Args g_Fixed = {"-o",
                                                   "BatchMode=no",
                                                   "-o",
                                                   "ForwardX11=no",
                                                   "-o",
                                                   "ForwardAgent=no",
                                                   "-o",
                                                   "PermitLocalCommand=no",
                                                   "-o",
                                                   "ClearAllForwardings=yes",
                                                   "-o",
                                                   "ControlMaster=no",
                                                   "-o",
                                                   "RemoteCommand=none",
                                                   "-o",
                                                   "RequestTTY=no"};

static Args Concat(Args _a, const Args &_b)
{
    _a.insert(_a.end(), _b.begin(), _b.end());
    return _a;
}

TEST_CASE(PREFIX "a bare destination leaves everything to the ssh config")
{
    OpenSSHSession::Params params;
    params.destination = "my-alias";
    CHECK(OpenSSHSession::BuildArguments(params, nullptr) == Concat(g_Fixed, {"-s", "--", "my-alias", "sftp"}));
}

TEST_CASE(PREFIX "user, port and key are passed only when set")
{
    OpenSSHSession::Params params;
    params.destination = "example.com";
    params.user = "joe";
    params.port = 2222;
    params.keypath = "/Users/joe/.ssh/id_ed25519";
    CHECK(OpenSSHSession::BuildArguments(params, nullptr) ==
          Concat(g_Fixed,
                 {"-l", "joe", "-p", "2222", "-i", "/Users/joe/.ssh/id_ed25519", "-s", "--", "example.com", "sftp"}));
}

TEST_CASE(PREFIX "a command runs without a subsystem and a terminal")
{
    OpenSSHSession::Params params;
    params.destination = "h";
    params.extra_arguments = {"-F", "/tmp/cfg"};
    const std::string command = "uname -s";
    CHECK(OpenSSHSession::BuildArguments(params, &command) ==
          Concat(g_Fixed, {"-F", "/tmp/cfg", "-T", "--", "h", "uname -s"}));
}

TEST_CASE(PREFIX "destinations that would be parsed as options or contain whitespace are rejected")
{
    for( const char *bad : {"", "-oProxyCommand=evil", "host name", "host\nname", "host\tname"} ) {
        OpenSSHSession::Params params;
        params.destination = bad;
        CHECK(!OpenSSHSession::BuildArguments(params, nullptr));
    }
    OpenSSHSession::Params params;
    params.destination = "host";
    params.user = "-oProxyCommand=evil";
    CHECK(!OpenSSHSession::BuildArguments(params, nullptr));
}

TEST_CASE(PREFIX "ssh diagnostics are mapped to errors")
{
    using nc::vfs::sftp::Errors;
    const auto code = [](std::string_view _stderr) {
        return OpenSSHSession::ErrorCodeForDiagnostics(_stderr, Errors::ssh_exited);
    };
    CHECK(code("ssh: Could not resolve hostname nope: nodename nor servname provided, or not known") ==
          Errors::couldnt_resolve);
    CHECK(code("ssh: connect to host 127.0.0.1 port 1: Connection refused") == Errors::connect_failed);
    CHECK(code("ssh: connect to host 10.1.1.1 port 22: Operation timed out") == Errors::connect_failed);
    CHECK(code("user@host: Permission denied (publickey,password).") == Errors::authentication_failed);
    CHECK(code("Received disconnect from 1.2.3.4 port 22:2: Too many authentication failures") ==
          Errors::authentication_failed);
    CHECK(code("Host key for [127.0.0.1]:9022 has changed and you have requested strict checking.\n"
               "Host key verification failed.") == Errors::host_key_verification_failed);
    CHECK(code("subsystem request failed on channel 0") == Errors::fx_init_failure);
    CHECK(code("") == Errors::ssh_exited);
    CHECK(code("kex_exchange_identification: read: Connection reset by peer") == Errors::connect_failed);
}

} // namespace SFTPOpenSSHSessionTests

#undef PREFIX
