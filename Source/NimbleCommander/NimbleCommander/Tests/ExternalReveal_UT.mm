// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "Tests.h"
#include <NimbleCommander/Core/ExternalReveal.h>
#include <NimbleCommander/Core/ExternalRevealEvent.h>
#include <NimbleCommander/Core/ServicesHandler.h>
#include <NimbleCommander/States/FilePanels/PanelController.h>
#include <Utility/FSEventsFileUpdateImpl.h>
#include <Utility/NativeFSManagerImpl.h>

#define PREFIX "nc::core::PlanExternalReveal "

using nc::core::ExternalRevealPlan;
using nc::core::ExternalRevealTarget;
using nc::core::ExternalRevealTargetFromConfigValue;
using nc::core::ExternalRevealWindow;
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
    CHECK(PlanExternalReveal(ExternalRevealTarget::NewTab, ExternalRevealWindow::Existing) ==
          ExternalRevealPlan{.use_frontmost_window = true, .open_new_tab = true});
}

TEST_CASE(PREFIX "reuses the current tab when asked to")
{
    CHECK(PlanExternalReveal(ExternalRevealTarget::CurrentTab, ExternalRevealWindow::Existing) ==
          ExternalRevealPlan{.use_frontmost_window = true, .open_new_tab = false});
}

TEST_CASE(PREFIX "opens a new window when asked to, even with a window open")
{
    CHECK(PlanExternalReveal(ExternalRevealTarget::NewWindow, ExternalRevealWindow::Existing) ==
          ExternalRevealPlan{.use_frontmost_window = false, .open_new_tab = false});
}

TEST_CASE(PREFIX "opens one window without an extra tab when no window is open")
{
    for( const auto target :
         {ExternalRevealTarget::NewTab, ExternalRevealTarget::CurrentTab, ExternalRevealTarget::NewWindow} )
        CHECK(PlanExternalReveal(target, ExternalRevealWindow::None) ==
              ExternalRevealPlan{.use_frontmost_window = false, .open_new_tab = false});
}

TEST_CASE(PREFIX "uses the window opened at launch instead of opening a second one")
{
    // The launch window may show the saved tabs, so the request gets a tab of its own there.
    CHECK(PlanExternalReveal(ExternalRevealTarget::NewWindow, ExternalRevealWindow::OpenedAtLaunch) ==
          ExternalRevealPlan{.use_frontmost_window = true, .open_new_tab = true});
    CHECK(PlanExternalReveal(ExternalRevealTarget::NewTab, ExternalRevealWindow::OpenedAtLaunch) ==
          ExternalRevealPlan{.use_frontmost_window = true, .open_new_tab = true});
    CHECK(PlanExternalReveal(ExternalRevealTarget::CurrentTab, ExternalRevealWindow::OpenedAtLaunch) ==
          ExternalRevealPlan{.use_frontmost_window = true, .open_new_tab = false});
}

namespace {

NSAppleEventDescriptor *MakeRevealEvent(NSAppleEventDescriptor *_direct)
{
    NSAppleEventDescriptor *const event = [NSAppleEventDescriptor appleEventWithEventClass:kAEMiscStandards
                                                                                   eventID:kAEMakeObjectsVisible
                                                                          targetDescriptor:nil
                                                                                  returnID:kAutoGenerateReturnID
                                                                             transactionID:kAnyTransactionID];
    if( _direct != nil )
        [event setParamDescriptor:_direct forKeyword:keyDirectObject];
    return event;
}

NSAppleEventDescriptor *MakeFileURLDescriptor(NSString *_url_string)
{
    NSData *const data = [_url_string dataUsingEncoding:NSUTF8StringEncoding];
    return [NSAppleEventDescriptor descriptorWithDescriptorType:typeFileURL bytes:data.bytes length:data.length];
}

} // namespace

TEST_CASE("External reveal Apple Events decode file URLs and ignore invalid direct objects")
{
    using nc::core::RevealPathsFromAppleEvent;
    CHECK(RevealPathsFromAppleEvent(MakeRevealEvent(nil)).count == 0);

    const auto one = RevealPathsFromAppleEvent(MakeRevealEvent(MakeFileURLDescriptor(@"file:///tmp/first%20file")));
    REQUIRE(one.count == 1);
    CHECK([one[0] isEqualToString:@"/tmp/first file"]);

    NSAppleEventDescriptor *const list = [NSAppleEventDescriptor listDescriptor];
    [list insertDescriptor:MakeFileURLDescriptor(@"file:///tmp/201/folder/") atIndex:1];
    [list insertDescriptor:MakeFileURLDescriptor(@"https://example.com/not-a-file") atIndex:2];
    [list insertDescriptor:MakeFileURLDescriptor(@"file://example.com/tmp/remote") atIndex:3];
    [list insertDescriptor:MakeFileURLDescriptor(@"file:///tmp/201/other") atIndex:4];
    const auto many = RevealPathsFromAppleEvent(MakeRevealEvent(list));
    REQUIRE(many.count == 2);
    CHECK([many[0] hasPrefix:@"/tmp/201/folder"]);
    CHECK([many[1] isEqualToString:@"/tmp/201/other"]);
}

TEST_CASE("External reveal routes a folder to its parent and never selects a name from another directory")
{
    nc::utility::FSEventsFileUpdateImpl fsevents;
    nc::utility::NativeFSManagerImpl fs_manager;
    const auto host = std::make_shared<nc::vfs::NativeHost>(fs_manager, fsevents);
    std::vector<std::shared_ptr<nc::panel::DirectoryChangeRequest>> requests;
    nc::core::ServicesHandler handler{[&](const auto &_request) { requests.push_back(_request); }, host};

    handler.RevealFiles(@[@"/tmp/first/folder/", @"/tmp/other/folder", @"/tmp/first/sibling"]);
    handler.RevealFiles(@[@"/tmp/second/file"]);
    handler.RevealFiles(@[@"/"]);
    REQUIRE(requests.size() == 3);
    CHECK(requests[0]->RequestedDirectory == "/tmp/first");
    CHECK(requests[0]->RequestFocusedEntry == "folder");
    CHECK(requests[0]->RequestSelectedEntries == std::vector<std::string>{"folder", "sibling"});
    CHECK(requests[1]->RequestedDirectory == "/tmp/second");
    CHECK(requests[1]->RequestFocusedEntry == "file");
    CHECK(requests[2]->RequestedDirectory == "/");
    CHECK(requests[2]->RequestFocusedEntry.empty());
}
