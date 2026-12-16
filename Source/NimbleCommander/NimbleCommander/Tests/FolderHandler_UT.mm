// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "Tests.h"
#include <Base/algo.h>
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
