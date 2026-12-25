// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "Tests.h"

#include <Config/ConfigImpl.h>
#include <Config/NonPersistentOverwritesStorage.h>
#include <NimbleCommander/Preferences/SettingsModernPanes.h>
#include <NimbleCommander/Preferences/SettingsSearch.h>
#include <NimbleCommander/States/FilePanels/Helpers/AppBundleBehavior.h>
#include <Utility/FSEventsFileUpdateImpl.h>
#include <Utility/NativeFSManagerImpl.h>
#include <VFS/Native.h>
#include <VFS/VFSListingInput.h>
#include <dirent.h>
#include <fstream>
#include <memory>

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

nc::config::ConfigImpl
MakeTestConfig(std::string_view _defaults_json = R"({"filePanel":{"general":{"launchAppBundlesOnEnter":false}}})")
{
    return nc::config::ConfigImpl{_defaults_json, std::make_shared<nc::config::NonPersistentOverwritesStorage>("")};
}

} // namespace

TEST_CASE("AppBundleBehavior identifies only native .app directories")
{
    const TempTestDir tmp;
    std::filesystem::create_directory(tmp.directory / "Sample.app");
    std::filesystem::create_directory(tmp.directory / "Upper.APP");
    std::filesystem::create_directory(tmp.directory / "Regular");
    std::filesystem::create_directory(tmp.directory / "Plugin.bundle");
    std::ofstream(tmp.directory / "NotADir.app") << "plain file";
    std::ofstream(tmp.directory / "readme.txt") << "text";

    const auto listing = NativeHost().FetchDirectoryListing(tmp.directory.native(), 0, {});
    REQUIRE(listing);

    const auto app_item = FindItem(**listing, "Sample.app");
    const auto upper_app_item = FindItem(**listing, "Upper.APP");
    const auto dir_item = FindItem(**listing, "Regular");
    const auto bundle_item = FindItem(**listing, "Plugin.bundle");
    const auto file_with_app_ext = FindItem(**listing, "NotADir.app");
    const auto dot_dot = FindItem(**listing, "..");

    CHECK(IsAppBundle(app_item));
    CHECK(IsAppBundle(upper_app_item));
    CHECK_FALSE(IsAppBundle(dir_item));
    CHECK_FALSE(IsAppBundle(bundle_item));
    CHECK_FALSE(IsAppBundle(file_with_app_ext));
    CHECK_FALSE(IsAppBundle(dot_dot));
    CHECK_FALSE(IsAppBundle({}));

    vfs::ListingInput non_native;
    non_native.hosts[0] = VFSHost::DummyHost();
    non_native.directories[0] = "/remote/";
    non_native.filenames.emplace_back("Remote.app");
    non_native.unix_modes.emplace_back(S_IFDIR | 0755);
    non_native.unix_types.emplace_back(DT_DIR);
    const auto non_native_listing = VFSListing::Build(std::move(non_native));
    CHECK_FALSE(IsAppBundle(non_native_listing->Item(0)));
}

TEST_CASE("AppBundleBehavior Enter policy defaults to false and respects opt-in and force-enter")
{
    const TempTestDir tmp;
    std::filesystem::create_directory(tmp.directory / "Sample.app");
    std::filesystem::create_directory(tmp.directory / "Regular");
    const auto listing = NativeHost().FetchDirectoryListing(tmp.directory.native(), 0, {});
    REQUIRE(listing);

    const auto app_item = FindItem(**listing, "Sample.app");
    const auto dir_item = FindItem(**listing, "Regular");

    auto config = MakeTestConfig();
    CHECK_FALSE(ShouldLaunchAppBundlesOnEnterFromConfig(config));
    CHECK_FALSE(ShouldLaunchAppBundleOnEnter(app_item, ShouldLaunchAppBundlesOnEnterFromConfig(config), false));

    config.Set(kConfigLaunchAppBundlesOnEnter, true);
    CHECK(ShouldLaunchAppBundlesOnEnterFromConfig(config));
    CHECK(ShouldLaunchAppBundleOnEnter(app_item, ShouldLaunchAppBundlesOnEnterFromConfig(config), false));
    CHECK_FALSE(ShouldLaunchAppBundleOnEnter(app_item, ShouldLaunchAppBundlesOnEnterFromConfig(config), true));
    CHECK_FALSE(ShouldLaunchAppBundleOnEnter(dir_item, ShouldLaunchAppBundlesOnEnterFromConfig(config), false));

    vfs::ListingInput non_native;
    non_native.hosts[0] = VFSHost::DummyHost();
    non_native.directories[0] = "/remote/";
    non_native.filenames.emplace_back("Remote.app");
    non_native.unix_modes.emplace_back(S_IFDIR | 0755);
    non_native.unix_types.emplace_back(DT_DIR);
    const auto non_native_listing = VFSListing::Build(std::move(non_native));
    CHECK_FALSE(ShouldLaunchAppBundleOnEnter(non_native_listing->Item(0), true, false));

    const auto missing_key_config = MakeTestConfig("{}");
    CHECK_FALSE(ShouldLaunchAppBundlesOnEnterFromConfig(missing_key_config));
}

TEST_CASE("AppBundleBehavior Show Package Contents menu eligibility and wiring")
{
    const TempTestDir tmp;
    std::filesystem::create_directory(tmp.directory / "One.app");
    std::filesystem::create_directory(tmp.directory / "Two.app");
    std::filesystem::create_directory(tmp.directory / "Folder");
    const auto listing = NativeHost().FetchDirectoryListing(tmp.directory.native(), 0, {});
    REQUIRE(listing);

    const std::vector<VFSListingItem> single_app = {FindItem(**listing, "One.app")};
    const std::vector<VFSListingItem> two_apps = {FindItem(**listing, "One.app"), FindItem(**listing, "Two.app")};
    const std::vector<VFSListingItem> single_dir = {FindItem(**listing, "Folder")};

    CHECK(ShouldShowPackageContentsMenuItem(single_app));
    CHECK_FALSE(ShouldShowPackageContentsMenuItem(two_apps));
    CHECK_FALSE(ShouldShowPackageContentsMenuItem(single_dir));
    CHECK_FALSE(ShouldShowPackageContentsMenuItem({}));

    NSMenu *const menu = [NSMenu new];
    NSObject *const target = [NSObject new];
    const SEL action = NSSelectorFromString(@"OnShowPackageContents:");
    CHECK(AddShowPackageContentsMenuItemIfEligible(menu, single_app, target, action));
    REQUIRE(menu.numberOfItems == 1);
    NSMenuItem *const item = [menu itemAtIndex:0];
    CHECK([item.title isEqualToString:@"Show Package Contents"]);
    CHECK(item.target == target);
    CHECK(item.action == action);

    CHECK_FALSE(AddShowPackageContentsMenuItemIfEligible(menu, two_apps, target, action));
    CHECK(menu.numberOfItems == 1);
}

TEST_CASE("AppBundleBehavior settings switch syncs config and is discoverable in Settings search")
{
    auto config = MakeTestConfig();
    NCAppBundleLaunchSwitch *const controller = [[NCAppBundleLaunchSwitch alloc] initWithConfig:config];
    NSSwitch *const sw = controller.launchSwitch;
    REQUIRE(sw != nil);
    CHECK(sw.state == NSControlStateValueOff);

    sw.state = NSControlStateValueOn;
    [sw sendAction:sw.action to:sw.target];
    CHECK(config.GetBool(kConfigLaunchAppBundlesOnEnter));

    sw.state = NSControlStateValueOff;
    [sw sendAction:sw.action to:sw.target];
    CHECK_FALSE(config.GetBool(kConfigLaunchAppBundlesOnEnter));

    NSView *const legacy = [[NSView alloc] initWithFrame:NSMakeRect(0., 0., 500., 400.)];
    NSView *const pane = NCModernizeGeneralPaneView(legacy, nil, nil, sw);
    NSArray<NCSettingsSearchEntry *> *const entries =
        [NCSettingsSearch entriesForPaneView:pane identifier:@"PreferencesWindowGeneralTab" title:@"General"];

    bool found = false;
    for( NCSettingsSearchEntry *entry in entries ) {
        if( [entry.title isEqualToString:@"Open .app bundles on Enter"] ) {
            found = true;
            CHECK([entry.breadcrumb isEqualToString:@"General › Applications"]);
            break;
        }
    }
    CHECK(found);
}
