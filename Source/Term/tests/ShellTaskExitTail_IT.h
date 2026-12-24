// Copyright (C) 2026 Das Commander contributors. Subject to GNU General Public License version 3.
#pragma once

#include <array>
#include <cerrno>
#include <fcntl.h>
#include <mutex>
#include <sys/select.h>
#include <sys/stat.h>
#include <unistd.h>

TEST_CASE(PREFIX "drains remaining PTY output before reporting shell death")
{
    const TempTestDir dir;
    const auto sync_fifo = dir.directory / "sync.fifo";
    const auto done_fifo = dir.directory / "done.fifo";
    REQUIRE(mkfifo(sync_fifo.c_str(), 0600) == 0);
    REQUIRE(mkfifo(done_fifo.c_str(), 0600) == 0);

    const int sync_fd = open(sync_fifo.c_str(), O_RDWR);
    REQUIRE(sync_fd >= 0);
    const auto close_sync = at_scope_end([sync_fd] { close(sync_fd); });

    const int done_fd = open(done_fifo.c_str(), O_RDONLY | O_NONBLOCK);
    REQUIRE(done_fd >= 0);
    const auto close_done = at_scope_end([done_fd] { close(done_fd); });

    std::mutex output_mutex;
    std::string output;
    bool phase1_triggered = false;
    std::promise<void> phase1_seen;
    auto phase1_future = phase1_seen.get_future();
    std::promise<void> release_io_queue;
    auto release_future = release_io_queue.get_future();
    std::atomic_bool released{false};
    bool death_recorded = false;
    std::string output_at_death;
    std::atomic_int prompts = 0;

    auto release = [&] {
        if( !released.exchange(true, std::memory_order_acq_rel) )
            release_io_queue.set_value();
    };

    ShellTask shell;
    // Release io_queue before ~ShellTask() waits on it if an assertion fails early.
    const auto ensure_release = at_scope_end([&] { release(); });

    IsolateShell(shell, dir);
    SECTION("/bin/bash")
    {
        shell.SetShellPath("/bin/bash");
        shell.AddCustomShellArgument("bash");
        shell.AddCustomShellArgument("--norc");
    }
    SECTION("/bin/zsh")
    {
        shell.SetShellPath("/bin/zsh");
        shell.AddCustomShellArgument("zsh");
        shell.AddCustomShellArgument("-f");
    }

    shell.SetOnPwdPrompt([&](std::string_view, bool) { ++prompts; });
    shell.SetOnChildOutput([&](const std::span<const std::byte> _data) {
        bool should_wait = false;
        {
            const std::lock_guard lock{output_mutex};
            output.append(reinterpret_cast<const char *>(_data.data()), _data.size());
            if( !phase1_triggered && output.contains("NC_PHASE1_READY") ) {
                phase1_triggered = true;
                should_wait = true;
            }
        }
        if( should_wait ) {
            phase1_seen.set_value();
            release_future.wait_for(5s);
        }
    });
    shell.SetOnStateChange([&](TaskState _state) {
        if( _state == TaskState::Dead ) {
            const std::lock_guard lock{output_mutex};
            if( !death_recorded ) {
                output_at_death = output;
                death_recorded = true;
            }
        }
    });

    REQUIRE(shell.Launch(dir.directory));
    REQUIRE(WaitFor([&] { return prompts == 1; }, 5s));

    const auto cmd =
        fmt::format("exec 3>'{}'; printf '1' >&3; printf '%s%s\\n' 'NC_PHASE1_' 'READY'; read -r nc_go < '{}'; "
                    "printf '%s%s\\n' 'NC_FINAL_' 'TAIL_MARKER'; exit\n",
                    done_fifo.native(),
                    sync_fifo.native());
    shell.WriteChildInput(cmd);

    REQUIRE(phase1_future.wait_for(5s) == std::future_status::ready);

    // Use select() rather than poll(): on macOS poll() does not reliably wake on FIFO writer EOF.
    const auto wait_readable = [](int _fd, std::chrono::milliseconds _timeout) {
        fd_set readfds;
        FD_ZERO(&readfds);
        FD_SET(_fd, &readfds);
        timeval tv{};
        tv.tv_sec = static_cast<time_t>(_timeout.count() / 1000);
        tv.tv_usec = static_cast<suseconds_t>((_timeout.count() % 1000) * 1000);
        return select(_fd + 1, &readfds, nullptr, nullptr, &tv) > 0;
    };

    char byte = 0;
    REQUIRE(wait_readable(done_fd, 5000ms));
    REQUIRE(read(done_fd, &byte, 1) == 1);
    REQUIRE(byte == '1');

    constexpr std::string_view go = "go\n";
    REQUIRE(write(sync_fd, go.data(), go.size()) == static_cast<ssize_t>(go.size()));

    const auto eof_deadline = nc::base::machtime() + 5s;
    bool saw_eof = false;
    while( nc::base::machtime() < eof_deadline ) {
        if( !wait_readable(done_fd, 100ms) )
            continue;
        std::array<char, 64> buf{};
        const ssize_t rc = read(done_fd, buf.data(), buf.size());
        if( rc == 0 ) {
            saw_eof = true;
            break;
        }
        if( rc < 0 && errno != EAGAIN && errno != EINTR )
            break;
    }
    REQUIRE(saw_eof);

    release();

    REQUIRE(WaitFor(
        [&] {
            const std::lock_guard lock{output_mutex};
            return death_recorded;
        },
        5s));

    std::string final_output;
    {
        const std::lock_guard lock{output_mutex};
        final_output = output_at_death;
    }
    REQUIRE(final_output.contains("NC_FINAL_TAIL_MARKER"));

    shell.SetOnChildOutput({});
    shell.SetOnStateChange({});
    shell.SetOnPwdPrompt({});
}
