// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.

#include "Tests.h"
#include "Task.h"
#include <string>
#include <string_view>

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

} // namespace TaskTest
