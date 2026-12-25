// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.

#include "Tests.h"
#include "Task.h"
#include <cerrno>
#include <fcntl.h>
#include <filesystem>
#include <fstream>
#include <string>
#include <string_view>
#include <sys/wait.h>
#include <unistd.h>

#define PREFIX "nc::term::Task "

namespace TaskTest {

using nc::term::Task;

static std::string FindEnv(const Task &_task, std::string_view _key)
{
    for( const auto &[key, value] : _task.ChildEnv() )
        if( key == _key )
            return value;
    return {};
}

TEST_CASE(PREFIX "ChildEnv advertises 24-bit colour only when enabled")
{
    Task task;
    CHECK(FindEnv(task, "TERM") == "xterm-256color");
    CHECK(FindEnv(task, "TERM_PROGRAM") == "Nimble_Commander");
    CHECK(FindEnv(task, "COLORTERM").empty());

    task.SetAdvertisesTrueColor(true);
    CHECK(FindEnv(task, "COLORTERM") == "truecolor");
    CHECK(FindEnv(task, "TERM") == "xterm-256color");

    task.SetAdvertisesTrueColor(false);
    CHECK(FindEnv(task, "COLORTERM").empty());
}

TEST_CASE(PREFIX "RunDetachedProcess spawns child and closes non-standard descriptors")
{
    int fds[2] = {-1, -1};
    REQUIRE(pipe(fds) == 0);
    // Explicitly ensure FD_CLOEXEC is clear so POSIX_SPAWN_CLOEXEC_DEFAULT is what closes it.
    REQUIRE(fcntl(fds[1], F_SETFD, 0) == 0);
    const std::string probe_fd = std::to_string(fds[1]);
    const auto out_path = std::filesystem::temp_directory_path() / ("das_task_ut_" + std::to_string(getpid()) + ".txt");
    std::filesystem::remove(out_path);

    const int pid =
        Task::RunDetachedProcess("/bin/sh",
                                 {"-c",
                                  "if (true >&" + probe_fd + ") 2>/dev/null; then echo OPEN; else echo CLOSED; fi > '" +
                                      out_path.string() + "'"});
    REQUIRE(pid > 0);
    int status = 0;
    REQUIRE(waitpid(pid, &status, 0) == pid);
    close(fds[0]);
    close(fds[1]);

    std::ifstream in(out_path);
    std::string line;
    std::getline(in, line);
    std::filesystem::remove(out_path);
    CHECK(line == "CLOSED");

    errno = 0;
    CHECK(Task::RunDetachedProcess("/nonexistent/binary/path", {}) == -1);
    CHECK(errno != 0);
}

} // namespace TaskTest
