// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "Tests.h"

#include <NimbleCommander/States/FilePanels/Actions/ContextCopyNamePath.h>
#include <NimbleCommander/States/FilePanels/Actions/CopyFilePaths.h>
#include <VFS/VFSListingInput.h>
#include <dirent.h>
#include <stdexcept>

namespace {

using namespace nc;
using namespace nc::panel::actions::context;

VFSListingPtr MakeListing(std::initializer_list<const char *> _filenames, const char *_directory = "/tmp/example/")
{
    vfs::ListingInput input;
    input.hosts[0] = VFSHost::DummyHost();
    input.directories[0] = _directory;
    for( const char *name : _filenames ) {
        input.filenames.emplace_back(name);
        input.unix_modes.emplace_back(S_IFREG | 0644);
        input.unix_types.emplace_back(DT_REG);
    }
    return VFSListing::Build(std::move(input));
}

} // namespace

TEST_CASE("ContextCopyNamePath CopyName rejects empty item sets")
{
    const std::vector<VFSListingItem> empty;
    CHECK_THROWS_AS(CopyName{empty}, std::invalid_argument);
}

TEST_CASE("ContextCopyNamePath CopyName and CopyPathname menu titles match single and multiple items")
{
    const auto listing = MakeListing({"alpha.txt", "beta.md"});
    const std::vector<VFSListingItem> one = {listing->Item(0)};
    const std::vector<VFSListingItem> two = {listing->Item(0), listing->Item(1)};

    NSMenuItem *const item = [NSMenuItem new];

    const CopyName copy_name_one{one};
    CHECK(copy_name_one.ValidateMenuItem(nil, item));
    CHECK([item.title isEqualToString:@"Copy Name"]);

    const CopyName copy_name_two{two};
    CHECK(copy_name_two.ValidateMenuItem(nil, item));
    CHECK([item.title isEqualToString:@"Copy 2 Names"]);

    const CopyPathname copy_path_one{one};
    CHECK(copy_path_one.ValidateMenuItem(nil, item));
    CHECK([item.title isEqualToString:@"Copy Path"]);

    const CopyPathname copy_path_two{two};
    CHECK(copy_path_two.ValidateMenuItem(nil, item));
    CHECK([item.title isEqualToString:@"Copy 2 Paths"]);
}

TEST_CASE("ContextCopyNamePath writes expected filenames to pasteboard")
{
    const auto listing = MakeListing({"first file.txt", "second.pdf"});
    const std::vector<VFSListingItem> one = {listing->Item(0)};
    const std::vector<VFSListingItem> two = {listing->Item(0), listing->Item(1)};

    NSPasteboard *const pb = [NSPasteboard pasteboardWithUniqueName];
    REQUIRE(pb != nil);

    CopyName{one}.PerformToPasteboard(pb, "\n");
    CHECK([[pb stringForType:NSPasteboardTypeString] isEqualToString:@"first file.txt"]);

    CopyName{two}.PerformToPasteboard(pb, "\n");
    CHECK([[pb stringForType:NSPasteboardTypeString] isEqualToString:@"first file.txt\nsecond.pdf"]);

    CopyName{two}.PerformToPasteboard(pb, ", ");
    CHECK([[pb stringForType:NSPasteboardTypeString] isEqualToString:@"first file.txt, second.pdf"]);

    [pb releaseGlobally];
}

TEST_CASE("ContextCopyNamePath adds always-visible Copy Name and Copy Path items")
{
    NSMenu *const menu = [NSMenu new];
    NSObject *const target = [NSObject new];
    AddCopyNameAndPathMenuItems(menu, target);

    REQUIRE(menu.numberOfItems == 2);

    NSMenuItem *const name_item = [menu itemAtIndex:0];
    CHECK(name_item.target == target);
    CHECK(name_item.action == NSSelectorFromString(@"OnCopyName:"));
    CHECK_FALSE(name_item.hidden);
    CHECK_FALSE(name_item.alternate);
    CHECK(name_item.keyEquivalent.length == 0);
    CHECK(name_item.keyEquivalentModifierMask == 0);

    NSMenuItem *const path_item = [menu itemAtIndex:1];
    CHECK(path_item.target == target);
    CHECK(path_item.action == NSSelectorFromString(@"OnCopyPathname:"));
    CHECK_FALSE(path_item.hidden);
    CHECK_FALSE(path_item.alternate);
    CHECK(path_item.keyEquivalent.length == 0);
    CHECK(path_item.keyEquivalentModifierMask == 0);
}

TEST_CASE("ContextCopyNamePath preserves non-UTF8 bytes via fallback without wiping pasteboard")
{
    const char *const bad_dir = "/remote/\xfe/";
    const char *const bad_name = "bad_\xff_name.txt";
    const auto listing = MakeListing({bad_name}, bad_dir);
    const std::vector<VFSListingItem> items = {listing->Item(0)};

    NSString *const expected_name = [[NSString alloc] initWithBytes:bad_name
                                                             length:std::string_view{bad_name}.size()
                                                           encoding:NSMacOSRomanStringEncoding];
    const std::string raw_path = std::string{bad_dir} + bad_name;
    NSString *const expected_path = [[NSString alloc] initWithBytes:raw_path.data()
                                                             length:raw_path.size()
                                                           encoding:NSMacOSRomanStringEncoding];
    REQUIRE(expected_name.length > 0);
    REQUIRE(expected_path.length > 0);

    NSPasteboard *const pb = [NSPasteboard pasteboardWithUniqueName];
    REQUIRE(pb != nil);

    [pb clearContents];
    [pb setString:@"sentinel" forType:NSPasteboardTypeString];
    CopyName{items}.PerformToPasteboard(pb, "\n");
    NSString *const got_name = [pb stringForType:NSPasteboardTypeString];
    REQUIRE(got_name != nil);
    CHECK([got_name isEqualToString:expected_name]);

    [pb clearContents];
    [pb setString:@"sentinel" forType:NSPasteboardTypeString];
    CopyPathname{items}.PerformToPasteboard(pb, "\n");
    NSString *const got_path = [pb stringForType:NSPasteboardTypeString];
    REQUIRE(got_path != nil);
    CHECK([got_path isEqualToString:expected_path]);

    [pb releaseGlobally];
}

TEST_CASE("ContextCopyNamePath preserves valid UTF-8 portions alongside malformed bytes")
{
    const auto mixed_listing = MakeListing({"München.txt", "bad_\xff_name.txt"}, "/Users/München/");
    const std::vector<VFSListingItem> mixed_items = {mixed_listing->Item(0), mixed_listing->Item(1)};
    const std::vector<VFSListingItem> bad_in_unicode_dir = {mixed_listing->Item(1)};

    NSPasteboard *const pb = [NSPasteboard pasteboardWithUniqueName];
    REQUIRE(pb != nil);

    [pb clearContents];
    [pb setString:@"sentinel" forType:NSPasteboardTypeString];
    CopyName{mixed_items}.PerformToPasteboard(pb, "\n");
    NSString *const got_name = [pb stringForType:NSPasteboardTypeString];
    REQUIRE(got_name != nil);
    CHECK([got_name isEqualToString:@"München.txt\nbad_\u02C7_name.txt"]);

    [pb clearContents];
    [pb setString:@"sentinel" forType:NSPasteboardTypeString];
    CopyPathname{bad_in_unicode_dir}.PerformToPasteboard(pb, "\n");
    NSString *const got_path = [pb stringForType:NSPasteboardTypeString];
    REQUIRE(got_path != nil);
    CHECK([got_path isEqualToString:@"/Users/München/bad_\u02C7_name.txt"]);

    [pb releaseGlobally];
}
