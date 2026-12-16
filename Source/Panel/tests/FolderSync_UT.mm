// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "Tests.h"
#include <Panel/FolderSync.h>
#include <fstream>
#include <map>
#include <sys/time.h>

#define PREFIX "nc::panel::deep_compare::FolderSync "

// Built together with the other Panel tests: keep the helpers apart from theirs.
namespace folder_sync_ut {

using namespace nc::panel::deep_compare;

namespace {

constexpr time_t base_time = 1'700'000'000;

void WriteFile(const std::filesystem::path &_path, std::string_view _contents, time_t _mtime)
{
    std::filesystem::create_directories(_path.parent_path());
    std::ofstream(_path, std::ios::binary) << _contents;
    const timeval times[2] = {{.tv_sec = _mtime, .tv_usec = 0}, {.tv_sec = _mtime, .tv_usec = 0}};
    REQUIRE(utimes(_path.c_str(), times) == 0);
}

std::map<std::string, Difference>
CompareTrees(const std::filesystem::path &_left, const std::filesystem::path &_right, const Options &_options)
{
    auto &host = *TestEnv().vfs_native;
    const auto result = Compare(host, _left.native(), host, _right.native(), _options);
    REQUIRE(result);
    std::map<std::string, Difference> map;
    for( const auto &entry : *result )
        map.emplace(entry.path, entry.difference);
    return map;
}

constexpr Difference all_differences[] = {Difference::LeftOnly,
                                          Difference::RightOnly,
                                          Difference::LeftNewer,
                                          Difference::RightNewer,
                                          Difference::SizeDiffers,
                                          Difference::ContentDiffers,
                                          Difference::LinkDiffers,
                                          Difference::TypeDiffers,
                                          Difference::NameClash,
                                          Difference::Unreadable,
                                          Difference::Same};

} // namespace

} // namespace folder_sync_ut

TEST_CASE(PREFIX "one way to the right copies everything the right lacks or has differently")
{
    using namespace folder_sync_ut;
    constexpr auto mode = SyncMode::LeftToRight;
    CHECK(DecideSync(Difference::LeftOnly, mode) ==
          SyncDecision{.action = SyncAction::CopyToRight, .policy = ExistingItemPolicy::Skip});
    CHECK(DecideSync(Difference::LeftNewer, mode) ==
          SyncDecision{.action = SyncAction::CopyToRight, .policy = ExistingItemPolicy::ReplaceIfOlder});
    // A newer file on the target is replaced only after asking, never silently.
    CHECK(DecideSync(Difference::RightNewer, mode) ==
          SyncDecision{.action = SyncAction::CopyToRight, .policy = ExistingItemPolicy::Ask});
    for( const auto difference : {Difference::SizeDiffers, Difference::ContentDiffers, Difference::LinkDiffers} )
        CHECK(DecideSync(difference, mode) ==
              SyncDecision{.action = SyncAction::CopyToRight, .policy = ExistingItemPolicy::Ask});
    // Nothing is deleted, and ambiguous items are left alone.
    for( const auto difference : {Difference::RightOnly,
                                  Difference::TypeDiffers,
                                  Difference::NameClash,
                                  Difference::Unreadable,
                                  Difference::Same} )
        CHECK(DecideSync(difference, mode).action == SyncAction::None);
}

TEST_CASE(PREFIX "one way to the left mirrors one way to the right")
{
    using namespace folder_sync_ut;
    const auto mirror = [](Difference _difference) {
        switch( _difference ) {
            case Difference::LeftOnly:
                return Difference::RightOnly;
            case Difference::RightOnly:
                return Difference::LeftOnly;
            case Difference::LeftNewer:
                return Difference::RightNewer;
            case Difference::RightNewer:
                return Difference::LeftNewer;
            default:
                return _difference;
        }
    };
    for( const auto difference : all_differences ) {
        INFO(static_cast<int>(difference));
        const SyncDecision right = DecideSync(difference, SyncMode::LeftToRight);
        const SyncDecision left = DecideSync(mirror(difference), SyncMode::RightToLeft);
        CHECK(left.policy == right.policy);
        CHECK((left.action == SyncAction::CopyToLeft) == (right.action == SyncAction::CopyToRight));
        CHECK(left.action != SyncAction::CopyToRight);
        CHECK(right.action != SyncAction::CopyToLeft);
    }
}

TEST_CASE(PREFIX "both ways follows Sync Both Ways: missing and newer items only")
{
    using namespace folder_sync_ut;
    constexpr auto mode = SyncMode::BothWays;
    CHECK(DecideSync(Difference::LeftOnly, mode) ==
          SyncDecision{.action = SyncAction::CopyToRight, .policy = ExistingItemPolicy::Skip});
    CHECK(DecideSync(Difference::RightOnly, mode) ==
          SyncDecision{.action = SyncAction::CopyToLeft, .policy = ExistingItemPolicy::Skip});
    CHECK(DecideSync(Difference::LeftNewer, mode) ==
          SyncDecision{.action = SyncAction::CopyToRight, .policy = ExistingItemPolicy::ReplaceIfOlder});
    CHECK(DecideSync(Difference::RightNewer, mode) ==
          SyncDecision{.action = SyncAction::CopyToLeft, .policy = ExistingItemPolicy::ReplaceIfOlder});
    for( const auto difference : all_differences ) {
        INFO(static_cast<int>(difference));
        const SyncDirection both = SyncBothWays(difference);
        const SyncAction action = DecideSync(difference, mode).action;
        CHECK((both == SyncDirection::ToRight) == (action == SyncAction::CopyToRight));
        CHECK((both == SyncDirection::ToLeft) == (action == SyncAction::CopyToLeft));
    }
}

TEST_CASE(PREFIX "items only on the target are kept")
{
    using namespace folder_sync_ut;
    CHECK(OnlyOnTarget(Difference::RightOnly, SyncMode::LeftToRight));
    CHECK(OnlyOnTarget(Difference::LeftOnly, SyncMode::RightToLeft));
    CHECK_FALSE(OnlyOnTarget(Difference::LeftOnly, SyncMode::LeftToRight));
    CHECK_FALSE(OnlyOnTarget(Difference::RightOnly, SyncMode::BothWays));
    CHECK_FALSE(OnlyOnTarget(Difference::LeftOnly, SyncMode::BothWays));
    for( const auto mode : {SyncMode::LeftToRight, SyncMode::RightToLeft, SyncMode::BothWays} )
        for( const auto difference : all_differences )
            if( OnlyOnTarget(difference, mode) )
                CHECK(DecideSync(difference, mode).action == SyncAction::None);
}

TEST_CASE(PREFIX "ignoring dates compares files by size, and by bytes if asked to")
{
    using namespace folder_sync_ut;
    const TempTestDir dir;
    const auto left = dir.directory / "left";
    const auto right = dir.directory / "right";
    WriteFile(left / "touched.txt", "abc", base_time + 100);
    WriteFile(right / "touched.txt", "abc", base_time);
    WriteFile(left / "edited.txt", "abc", base_time);
    WriteFile(right / "edited.txt", "xyz", base_time + 100);
    WriteFile(left / "grown.txt", "abc", base_time + 100);
    WriteFile(right / "grown.txt", "abcdef", base_time);

    // The default stays as before: the newer file differs.
    const auto by_date = CompareTrees(left, right, Options{});
    CHECK(by_date.at("touched.txt") == Difference::LeftNewer);
    CHECK(by_date.at("edited.txt") == Difference::RightNewer);
    CHECK(by_date.at("grown.txt") == Difference::LeftNewer);

    Options options;
    options.ignore_date = true;
    const auto by_size = CompareTrees(left, right, options);
    CHECK(by_size.at("touched.txt") == Difference::Same);
    CHECK(by_size.at("edited.txt") == Difference::Same);
    CHECK(by_size.at("grown.txt") == Difference::SizeDiffers);

    options.compare_contents = true;
    const auto by_contents = CompareTrees(left, right, options);
    CHECK(by_contents.at("touched.txt") == Difference::Same);
    CHECK(by_contents.at("edited.txt") == Difference::ContentDiffers);
    CHECK(by_contents.at("grown.txt") == Difference::SizeDiffers);
}

TEST_CASE(PREFIX "without subfolders only the items directly in the two folders are compared")
{
    using namespace folder_sync_ut;
    const TempTestDir dir;
    const auto left = dir.directory / "left";
    const auto right = dir.directory / "right";
    WriteFile(left / "top.txt", "a", base_time + 100);
    WriteFile(right / "top.txt", "a", base_time);
    WriteFile(left / "common" / "inner.txt", "a", base_time + 100);
    WriteFile(right / "common" / "inner.txt", "a", base_time);
    WriteFile(left / "common" / "only-left.txt", "a", base_time);
    WriteFile(left / "left-folder" / "inner.txt", "a", base_time);
    WriteFile(right / "right-folder" / "inner.txt", "a", base_time);

    const auto deep = CompareTrees(left, right, Options{});
    CHECK(deep.at("common/inner.txt") == Difference::LeftNewer);
    CHECK(deep.at("common/only-left.txt") == Difference::LeftOnly);

    Options options;
    options.include_subfolders = false;
    const auto flat = CompareTrees(left, right, options);
    CHECK(flat.at("top.txt") == Difference::LeftNewer);
    // A folder on one side only would otherwise be copied with everything in it.
    CHECK_FALSE(flat.contains("left-folder"));
    CHECK_FALSE(flat.contains("right-folder"));
    CHECK_FALSE(flat.contains("common/inner.txt"));
    CHECK_FALSE(flat.contains("common/only-left.txt"));
    CHECK_FALSE(flat.contains("common"));

    options.report_common_folders = true;
    const auto listed = CompareTrees(left, right, options);
    CHECK(listed.at("common") == Difference::Same);
    CHECK_FALSE(listed.contains("common/inner.txt"));
}

#undef PREFIX
