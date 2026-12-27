// Copyright (C) 2014-2023 Michael Kazakov. Subject to GNU General Public License version 3.
#include "Task.h"
#include <Base/CloseFrom.h>
#include <CoreFoundation/CoreFoundation.h>
#include <algorithm>
#include <array>
#include <cerrno>
#include <clocale>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fcntl.h>
#include <spawn.h>
#include <sys/ioctl.h>
#include <sys/select.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <termios.h>
#include <unistd.h>

extern char **environ;

namespace nc::term {

Task::Task() = default;

Task::~Task() = default;

void Task::SetOnChildOutput(std::function<void(const void *_d, size_t _sz)> _callback)
{
    const auto local = std::lock_guard{m_OnChildOutputLock};
    m_OnChildOutput = std::make_shared<decltype(_callback)>(std::move(_callback));
}

void Task::DoCalloutOnChildOutput(const void *_d, size_t _sz)
{
    m_OnChildOutputLock.lock();
    const auto clbk = m_OnChildOutput;
    m_OnChildOutputLock.unlock();

    if( clbk && *clbk && _sz && _d )
        (*clbk)(_d, _sz);
}

int Task::SetTermWindow(int _fd,
                        unsigned short _chars_width,
                        unsigned short _chars_height,
                        unsigned short _pix_width,
                        unsigned short _pix_height)
{
    struct winsize winsize;
    winsize.ws_col = _chars_width;
    winsize.ws_row = _chars_height;
    winsize.ws_xpixel = _pix_width;
    winsize.ws_ypixel = _pix_height;
    return ioctl(_fd, TIOCSWINSZ, &winsize);
}

int Task::SetupTermios(int _fd)
{
    struct termios term_sett; // Saved terminal settings

    // Save the defaults parameters of the slave side of the PTY
    tcgetattr(_fd, &term_sett);
    term_sett.c_iflag = ICRNL | IXON | IXANY | IMAXBEL | BRKINT;
    term_sett.c_oflag = OPOST | ONLCR;
    term_sett.c_cflag = CREAD | CS8 | HUPCL;
    term_sett.c_lflag = ICANON | ISIG | IEXTEN | ECHO | ECHOE | ECHOK | ECHOKE | ECHOCTL;
    term_sett.c_ispeed = B230400;
    term_sett.c_ospeed = B230400;
    term_sett.c_cc[VINTR] = 3; /* CTRL+C */
    term_sett.c_cc[VEOF] = 4;  /* CTRL+D */
    return tcsetattr(_fd, /*TCSADRAIN*/ TCSANOW, &term_sett);
}

void Task::SetupHandlesAndSID(int _slave_fd)
{
    // The slave side of the PTY becomes the standard input and outputs of the child process
    close(0); // Close standard input (current terminal)
    close(1); // Close standard output (current terminal)
    close(2); // Close standard error (current terminal)

    dup(_slave_fd); // PTY becomes standard input (0)
    dup(_slave_fd); // PTY becomes standard output (1)
    dup(_slave_fd); // PTY becomes standard error (2)

    // Make the current process a new session leader
    setsid();

    // As the child is a session leader, set the controlling terminal to be the slave side of the
    // PTY (Mandatory for programs like the shell to make them manage correctly their outputs)
    ioctl(0, TIOCSCTTY, 1);
}

static std::string GetLocale()
{
    // Keep a copy of the current locale setting for this process
    const char *backupLocale = setlocale(LC_CTYPE, nullptr);
    if( backupLocale != nullptr && !std::string_view{backupLocale}.empty() && std::string_view{backupLocale} != "C" ) {
        return backupLocale;
    }

    // Start with the locale
    std::string locale = "en"; // en as a backup for any possible error

    CFLocaleRef loc = CFLocaleCopyCurrent();
    CFStringRef ident = CFLocaleGetIdentifier(loc);

    if( auto l = CFStringGetCStringPtr(ident, kCFStringEncodingUTF8) )
        locale = l;
    else {
        char buf[256];
        if( CFStringGetCString(ident, buf, 255, kCFStringEncodingUTF8) )
            locale = buf;
    }
    CFRelease(loc);

    const std::string encoding = "UTF-8"; // hardcoded now. but how uses non-UTF8 nowdays?

    // check if locale + encoding is valid
    const std::string test = locale + '.' + encoding;
    if( nullptr != setlocale(LC_CTYPE, test.c_str()) )
        locale = test;

    // Check the locale is valid
    if( nullptr == setlocale(LC_CTYPE, locale.c_str()) )
        locale = "";

    // Restore locale and return
    setlocale(LC_CTYPE, backupLocale);
    return locale;
}

std::span<const std::pair<std::string, std::string>> Task::BuildEnv()
{
    [[clang::no_destroy]] static const std::vector<std::pair<std::string, std::string>> env = [] {
        std::vector<std::pair<std::string, std::string>> env;
        const std::string locale = GetLocale();
        if( !locale.empty() ) {
            env.emplace_back("LANG", locale);
            env.emplace_back("LC_COLLATE", locale);
            env.emplace_back("LC_CTYPE", locale);
            env.emplace_back("LC_MESSAGES", locale);
            env.emplace_back("LC_MONETARY", locale);
            env.emplace_back("LC_NUMERIC", locale);
            env.emplace_back("LC_TIME", locale);
        }
        else {
            env.emplace_back("LC_CTYPE", "UTF-8");
        }

        env.emplace_back("TERM", "xterm-256color");
        env.emplace_back("TERM_PROGRAM", "Nimble_Commander");
        return env;
    }();
    return env;
}

void Task::SetAdvertisesTrueColor(bool _enabled) noexcept
{
    m_AdvertisesTrueColor = _enabled;
}

std::vector<std::pair<std::string, std::string>> Task::ChildEnv() const
{
    const auto base = BuildEnv();
    std::vector<std::pair<std::string, std::string>> env(base.begin(), base.end());
    if( m_AdvertisesTrueColor )
        env.emplace_back("COLORTERM", "truecolor");
    return env;
}

std::vector<std::string> Task::BuildChildEnvEntries(std::span<const std::pair<std::string, std::string>> _base_env,
                                                    std::span<const std::pair<std::string, std::string>> _custom_env,
                                                    bool _add_bash_hist_control)
{
    std::vector<std::string> entries;
    auto set_entry = [&entries](std::string_view _key, std::string_view _value) {
        if( _key.empty() || _key.contains('=') )
            return;
        std::string entry;
        entry.reserve(_key.size() + 1 + _value.size());
        entry.append(_key);
        entry.push_back('=');
        entry.append(_value);
        for( auto &existing : entries ) {
            if( existing.size() > _key.size() && existing[_key.size()] == '=' &&
                std::string_view{existing}.starts_with(_key) ) {
                existing = std::move(entry);
                return;
            }
        }
        entries.push_back(std::move(entry));
    };

    if( environ != nullptr ) {
        for( char *const *p = environ; *p != nullptr; ++p ) {
            const std::string_view raw{*p};
            if( const auto eq = raw.find('='); eq != std::string_view::npos )
                set_entry(raw.substr(0, eq), raw.substr(eq + 1));
            else
                entries.emplace_back(raw);
        }
    }
    for( const auto &[key, value] : _base_env )
        set_entry(key, value);
    for( const auto &[key, value] : _custom_env )
        set_entry(key, value);
    if( _add_bash_hist_control )
        set_entry("HISTCONTROL", "ignorespace");
    return entries;
}

Task::WriteQueueResult
Task::WriteOrQueueAll(int _fd, std::string &_pending, std::string_view _data, size_t _max_pending_bytes)
{
    if( _data.empty() )
        return {.accepted = true, .written_now = 0, .hard_error = false};
    if( _fd < 0 )
        return {.accepted = false, .written_now = 0, .hard_error = true};
    if( _pending.size() >= _max_pending_bytes || _data.size() > _max_pending_bytes - _pending.size() )
        return {.accepted = false, .written_now = 0, .hard_error = false};

    size_t written = 0;
    if( _pending.empty() ) {
        while( written < _data.size() ) {
            const ssize_t rc = write(_fd, _data.data() + written, _data.size() - written);
            if( rc > 0 ) {
                written += static_cast<size_t>(rc);
            }
            else if( rc < 0 && errno == EINTR ) {
                continue;
            }
            else if( rc < 0 && (errno == EAGAIN || errno == EWOULDBLOCK) ) {
                break;
            }
            else {
                return {.accepted = false, .written_now = written, .hard_error = true};
            }
        }
    }
    if( written < _data.size() )
        _pending.append(_data.data() + written, _data.size() - written);
    return {.accepted = true, .written_now = written, .hard_error = false};
}

void Task::SetEnv(std::span<const std::pair<std::string, std::string>> _env)
{
    for( auto &i : _env )
        setenv(i.first.c_str(), i.second.c_str(), 1);
}

unsigned Task::ReadInputAsMuchAsAvailable(int _fd, void *_buf, unsigned _buf_sz, int _usec_wait)
{
    fd_set fdset;
    unsigned already_read = 0;
    int rc = 0;
    do {
        rc = static_cast<int>(read(_fd, static_cast<char *>(_buf) + already_read, _buf_sz - already_read));
        if( rc <= 0 )
            break;
        already_read += rc;

        FD_ZERO(&fdset);
        FD_SET(_fd, &fdset);
        timeval tt;
        tt.tv_sec = 0;
        tt.tv_usec = _usec_wait;
        rc = select(_fd + 1, &fdset, nullptr, nullptr, &tt);
    } while( rc >= 0 && FD_ISSET(_fd, &fdset) && already_read < _buf_sz );
    return already_read;
}

static size_t UnsafeControlSequenceLength(std::string_view _s, size_t _pos) noexcept
{
    const auto b0 = static_cast<unsigned char>(_s[_pos]);
    if( b0 < 0x20 || b0 == 0x7F )
        return 1;
    // UTF-8 C1 controls U+0080..U+009F (0xC2 0x80..0x9F)
    if( b0 == 0xC2 && _pos + 1 < _s.size() ) {
        const auto b1 = static_cast<unsigned char>(_s[_pos + 1]);
        if( b1 >= 0x80 && b1 <= 0x9F )
            return 2;
    }
    // UTF-8 Line Separator U+2028 and Paragraph Separator U+2029 (0xE2 0x80 0xA8..0xA9)
    if( b0 == 0xE2 && _pos + 2 < _s.size() ) {
        const auto b1 = static_cast<unsigned char>(_s[_pos + 1]);
        const auto b2 = static_cast<unsigned char>(_s[_pos + 2]);
        if( b1 == 0x80 && (b2 == 0xA8 || b2 == 0xA9) )
            return 3;
    }
    return 0;
}

bool Task::IsSafeForShellFeed(std::string_view _feed) noexcept
{
    for( size_t i = 0; i < _feed.size(); ++i ) {
        if( UnsafeControlSequenceLength(_feed, i) != 0 )
            return false;
    }
    return true;
}

std::string Task::EscapeShellFeed(std::string_view _feed)
{
    static constexpr char to_esc[] = {'|', '&', ';', '<', '>', '(', ')', '$', '\'', '\\', '\"', '`',
                                      ' ', '!', '[', ']', '*', '?', '{', '}', '~',  '#',  '=',  '^'};
    std::string result;
    result.reserve(_feed.length());
    for( size_t i = 0; i < _feed.size(); ) {
        if( const size_t skip = UnsafeControlSequenceLength(_feed, i); skip != 0 ) {
            i += skip;
            continue;
        }
        const char c = _feed[i++];
        if( std::ranges::any_of(to_esc, [c](char e) { return c == e; }) )
            result += '\\';
        result += c;
    }
    return result;
}

static const char *GetImgNameFromPath(const char *_path)
{
    if( !_path )
        return "";
    const char *img_name = strrchr(_path, '/');
    if( img_name )
        img_name++;
    else
        img_name = _path;
    return img_name;
}

int Task::RunDetachedProcess(const std::string &_process_path, const std::vector<std::string> &_args)
{
    if( access(_process_path.c_str(), F_OK | X_OK) < 0 )
        return -1;

    // Use posix_spawn with POSIX_SPAWN_CLOEXEC_DEFAULT instead of fork()+malloc()+CloseFrom()+execvp()
    // so launching from a multithreaded Cocoa process never deadlocks on libmalloc locks post-fork.
    std::vector<char *> argv;
    argv.reserve(_args.size() + 2);
    argv.push_back(const_cast<char *>(GetImgNameFromPath(_process_path.c_str())));
    for( const auto &arg : _args )
        argv.push_back(const_cast<char *>(arg.c_str()));
    argv.push_back(nullptr);

    posix_spawnattr_t attr;
    if( const int init_rc = posix_spawnattr_init(&attr); init_rc != 0 ) {
        errno = init_rc;
        return -1;
    }
    int err = posix_spawnattr_setflags(&attr, POSIX_SPAWN_CLOEXEC_DEFAULT);
    posix_spawn_file_actions_t file_actions;
    bool have_fa = false;
    if( err == 0 ) {
        const int fa_rc = posix_spawn_file_actions_init(&file_actions);
        if( fa_rc != 0 ) {
            err = fa_rc;
        }
        else {
            have_fa = true;
            // Explicitly inherit open stdin/stdout/stderr so POSIX_SPAWN_CLOEXEC_DEFAULT only closes higher FDs.
            for( const int fd : std::array<int, 3>{STDIN_FILENO, STDOUT_FILENO, STDERR_FILENO} ) {
                if( fcntl(fd, F_GETFD) != -1 ) {
                    if( const int inh_rc = posix_spawn_file_actions_addinherit_np(&file_actions, fd); inh_rc != 0 ) {
                        err = inh_rc;
                        break;
                    }
                }
            }
        }
    }

    pid_t pid = -1;
    if( err == 0 )
        err = posix_spawn(&pid, _process_path.c_str(), &file_actions, &attr, argv.data(), environ);
    if( have_fa )
        posix_spawn_file_actions_destroy(&file_actions);
    posix_spawnattr_destroy(&attr);
    if( err != 0 ) {
        errno = err;
        return -1;
    }
    return static_cast<int>(pid);
}

} // namespace nc::term
