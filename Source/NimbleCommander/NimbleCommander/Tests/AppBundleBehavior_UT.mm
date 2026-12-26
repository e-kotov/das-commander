// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "Tests.h"

#include <Config/ConfigImpl.h>
#include <Config/NonPersistentOverwritesStorage.h>
#include <NimbleCommander/Preferences/SettingsModernPanes.h>
#include <NimbleCommander/Preferences/SettingsSearch.h>
#include <NimbleCommander/States/FilePanels/Actions/Enter.h>
#include <NimbleCommander/States/FilePanels/Actions/GoToFolder.h>
#include <NimbleCommander/States/FilePanels/Helpers/AppBundleBehavior.h>
#include <NimbleCommander/States/FilePanels/PanelController.h>
#include <Utility/FSEventsFileUpdateImpl.h>
#include <Utility/NativeFSManagerImpl.h>
#include <VFS/Native.h>
#include <VFS/VFSListingInput.h>
#include <chrono>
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

constexpr std::string_view kDefaultTestConfigJSON =
    R"({"filePanel":{"general":{"launchAppBundlesOnEnter":false,"archivesExtensionsWhitelist":"zip"}}})";

nc::config::ConfigImpl MakeTestConfig(std::string_view _defaults_json = kDefaultTestConfigJSON)
{
    return nc::config::ConfigImpl{_defaults_json, std::make_shared<nc::config::NonPersistentOverwritesStorage>("")};
}

void DrainMainQueueForTest()
{
    __block bool reached = false;
    dispatch_async(dispatch_get_main_queue(), ^{
      reached = true;
    });
    const auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(2);
    while( !reached && std::chrono::steady_clock::now() < deadline )
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.01, false);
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
    @autoreleasepool {
        [NSApplication sharedApplication];
        NCAppBundleLaunchSwitch *const controller = [[NCAppBundleLaunchSwitch alloc] initWithConfig:config];
        NSSwitch *const sw = controller.launchSwitch;
        REQUIRE(sw != nil);
        CHECK(sw.state == NSControlStateValueOff);

        sw.state = NSControlStateValueOn;
        REQUIRE([sw sendAction:sw.action to:sw.target]);
        CHECK(config.GetBool(kConfigLaunchAppBundlesOnEnter));

        sw.state = NSControlStateValueOff;
        REQUIRE([sw sendAction:sw.action to:sw.target]);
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
        [controller invalidate];
    }
    DrainMainQueueForTest();
}

@interface NCEnterTestPanelViewStub : NSObject
@property(nonatomic) VFSListingItem item;
@end

@implementation NCEnterTestPanelViewStub
@synthesize item = _item;
@end

@interface NCEnterTestPanelControllerStub : NSObject
@property(nonatomic) NCEnterTestPanelViewStub *view;
@property(nonatomic) std::vector<VFSListingItem> selectedEntriesOrFocusedEntryWithDotDot;
@property(nonatomic) std::string lastRequestedDirectory;
- (std::expected<void, nc::Error>)GoToDirWithContext:(std::shared_ptr<nc::panel::DirectoryChangeRequest>)_context;
@end

@implementation NCEnterTestPanelControllerStub
@synthesize view = _view;
@synthesize selectedEntriesOrFocusedEntryWithDotDot = _selectedEntriesOrFocusedEntryWithDotDot;
@synthesize lastRequestedDirectory = _lastRequestedDirectory;
- (std::expected<void, nc::Error>)GoToDirWithContext:(std::shared_ptr<nc::panel::DirectoryChangeRequest>)_context
{
    if( _context )
        _lastRequestedDirectory = _context->RequestedDirectory;
    return {};
}
@end

TEST_CASE("AppBundleBehavior Enter launches exact focused .app instead of marked selection")
{
    const TempTestDir tmp;
    std::filesystem::create_directory(tmp.directory / "A.app");
    std::filesystem::create_directory(tmp.directory / "B.app");
    std::ofstream(tmp.directory / "notes.txt") << "hello";

    const auto listing = NativeHost().FetchDirectoryListing(tmp.directory.native(), 0, {});
    REQUIRE(listing);

    const auto app_a = FindItem(**listing, "A.app");
    const auto app_b = FindItem(**listing, "B.app");
    const auto file_item = FindItem(**listing, "notes.txt");

    struct RecordingOpenFilesAction final : nc::panel::actions::PanelAction {
        mutable int calls = 0;
        void Perform(PanelController * /*_target*/, id /*_sender*/) const override { ++calls; }
    };

    auto config = MakeTestConfig();
    config.Set(kConfigLaunchAppBundlesOnEnter, true);

    RecordingOpenFilesAction open_files_action;
    std::vector<std::string> launched_paths;
    @autoreleasepool {
        NCEnterTestPanelViewStub *const view = [[NCEnterTestPanelViewStub alloc] init];
        NCEnterTestPanelControllerStub *const controller = [[NCEnterTestPanelControllerStub alloc] init];
        controller.view = view;
        controller.selectedEntriesOrFocusedEntryWithDotDot = std::vector<VFSListingItem>{app_b};
        PanelController *const panel = reinterpret_cast<PanelController *>(controller);

        const nc::panel::actions::Enter enter{
            open_files_action,
            [&](const VFSListingItem &_item, PanelController *_target) {
                CHECK(_target == panel);
                launched_paths.emplace_back(_item.Path());
            },
            config,
        };

        // Setting ON + focused unmarked A.app (while B.app is marked): launch ONLY A.app.
        view.item = app_a;
        enter.Perform(panel, nil);
        REQUIRE(launched_paths.size() == 1);
        CHECK(launched_paths.front() == app_a.Path());
        CHECK(open_files_action.calls == 0);
        CHECK(controller.lastRequestedDirectory.empty());

        // Setting ON + focused regular file: delegate to open_files_action.
        launched_paths.clear();
        view.item = file_item;
        enter.Perform(panel, nil);
        CHECK(launched_paths.empty());
        CHECK(open_files_action.calls == 1);
        CHECK(controller.lastRequestedDirectory.empty());

        // Setting OFF + focused A.app: GoIntoFolder::Predicate returns true.
        config.Set(kConfigLaunchAppBundlesOnEnter, false);
        view.item = app_a;
        const nc::panel::actions::GoIntoFolder go_into{false, &config};
        CHECK(go_into.Predicate(panel));
    }
    DrainMainQueueForTest();
}
