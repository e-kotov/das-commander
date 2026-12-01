// Copyright (C) 2026 Michael Kazakov. Subject to GNU General Public License version 3.
#include "Askpass.h"
#include "Errors.h"
#include <Base/algo.h>
#include <algorithm>
#include <arpa/inet.h>
#include <atomic>
#include <cerrno>
#include <climits>
#include <csignal>
#include <cstdlib>
#include <cstring>
#include <fcntl.h>
#include <fmt/format.h>
#include <mach-o/dyld.h>
#include <mutex>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <thread>
#include <unistd.h>
#include <unordered_map>

namespace nc::vfs::sftp {

static constexpr const char *g_SocketEnv = "NC_SFTP_ASKPASS_SOCKET";
static constexpr const char *g_TokenEnv = "NC_SFTP_ASKPASS_TOKEN";
static constexpr std::string_view g_Magic = "NCAP1\n";
static constexpr size_t g_TokenLength = 32; // hex characters
static constexpr uint32_t g_MaxMessage = 64 * 1024;

//--------------------------------------------------------------------------------------------------
// Wire helpers, shared by the server and the helper

static bool WriteAll(int _fd, const void *_data, size_t _size) noexcept
{
    const auto *p = static_cast<const char *>(_data);
    while( _size > 0 ) {
        const ssize_t rc = write(_fd, p, _size);
        if( rc < 0 && errno == EINTR )
            continue;
        if( rc <= 0 )
            return false;
        p += rc;
        _size -= static_cast<size_t>(rc);
    }
    return true;
}

static bool ReadAll(int _fd, void *_data, size_t _size) noexcept
{
    auto *p = static_cast<char *>(_data);
    while( _size > 0 ) {
        const ssize_t rc = read(_fd, p, _size);
        if( rc < 0 && errno == EINTR )
            continue;
        if( rc <= 0 )
            return false;
        p += rc;
        _size -= static_cast<size_t>(rc);
    }
    return true;
}

static bool WriteString(int _fd, std::string_view _s) noexcept
{
    const uint32_t length = htonl(static_cast<uint32_t>(_s.size()));
    return WriteAll(_fd, &length, sizeof(length)) && WriteAll(_fd, _s.data(), _s.size());
}

static bool ReadString(int _fd, std::string &_s) noexcept
{
    uint32_t length = 0;
    if( !ReadAll(_fd, &length, sizeof(length)) )
        return false;
    length = ntohl(length);
    if( length > g_MaxMessage )
        return false;
    _s.resize(length);
    return ReadAll(_fd, _s.data(), length);
}

static void Wipe(std::string &_s) noexcept
{
    volatile char *p = _s.data();
    for( size_t i = 0; i < _s.size(); ++i )
        p[i] = 0;
    _s.clear();
}

static bool ConstantTimeEqual(std::string_view _a, std::string_view _b) noexcept
{
    if( _a.size() != _b.size() )
        return false;
    unsigned char diff = 0;
    for( size_t i = 0; i < _a.size(); ++i )
        diff |= static_cast<unsigned char>(_a[i] ^ _b[i]);
    return diff == 0;
}

//--------------------------------------------------------------------------------------------------
// Requests

static std::string Lowercase(std::string_view _s)
{
    std::string s(_s);
    std::ranges::transform(s, s.begin(), [](unsigned char _c) { return static_cast<char>(std::tolower(_c)); });
    return s;
}

bool AskpassRequest::IsPasswordOrPassphrase() const noexcept
{
    if( kind != Kind::Secret || IsYesNoQuestion() )
        return false;
    const std::string p = Lowercase(prompt);
    return p.contains("password") || p.contains("passphrase");
}

bool AskpassRequest::IsKeyPassphrase() const noexcept
{
    // ssh's own question, the answer never leaves the Mac
    return kind == Kind::Secret && prompt.starts_with("Enter passphrase for key");
}

bool AskpassRequest::IsYesNoQuestion() const noexcept
{
    return prompt.contains("(yes/no");
}

//--------------------------------------------------------------------------------------------------
// Global settings

namespace {

struct Globals {
    std::mutex lock;
    AskpassHandler interactive;
    std::string helper_path;
};

Globals &G()
{
    [[clang::no_destroy]] static Globals globals;
    return globals;
}

std::string CurrentExecutablePath()
{
    uint32_t size = 0;
    _NSGetExecutablePath(nullptr, &size);
    std::string path(size, '\0');
    if( _NSGetExecutablePath(path.data(), &size) != 0 )
        return {};
    path.resize(strlen(path.c_str()));
    char resolved[PATH_MAX];
    if( realpath(path.c_str(), resolved) )
        return resolved;
    return path;
}

} // namespace

void SetInteractiveAskpassHandler(AskpassHandler _handler)
{
    const auto lock = std::lock_guard{G().lock};
    G().interactive = std::move(_handler);
}

AskpassHandler InteractiveAskpassHandler()
{
    const auto lock = std::lock_guard{G().lock};
    return G().interactive;
}

void SetAskpassHelperPath(std::string _path)
{
    const auto lock = std::lock_guard{G().lock};
    G().helper_path = std::move(_path);
}

std::string AskpassHelperPath()
{
    const auto lock = std::lock_guard{G().lock};
    return G().helper_path;
}

void UseThisExecutableAsAskpassHelper()
{
    SetAskpassHelperPath(CurrentExecutablePath());
}

//--------------------------------------------------------------------------------------------------
// The server inside the application

namespace {

struct Client {
    std::string token;
    std::string destination;
    bool interactive = true;
    AskpassHandler responder;
    std::mutex lock;
    std::unordered_map<std::string, int> attempts;
    std::atomic_int active = 0;
};

class Server
{
public:
    static Server &Instance()
    {
        [[clang::no_destroy]] static Server server;
        return server;
    }

    std::expected<std::string, Error> SocketPath()
    {
        const auto lock = std::lock_guard{m_Lock};
        if( m_Listen < 0 )
            if( auto rc = Start(); !rc )
                return std::unexpected(rc.error());
        return m_SocketPath;
    }

    void Add(const std::shared_ptr<Client> &_client)
    {
        const auto lock = std::lock_guard{m_Lock};
        m_Clients[_client->token] = _client;
    }

    void Remove(const std::string &_token)
    {
        const auto lock = std::lock_guard{m_Lock};
        m_Clients.erase(_token);
    }

private:
    std::shared_ptr<Client> Find(std::string_view _token)
    {
        const auto lock = std::lock_guard{m_Lock};
        for( auto &[token, client] : m_Clients )
            if( ConstantTimeEqual(token, _token) )
                return client.lock();
        return nullptr;
    }

    std::expected<void, Error> Start()
    {
        // A private directory: only the current user can reach the socket.
        std::string base;
        if( const size_t len = confstr(_CS_DARWIN_USER_TEMP_DIR, nullptr, 0); len > 0 ) {
            base.resize(len);
            confstr(_CS_DARWIN_USER_TEMP_DIR, base.data(), len);
            base.resize(strlen(base.c_str()));
        }
        if( base.empty() )
            base = "/tmp/";
        if( base.back() != '/' )
            base += '/';
        std::string dir = base + "nc-askpass.XXXXXX";
        if( mkdtemp(dir.data()) == nullptr )
            return std::unexpected(Error{Error::POSIX, errno});
        chmod(dir.c_str(), S_IRWXU);
        const std::string path = dir + "/s";

        sockaddr_un addr{};
        addr.sun_family = AF_UNIX;
        if( path.size() >= sizeof(addr.sun_path) ) {
            rmdir(dir.c_str());
            return std::unexpected(Error{Error::POSIX, ENAMETOOLONG});
        }
        strlcpy(addr.sun_path, path.c_str(), sizeof(addr.sun_path));

        const int fd = socket(AF_UNIX, SOCK_STREAM, 0);
        if( fd < 0 )
            return std::unexpected(Error{Error::POSIX, errno});
        fcntl(fd, F_SETFD, FD_CLOEXEC);
        if( bind(fd, reinterpret_cast<const sockaddr *>(&addr), sizeof(addr)) != 0 || listen(fd, 16) != 0 ) {
            const int err = errno;
            close(fd);
            unlink(path.c_str());
            rmdir(dir.c_str());
            return std::unexpected(Error{Error::POSIX, err});
        }
        m_Listen = fd;
        m_SocketPath = path;
        m_Directory = dir;
        std::atexit([] { Server::Instance().Cleanup(); });
        std::thread([this, fd] { AcceptLoop(fd); }).detach();
        return {};
    }

    void Cleanup()
    {
        // only the file system entries, the listening thread dies with the process
        if( !m_SocketPath.empty() )
            unlink(m_SocketPath.c_str());
        if( !m_Directory.empty() )
            rmdir(m_Directory.c_str());
    }

    void AcceptLoop(int _listen)
    {
        while( true ) {
            const int fd = accept(_listen, nullptr, nullptr);
            if( fd < 0 ) {
                if( errno == EINTR || errno == ECONNABORTED )
                    continue;
                return;
            }
            fcntl(fd, F_SETFD, FD_CLOEXEC);
            int one = 1;
            setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one));
            uid_t uid = 0;
            gid_t gid = 0;
            if( getpeereid(fd, &uid, &gid) != 0 || uid != geteuid() ) {
                close(fd);
                continue;
            }
            // A request may wait for the user, so each one gets its own thread.
            std::thread([this, fd] { Serve(fd); }).detach();
        }
    }

    void Serve(int _fd)
    {
        const auto close_fd = at_scope_end([_fd] { close(_fd); });
        timeval timeout{.tv_sec = 10, .tv_usec = 0}; // for reading the request only
        setsockopt(_fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout));

        char magic[g_Magic.size()];
        char token[g_TokenLength];
        uint8_t kind = 0;
        std::string prompt;
        if( !ReadAll(_fd, magic, sizeof(magic)) || std::string_view(magic, sizeof(magic)) != g_Magic ||
            !ReadAll(_fd, token, sizeof(token)) || !ReadAll(_fd, &kind, 1) || !ReadString(_fd, prompt) )
            return;

        const auto decline = [&] {
            const uint8_t status = 0;
            std::ignore = WriteAll(_fd, &status, 1) && WriteString(_fd, {});
        };

        const std::shared_ptr<Client> client = Find(std::string_view(token, sizeof(token)));
        if( !client || kind > static_cast<uint8_t>(AskpassRequest::Kind::Notice) ) {
            decline();
            return;
        }

        AskpassRequest request;
        request.kind = static_cast<AskpassRequest::Kind>(kind);
        request.prompt = std::move(prompt);
        request.destination = client->destination;
        request.interactive = client->interactive;
        {
            const auto lock = std::lock_guard{client->lock};
            request.attempt = ++client->attempts[request.prompt];
        }

        ++client->active;
        std::optional<std::string> answer = client->responder ? client->responder(request) : std::nullopt;
        --client->active;

        if( !answer || request.kind == AskpassRequest::Kind::Notice ) {
            decline();
            return;
        }
        const uint8_t status = 1;
        std::ignore = WriteAll(_fd, &status, 1) && WriteString(_fd, *answer);
        Wipe(*answer);
    }

    std::mutex m_Lock;
    int m_Listen = -1;
    std::string m_SocketPath;
    std::string m_Directory;
    std::unordered_map<std::string, std::weak_ptr<Client>> m_Clients;
};

struct Registration {
    std::shared_ptr<Client> client;
    Registration(const Registration &) = delete;
    Registration &operator=(const Registration &) = delete;
    explicit Registration(std::shared_ptr<Client> _client) : client(std::move(_client)) {}
    ~Registration() { Server::Instance().Remove(client->token); }
};

std::string RandomToken()
{
    uint8_t bytes[g_TokenLength / 2];
    arc4random_buf(bytes, sizeof(bytes));
    std::string token;
    for( const uint8_t b : bytes )
        token += fmt::format("{:02x}", b);
    return token;
}

} // namespace

std::expected<AskpassSetup, Error>
PrepareAskpass(AskpassHandler _responder, std::string _destination, bool _interactive)
{
    const std::string helper = AskpassHelperPath();
    if( helper.empty() ) {
        // nobody to answer: ssh must fail instead of waiting
        AskpassSetup setup;
        setup.environment = {"SSH_ASKPASS_REQUIRE=never"};
        return setup;
    }
    const std::expected<std::string, Error> socket_path = Server::Instance().SocketPath();
    if( !socket_path )
        return std::unexpected(socket_path.error());

    auto client = std::make_shared<Client>();
    client->token = RandomToken();
    client->destination = std::move(_destination);
    client->interactive = _interactive;
    client->responder = std::move(_responder);
    Server::Instance().Add(client);

    AskpassSetup setup;
    setup.environment = {"SSH_ASKPASS=" + helper,
                         "SSH_ASKPASS_REQUIRE=force",
                         std::string(g_SocketEnv) + "=" + *socket_path,
                         std::string(g_TokenEnv) + "=" + client->token};
    setup.prompt_active = [client] { return client->active.load() > 0; };
    setup.keepalive = std::make_shared<Registration>(std::move(client));
    return setup;
}

//--------------------------------------------------------------------------------------------------
// The helper process

bool IsAskpassHelperInvocation() noexcept
{
    const char *socket = getenv(g_SocketEnv);
    return socket != nullptr && *socket != 0;
}

int AskpassHelperMain(int _argc, char *_argv[])
{
    signal(SIGPIPE, SIG_IGN);
    const char *socket_path = getenv(g_SocketEnv);
    const char *token = getenv(g_TokenEnv);
    if( socket_path == nullptr || token == nullptr || strlen(token) != g_TokenLength )
        return 1;
    const std::string_view prompt = _argc > 1 ? std::string_view(_argv[1]) : std::string_view{};
    if( prompt.size() > g_MaxMessage )
        return 1;

    AskpassRequest::Kind kind = AskpassRequest::Kind::Secret;
    if( const char *hint = getenv("SSH_ASKPASS_PROMPT") ) {
        if( std::string_view(hint) == "confirm" )
            kind = AskpassRequest::Kind::Confirm;
        else if( std::string_view(hint) == "none" )
            kind = AskpassRequest::Kind::Notice;
    }

    sockaddr_un addr{};
    addr.sun_family = AF_UNIX;
    if( strlen(socket_path) >= sizeof(addr.sun_path) )
        return 1;
    strlcpy(addr.sun_path, socket_path, sizeof(addr.sun_path));
    const int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if( fd < 0 )
        return 1;
    const auto close_fd = at_scope_end([fd] { close(fd); });
    if( connect(fd, reinterpret_cast<const sockaddr *>(&addr), sizeof(addr)) != 0 )
        return 1;

    const uint8_t kind_byte = static_cast<uint8_t>(kind);
    if( !WriteAll(fd, g_Magic.data(), g_Magic.size()) || !WriteAll(fd, token, g_TokenLength) ||
        !WriteAll(fd, &kind_byte, 1) || !WriteString(fd, prompt) )
        return 1;

    uint8_t status = 0;
    std::string answer;
    if( !ReadAll(fd, &status, 1) || !ReadString(fd, answer) || status != 1 )
        return 1;

    if( kind == AskpassRequest::Kind::Secret ) {
        answer += '\n';
        const bool written = WriteAll(STDOUT_FILENO, answer.data(), answer.size());
        Wipe(answer);
        return written ? 0 : 1;
    }
    return 0; // a confirmation is given by the exit status alone
}

} // namespace nc::vfs::sftp
