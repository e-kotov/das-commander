// Copyright (C) 2026 Nimble Commander-Fork contributors. Subject to GNU General Public License version 3.
#include "Tests.h"
#include <dirent.h>
#include <unistd.h>
#include <NimbleCommander/States/FilePanels/Helpers/FolderBriefInfo.h>
#include <Utility/FSEventsFileUpdateImpl.h>
#include <Utility/NativeFSManagerImpl.h>
#include <VFS/Native.h>
#include <VFS/VFSListingInput.h>
#include <fstream>

namespace {

using namespace nc;
using namespace nc::panel;

VFSHost &NativeHost()
{
    struct Environment {
        utility::FSEventsFileUpdateImpl fsevents;
        utility::NativeFSManagerImpl fs_manager;
        std::shared_ptr<vfs::NativeHost> host = std::make_shared<vfs::NativeHost>(fs_manager, fsevents);
    };
    [[clang::no_destroy]] static Environment environment;
    return *environment.host;
}

VFSListingItem FindItem(const VFSListing &_listing, std::string_view _name)
{
    for( unsigned index = 0; index < _listing.Count(); ++index )
        if( _listing.Filename(index) == _name )
            return _listing.Item(index);
    FAIL("Fixture item was not in listing: " << _name);
    return {};
}

} // namespace

TEST_CASE("FolderBriefInfo is available for ordinary native directories")
{
    const TempTestDir tmp;
    std::filesystem::create_directory(tmp.directory / "Regular");
    const auto bundle_info = tmp.directory / "Bundle.app" / "Contents" / "Info.plist";
    std::filesystem::create_directories(bundle_info.parent_path());
    std::ofstream(bundle_info) << R"(<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict><key>CFBundlePackageType</key><string>APPL</string></dict></plist>)";
    std::ofstream(tmp.directory / "file") << "hello";

    const auto listing = NativeHost().FetchDirectoryListing(tmp.directory.native(), 0, {});
    REQUIRE(listing);
    CHECK(ShouldShowFolderBriefInfo(FindItem(**listing, "Regular")));
    CHECK_FALSE(ShouldShowFolderBriefInfo(FindItem(**listing, "Bundle.app")));
    CHECK_FALSE(ShouldShowFolderBriefInfo(FindItem(**listing, "..")));
    CHECK_FALSE(ShouldShowFolderBriefInfo(FindItem(**listing, "file")));
    CHECK_FALSE(ShouldShowFolderBriefInfo({}));

    vfs::ListingInput remote;
    remote.hosts[0] = VFSHost::DummyHost();
    remote.directories[0] = tmp.directory.native() + "/";
    remote.filenames.emplace_back("Regular");
    remote.unix_modes.emplace_back(S_IFDIR | 0755);
    remote.unix_types.emplace_back(DT_DIR);
    const auto remote_listing = VFSListing::Build(std::move(remote));
    CHECK_FALSE(ShouldShowFolderBriefInfo(remote_listing->Item(0)));
}

TEST_CASE("FolderBriefInfo formats permission and special bits")
{
    CHECK(FormatPosixPermissions(S_IFDIR | 0755) == "drwxr-xr-x (0755)");
    CHECK(FormatPosixPermissions(S_IFLNK | 0777) == "lrwxrwxrwx (0777)");
    CHECK(FormatPosixPermissions(S_IFDIR | S_ISUID | 0644) == "drwSr--r-- (4644)");
    CHECK(FormatPosixPermissions(S_IFDIR | S_ISGID | 0750) == "drwxr-s--- (2750)");
    CHECK(FormatPosixPermissions(S_IFDIR | S_ISVTX | 0777) == "drwxrwxrwt (1777)");
}

TEST_CASE("FolderBriefInfo lists a bounded sample and counts all visible direct items")
{
    const TempTestDir tmp;
    std::filesystem::create_directory(tmp.directory / "beta");
    std::filesystem::create_directory(tmp.directory / "Alpha");
    std::filesystem::create_directory(tmp.directory / ".hidden");
    std::filesystem::create_directory(tmp.directory / "$RECYCLE.BIN");
    std::ofstream(tmp.directory / "Alpha" / "nested.txt") << "nested";
    std::ofstream(tmp.directory / "B.txt") << "longer";
    std::ofstream(tmp.directory / "a.txt") << "text";
    std::ofstream(tmp.directory / "Thumbs.db") << "metadata";
    std::filesystem::create_symlink("beta", tmp.directory / "z-link");

    const auto sample = CollectFolderDirectContents(NativeHost(), tmp.directory.native(), false, 4);
    REQUIRE(sample);
    CHECK(sample->folder_count == 3);
    CHECK(sample->file_count == 2);
    REQUIRE(sample->preview_items.size() == 4);
    CHECK(sample->preview_items[0].name == "Alpha");
    CHECK(sample->preview_items[1].name == "beta");
    CHECK(sample->preview_items[2].name == "z-link");
    CHECK(sample->preview_items[2].is_dir);
    CHECK(sample->preview_items[2].is_symlink);
    CHECK(sample->preview_items[3].name == "a.txt");

    const auto with_hidden = CollectFolderDirectContents(NativeHost(), tmp.directory.native(), true, 15);
    REQUIRE(with_hidden);
    REQUIRE(with_hidden->preview_items.size() == 6);
    CHECK(with_hidden->folder_count == 4);
    CHECK(with_hidden->file_count == 2);
    CHECK(with_hidden->preview_items.front().name == ".hidden");
    CHECK(with_hidden->preview_items.back().name == "B.txt");
}

TEST_CASE("FolderBriefInfo distinguishes empty, missing and cancelled contents")
{
    const TempTestDir tmp;
    const auto empty = CollectFolderDirectContents(NativeHost(), tmp.directory.native(), false, 15);
    REQUIRE(empty);
    CHECK(empty->folder_count == 0);
    CHECK(empty->file_count == 0);
    CHECK(empty->preview_items.empty());

    const auto missing = CollectFolderDirectContents(NativeHost(), (tmp.directory / "missing").native(), false, 15);
    REQUIRE_FALSE(missing);
    CHECK(missing.error() == Error{Error::POSIX, ENOENT});

    const auto cancelled =
        CollectFolderDirectContents(NativeHost(), tmp.directory.native(), true, 15, [] { return true; });
    REQUIRE_FALSE(cancelled);
    CHECK(cancelled.error() == Error{Error::POSIX, ECANCELED});
}

TEST_CASE("FolderBriefInfo recursive sizing discards a cancelled native traversal")
{
    const TempTestDir tmp;
    for( int i = 0; i < 8; ++i ) {
        const auto directory = tmp.directory / std::to_string(i);
        std::filesystem::create_directory(directory);
        std::ofstream(directory / "payload") << std::string(1024, 'x');
    }

    std::filesystem::create_directories(tmp.directory / "0" / "nested");
    std::ofstream(tmp.directory / "0" / "nested" / "more") << "123";
    const auto full = NativeHost().CalculateDirectorySize(tmp.directory.native());
    REQUIRE(full);
    CHECK(*full == 8195);

    int checks = 0;
    const auto cancelled = NativeHost().CalculateDirectorySize(tmp.directory.native(), [&] { return ++checks > 12; });
    REQUIRE_FALSE(cancelled);
    CHECK(cancelled.error() == Error{Error::POSIX, ECANCELED});
}

TEST_CASE("FolderBriefInfo recursive sizing reports an unreadable root and skips unreadable children")
{
    if( geteuid() == 0 )
        SKIP("Root can read a directory regardless of its permission bits");
    const TempTestDir tmp;
    const auto child = tmp.directory / "child";
    REQUIRE(std::filesystem::create_directory(child));
    std::ofstream(tmp.directory / "visible.txt") << "hello";
    REQUIRE(chmod(child.c_str(), 0000) == 0);
    const auto root_size = NativeHost().CalculateDirectorySize(child.native());
    const auto parent_size = NativeHost().CalculateDirectorySize(tmp.directory.native());
    REQUIRE(chmod(child.c_str(), 0700) == 0);
    REQUIRE_FALSE(root_size);
    CHECK(root_size.error() == Error{Error::POSIX, EACCES});
    REQUIRE(parent_size);
    CHECK(*parent_size == 5);
}
