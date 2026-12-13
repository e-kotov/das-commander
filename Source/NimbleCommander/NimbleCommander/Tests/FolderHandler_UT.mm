// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "Tests.h"
#include <NimbleCommander/Core/FolderHandler.h>

#define PREFIX "FolderHandler "

using nc::core::FolderHandler;

namespace {

NSUserDefaults *MakeIsolatedDefaults(NSString *_suite)
{
    NSUserDefaults *const defaults = [[NSUserDefaults alloc] initWithSuiteName:_suite];
    [defaults removePersistentDomainForName:_suite];
    return defaults;
}

} // namespace

TEST_CASE(PREFIX "bookkeeping persists enabled flag and previous bundle ID safely")
{
    NSString *const suite = @"pro.ekotov.dascommander.tests.FolderHandler.bookkeeping";
    NSUserDefaults *const defaults = MakeIsolatedDefaults(suite);
    const auto cleanup = at_scope_end([&] { [defaults removePersistentDomainForName:suite]; });

    CHECK_FALSE(FolderHandler::IsEnabled(defaults));
    CHECK(FolderHandler::StoredPreviousBundleID(defaults) == nil);
    CHECK([FolderHandler::RestoreTargetBundleID(defaults) isEqualToString:@"com.apple.finder"]);

    // Never records self as the previous handler.
    FolderHandler::RememberPrevious(@"pro.ekotov.dascommander", @"pro.ekotov.dascommander", defaults);
    CHECK(FolderHandler::StoredPreviousBundleID(defaults) == nil);

    // Records a distinct previous handler and restores to it.
    FolderHandler::RememberPrevious(@"com.binarynights.ForkLift", @"pro.ekotov.dascommander", defaults);
    REQUIRE(FolderHandler::StoredPreviousBundleID(defaults) != nil);
    CHECK([FolderHandler::StoredPreviousBundleID(defaults) isEqualToString:@"com.binarynights.ForkLift"]);
    CHECK([FolderHandler::RestoreTargetBundleID(defaults) isEqualToString:@"com.binarynights.ForkLift"]);

    FolderHandler::SetEnabled(true, defaults);
    CHECK(FolderHandler::IsEnabled(defaults));

    FolderHandler::ForgetPrevious(defaults);
    FolderHandler::SetEnabled(false, defaults);
    CHECK_FALSE(FolderHandler::IsEnabled(defaults));
    CHECK(FolderHandler::StoredPreviousBundleID(defaults) == nil);
    CHECK([FolderHandler::RestoreTargetBundleID(defaults) isEqualToString:@"com.apple.finder"]);
}

TEST_CASE(PREFIX "ApplyStoredPreference re-asserts only when enabled and another app handles folders")
{
    NSString *const suite = @"pro.ekotov.dascommander.tests.FolderHandler.apply";
    NSUserDefaults *const defaults = MakeIsolatedDefaults(suite);
    const auto cleanup = at_scope_end([&] { [defaults removePersistentDomainForName:suite]; });

    SECTION("Disabled state drops stale stored previous ID without touching Launch Services")
    {
        FolderHandler::RememberPrevious(@"com.apple.finder", @"pro.ekotov.dascommander", defaults);
        REQUIRE(FolderHandler::StoredPreviousBundleID(defaults) != nil);

        int requests = 0;
        FolderHandler::ApplyStoredPreference(
            defaults,
            @"pro.ekotov.dascommander",
            [] { return @"com.apple.finder"; },
            [&] { ++requests; });

        CHECK(requests == 0);
        CHECK(FolderHandler::StoredPreviousBundleID(defaults) == nil);
    }

    SECTION("Enabled state skips re-register when already the active handler")
    {
        FolderHandler::SetEnabled(true, defaults);
        int requests = 0;
        FolderHandler::ApplyStoredPreference(
            defaults,
            @"pro.ekotov.dascommander",
            [] { return @"pro.ekotov.dascommander"; },
            [&] { ++requests; });

        CHECK(requests == 0);
    }

    SECTION("Enabled state re-asserts when another app took over public.folder")
    {
        FolderHandler::SetEnabled(true, defaults);
        int requests = 0;
        FolderHandler::ApplyStoredPreference(
            defaults,
            @"pro.ekotov.dascommander",
            [] { return @"com.apple.finder"; },
            [&] { ++requests; });

        CHECK(requests == 1);
    }
}
