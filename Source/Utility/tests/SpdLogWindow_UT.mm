// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include <Utility/SpdLogWindow.h>
#include <objc/runtime.h>
#include "UnitTests_main.h"

TEST_CASE("NCSpdLogWindowController keeps a single drain timer when shown repeatedly")
{
    [NSApplication sharedApplication];
    NCSpdLogWindowController *const controller = [[NCSpdLogWindowController alloc] initWithLogs:{}];
    const auto timer = [&] {
        return static_cast<NSTimer *>(
            object_getIvar(controller, class_getInstanceVariable(controller.class, "m_DrainTimer")));
    };
    [controller showWindow:nil];
    NSTimer *const first = timer();
    REQUIRE(first != nil);
    [controller showWindow:nil];
    CHECK(timer() == first);

    [controller.window close];
    CHECK_FALSE(first.valid);
    CHECK(timer() == nil);
}
