// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "Tests.h"
#include <NimbleCommander/States/FilePanels/Actions/Enter.h>
#include <NimbleCommander/States/FilePanels/Actions/ExecuteInTerminal.h>
#include <Term/Task.h>
#include <Utility/FSEventsFileUpdateImpl.h>
#include <Utility/NativeFSManagerImpl.h>
#include <VFS/Native.h>
#include <fstream>
#include <sys/stat.h>
#include <sys/xattr.h>

@interface NCExecuteInTerminalTestPanel : NSObject
- (instancetype)initWithItem:(VFSListingItem)_item;
@end

@implementation NCExecuteInTerminalTestPanel {
    VFSListingItem m_Item;
}
- (instancetype)initWithItem:(VFSListingItem)_item
{
    self = [super init];
    if( self )
        m_Item = std::move(_item);
    return self;
}
- (instancetype)view
{
    return self;
}
- (VFSListingItem)item
{
    return m_Item;
}
- (id)state
{
    return nil;
}
@end

namespace {
struct RecordingOpen final : nc::panel::actions::PanelAction {
    void Perform(PanelController * /*_target*/, id /*_sender*/) const override { ++calls; }
    mutable int calls = 0;
};
} // namespace

TEST_CASE("Execute in Terminal is explicit for an executable file")
{
    const TempTestDir tmp;
    nc::utility::NativeFSManagerImpl fs_manager;
    nc::utility::FSEventsFileUpdateImpl events;
    const auto host = std::make_shared<nc::vfs::NativeHost>(fs_manager, events);
    const auto script = tmp.directory / "fixture";
    std::ofstream(script) << "#!/bin/sh\nexit 0\n";
    REQUIRE(chmod(script.c_str(), 0755) == 0);
    const auto items = host->FetchFlexibleListingItems(tmp.directory.native(), {1, "fixture"}, nc::vfs::Flags::None);
    REQUIRE(items);
    REQUIRE(items->size() == 1);

    using nc::panel::actions::ExecuteInTerminal;
    const auto &item = items->front();
    REQUIRE(ExecuteInTerminal::CanExecute(item));
    const auto execution = ExecuteInTerminal::Prepare(item);
    REQUIRE(execution);
    REQUIRE(execution->isCurrent());
    CHECK(execution->command == "'" + script.native() + "'");
    NCExecuteInTerminalTestPanel *const panel = [[NCExecuteInTerminalTestPanel alloc] initWithItem:item];
    PanelController *const target = static_cast<PanelController *>(static_cast<id>(panel));
    CHECK(ExecuteInTerminal{}.Predicate(target));

    RecordingOpen opener;
    nc::panel::actions::Enter{opener}.Perform(target, nil);
    CHECK(opener.calls == 1);

    // Revalidate against the actual file, even if the listing still records an executable mode.
    REQUIRE(chmod(script.c_str(), 0644) == 0);
    CHECK_FALSE(ExecuteInTerminal::CanExecute(item));
    CHECK_FALSE(execution->isCurrent());

    const auto replacement = tmp.directory / "another-fixture";
    std::ofstream(replacement) << "#!/bin/sh\nexit 0\n";
    REQUIRE(chmod(replacement.c_str(), 0755) == 0);
    std::filesystem::rename(replacement, script);
    CHECK(ExecuteInTerminal::CanExecute(item));
    CHECK_FALSE(execution->isCurrent());
}

TEST_CASE("Execute in Terminal detects quarantine on both symlinks and their targets")
{
    using nc::panel::actions::QuarantineStatus;
    using nc::panel::actions::ReadQuarantineStatus;
    const TempTestDir tmp;
    const auto script = tmp.directory / "fixture";
    std::ofstream(script) << "fixture\n";
    const auto alias = tmp.directory / "alias";
    std::filesystem::create_symlink(script, alias);

    CHECK(ReadQuarantineStatus(script) == QuarantineStatus::Absent);
    CHECK(ReadQuarantineStatus(tmp.directory / "missing") == QuarantineStatus::Unknown);
    CHECK(ReadQuarantineStatus(alias) == QuarantineStatus::Absent);
    constexpr std::string_view quarantine = "0081;65000000;Fixture;";
    REQUIRE(setxattr(script.c_str(), "com.apple.quarantine", quarantine.data(), quarantine.size(), 0, 0) == 0);
    CHECK(ReadQuarantineStatus(script) == QuarantineStatus::Present);
    CHECK(ReadQuarantineStatus(alias) == QuarantineStatus::Present);
    REQUIRE(removexattr(script.c_str(), "com.apple.quarantine", 0) == 0);
    REQUIRE(setxattr(alias.c_str(), "com.apple.quarantine", quarantine.data(), quarantine.size(), 0, XATTR_NOFOLLOW) ==
            0);
    CHECK(ReadQuarantineStatus(script) == QuarantineStatus::Absent);
    CHECK(ReadQuarantineStatus(alias) == QuarantineStatus::Present);
}

TEST_CASE("Execute in Terminal keeps shell escape characters literal and rejects control characters")
{
    using nc::term::Task;
    CHECK(Task::IsSafeForShellFeed("sample 中文 [one]*.sh"));
    CHECK_FALSE(Task::IsSafeForShellFeed("sample\nname"));
    CHECK_FALSE(Task::IsSafeForShellFeed("sample\xC2\x85name"));
    CHECK_FALSE(Task::IsSafeForShellFeed("sample\xE2\x80\xA8name"));
    CHECK(Task::EscapeShellFeed("[a]*?{b}~#=^!") == "\\[a\\]\\*\\?\\{b\\}\\~\\#\\=\\^\\!");
}
