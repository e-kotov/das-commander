// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "Tests.h"
#include <NimbleCommander/Core/ExternalReveal.h>

#define PREFIX "nc::core::PlanExternalReveal "

using nc::core::ExternalRevealPlan;
using nc::core::ExternalRevealTarget;
using nc::core::ExternalRevealTargetFromConfigValue;
using nc::core::PlanExternalReveal;

TEST_CASE(PREFIX "reads the setting and falls back to a new tab")
{
    CHECK(ExternalRevealTargetFromConfigValue(0) == ExternalRevealTarget::NewTab);
    CHECK(ExternalRevealTargetFromConfigValue(1) == ExternalRevealTarget::CurrentTab);
    CHECK(ExternalRevealTargetFromConfigValue(2) == ExternalRevealTarget::NewWindow);
    CHECK(ExternalRevealTargetFromConfigValue(3) == ExternalRevealTarget::NewTab);
    CHECK(ExternalRevealTargetFromConfigValue(-1) == ExternalRevealTarget::NewTab);
}

TEST_CASE(PREFIX "opens a new tab in the frontmost window by default")
{
    CHECK(PlanExternalReveal(ExternalRevealTarget::NewTab, true) ==
          ExternalRevealPlan{.use_frontmost_window = true, .open_new_tab = true});
}

TEST_CASE(PREFIX "reuses the current tab when asked to")
{
    CHECK(PlanExternalReveal(ExternalRevealTarget::CurrentTab, true) ==
          ExternalRevealPlan{.use_frontmost_window = true, .open_new_tab = false});
}

TEST_CASE(PREFIX "opens a new window when asked to, even with a window open")
{
    CHECK(PlanExternalReveal(ExternalRevealTarget::NewWindow, true) ==
          ExternalRevealPlan{.use_frontmost_window = false, .open_new_tab = false});
}

TEST_CASE(PREFIX "opens one window without an extra tab when no window is open")
{
    for( const auto target :
         {ExternalRevealTarget::NewTab, ExternalRevealTarget::CurrentTab, ExternalRevealTarget::NewWindow} )
        CHECK(PlanExternalReveal(target, false) ==
              ExternalRevealPlan{.use_frontmost_window = false, .open_new_tab = false});
}
