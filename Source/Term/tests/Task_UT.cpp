// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.

#include "Tests.h"
#include "SingleTask.h"
#include "Task.h"
#include <cerrno>
#include <chrono>
#include <condition_variable>
#include <fcntl.h>
#include <filesystem>
#include <fstream>
#include <mutex>
#include <string>
#include <string_view>
#include <sys/stat.h>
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

TEST_CASE(PREFIX "WriteOrQueueAll preserves large bracketed pastes and rejects over-cap writes atomically")
{
    int fds[2] = {-1, -1};
    REQUIRE(pipe(fds) == 0);
    REQUIRE(fcntl(fds[0], F_SETFL, O_NONBLOCK) == 0);
    REQUIRE(fcntl(fds[1], F_SETFL, O_NONBLOCK) == 0);

    // Payload larger than the old 256 KiB cap must be preserved completely (including closing paste marker).
    const std::string paste = "\x1b[200~" + std::string(size_t{300} * 1024, 'x') + "\x1b[201~";
    std::string pending;
    const auto res = Task::WriteOrQueueAll(fds[1], pending, paste, size_t{16} * 1024 * 1024);
    CHECK(res.accepted);
    CHECK_FALSE(res.hard_error);
    CHECK(res.written_now + pending.size() == paste.size());

    std::string received;
    received.reserve(paste.size());
    char buf[8192];
    while( true ) {
        const ssize_t n = read(fds[0], buf, sizeof(buf));
        if( n > 0 )
            received.append(buf, static_cast<size_t>(n));
        else
            break;
    }
    received.append(pending);
    CHECK(received == paste);
    CHECK(received.ends_with("\x1b[201~"));

    // Over-cap write must reject atomically with 0 bytes written or queued and leave existing pending bytes intact.
    std::string bounded = "existing!!";
    const auto rejected = Task::WriteOrQueueAll(fds[1], bounded, "0123456789AB\n", 20);
    CHECK_FALSE(rejected.accepted);
    CHECK_FALSE(rejected.hard_error);
    CHECK(rejected.written_now == 0);
    CHECK(bounded == "existing!!");

    close(fds[0]);
    close(fds[1]);
}

TEST_CASE(PREFIX "SingleTask Launch rejects empty paths and runs shebang-less scripts via /bin/sh")
{
    using namespace std::chrono_literals;
    nc::term::SingleTask invalid_task;
    CHECK_FALSE(invalid_task.Launch(nullptr, nullptr, 80, 24));
    CHECK_FALSE(invalid_task.Launch("", nullptr, 80, 24));

    const auto script_path =
        std::filesystem::temp_directory_path() / ("das_singletask_noshebang_" + std::to_string(getpid()) + ".sh");
    {
        std::ofstream out(script_path);
        REQUIRE(out.is_open());
        out << "printf 'NO_SHEBANG:%s\\n' \"$1\"\n";
    }
    REQUIRE(chmod(script_path.c_str(), 0755) == 0);

    std::mutex mtx;
    std::condition_variable cv;
    std::string output;
    bool died = false;

    nc::term::SingleTask task;
    task.SetOnChildOutput([&](const void *_d, size_t _sz) {
        const std::lock_guard lock{mtx};
        output.append(static_cast<const char *>(_d), _sz);
        cv.notify_all();
    });
    task.SetOnChildDied([&] {
        const std::lock_guard lock{mtx};
        died = true;
        cv.notify_all();
    });

    const bool launched = task.Launch(script_path.c_str(), "hello", 80, 24);
    if( launched ) {
        std::unique_lock lock{mtx};
        CHECK(cv.wait_for(lock, 5s, [&] { return died && output.contains("NO_SHEBANG:hello"); }));
    }
    task.Terminate();
    std::filesystem::remove(script_path);
    REQUIRE(launched);
}

} // namespace TaskTest
