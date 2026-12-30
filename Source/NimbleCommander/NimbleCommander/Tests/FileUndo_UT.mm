// Copyright (C) 2026 Michael Kazakov. Subject to GNU General Public License version 3.
#include "Tests.h"
#include <Base/algo.h>
#include <NimbleCommander/States/FilePanels/Undo/FileUndoCommand.h>
#include <NimbleCommander/States/FilePanels/Undo/FileUndoManager.h>
#include <Operations/BatchRenaming.h>
#include <Operations/Copying.h>
#include <Operations/Deletion.h>
#include <Operations/DirectoryCreation.h>
#include <Utility/FSEventsFileUpdateImpl.h>
#include <Utility/NativeFSManagerImpl.h>
#include <VFS/Native.h>
#include <cstdint>
#include <filesystem>
#include <fstream>
#include <iterator>
#include <membership.h>
#include <sys/acl.h>
#include <unistd.h>

using namespace nc;
using namespace nc::panel::undo;

namespace {

struct UndoTestEnv {
    std::filesystem::path root;
    std::shared_ptr<nc::utility::NativeFSManagerImpl> fs_mgr;
    std::shared_ptr<nc::utility::FSEventsFileUpdateImpl> fsevents;
    std::shared_ptr<nc::vfs::NativeHost> host;

    UndoTestEnv(const char *_suffix)
    {
        root = std::filesystem::temp_directory_path() / (std::string("nc_file_undo_ut_") + _suffix);
        std::filesystem::remove_all(root);
        std::filesystem::create_directories(root);
        fs_mgr = std::make_shared<nc::utility::NativeFSManagerImpl>();
        fsevents = std::make_shared<nc::utility::FSEventsFileUpdateImpl>();
        host = std::make_shared<nc::vfs::NativeHost>(*fs_mgr, *fsevents);
    }

    ~UndoTestEnv()
    {
        std::error_code ec;
        std::filesystem::remove_all(root, ec);
    }

    static void WriteFile(const std::filesystem::path &_p, const std::string &_content)
    {
        std::filesystem::create_directories(_p.parent_path());
        std::ofstream ofs(_p, std::ios::binary);
        ofs << _content;
    }

    [[nodiscard]] static std::string ReadFile(const std::filesystem::path &_p)
    {
        std::ifstream ifs(_p, std::ios::binary);
        return {std::istreambuf_iterator<char>(ifs), std::istreambuf_iterator<char>()};
    }
};

class HostWithStatCallback : public nc::vfs::NativeHost
{
public:
    explicit HostWithStatCallback(const UndoTestEnv &_env) : NativeHost(*_env.fs_mgr, *_env.fsevents) {}
    std::function<void(std::string_view)> before_stat;

    std::expected<VFSStat, Error>
    Stat(std::string_view _path, unsigned long _flags, const VFSCancelChecker &_cancel = {}) override
    {
        if( before_stat )
            before_stat(_path);
        return NativeHost::Stat(_path, _flags, _cancel);
    }
};

} // namespace

TEST_CASE("FileUndo NewFolder undo, redo, and non-empty folder conflict detection")
{
    UndoTestEnv env("newfolder");
    FileUndoManager mgr(30);

    auto op = std::make_shared<nc::ops::DirectoryCreation>("alpha/beta", env.root.string() + "/", *env.host);
    mgr.AttachToOperation(op);
    op->Start();
    op->Wait();

    const auto alpha = env.root / "alpha";
    const auto beta = alpha / "beta";
    REQUIRE(std::filesystem::is_directory(beta));
    REQUIRE(mgr.CanUndo());
    CHECK(mgr.UndoCount() == 1);

    // Undo removes both newly created nested directories
    const auto undo_res = mgr.ExecuteUndoSync();
    CHECK(undo_res.success);
    CHECK(!std::filesystem::exists(beta));
    CHECK(!std::filesystem::exists(alpha));
    CHECK(mgr.CanRedo());

    // Redo recreates them
    const auto redo_res = mgr.ExecuteRedoSync();
    CHECK(redo_res.success);
    CHECK(std::filesystem::is_directory(beta));

    // External modification: place a file inside beta -> Undo must report a fatal conflict
    UndoTestEnv::WriteFile(beta / "external.txt", "keep me");
    const auto conflict_res = mgr.ExecuteUndoSync(false);
    CHECK(!conflict_res.success);
    CHECK(!conflict_res.conflicts.empty());
    CHECK(std::filesystem::exists(beta / "external.txt"));
}

TEST_CASE("FileUndo Move, Rename, and external modification conflict detection")
{
    UndoTestEnv env("move_rename");
    FileUndoManager mgr(30);

    const auto src = env.root / "orig.txt";
    const auto dst = env.root / "moved.txt";
    UndoTestEnv::WriteFile(src, "hello world");

    const auto listing = env.host->FetchSingleItemListing(src.string(), 0);
    REQUIRE(listing.has_value());

    nc::ops::CopyingOptions opts;
    opts.docopy = false;
    auto op = std::make_shared<nc::ops::Copying>(
        std::vector<VFSListingItem>{(*listing)->Item(0)}, dst.string(), env.host, opts);
    mgr.AttachToOperation(op);
    op->Start();
    op->Wait();

    REQUIRE(!std::filesystem::exists(src));
    REQUIRE(std::filesystem::exists(dst));
    REQUIRE(mgr.CanUndo());

    // External modification changes size -> conflict detected
    UndoTestEnv::WriteFile(dst, "hello world modified externally!");
    const auto conflict_res = mgr.ExecuteUndoSync(false);
    CHECK(!conflict_res.success);
    CHECK(!conflict_res.conflicts.empty());

    // Force undo proceeds despite external modification
    const auto force_res = mgr.ExecuteUndoSync(true);
    CHECK(force_res.success);
    CHECK(std::filesystem::exists(src));
    CHECK(!std::filesystem::exists(dst));

    // Redo moves it back to dst
    const auto redo_res = mgr.ExecuteRedoSync(false);
    CHECK(redo_res.success);
    CHECK(!std::filesystem::exists(src));
    CHECK(std::filesystem::exists(dst));
}

TEST_CASE("FileUndo checks move identity again immediately before execution")
{
    UndoTestEnv env("move_replacement");
    const auto original = env.root / "original.txt";
    const auto moved = env.root / "moved.txt";
    const auto saved = env.root / "saved.txt";
    UndoTestEnv::WriteFile(moved, "expected");
    MoveOrRenameUndoCommand::Entry entry;
    entry.src_host = env.host;
    entry.src_path = original.string();
    entry.dst_host = env.host;
    entry.dst_path = moved.string();
    entry.dst_snapshot = FileSnapshot::Capture(*env.host, moved.string());
    MoveOrRenameUndoCommand undo(UndoActionKind::Move, {entry});
    REQUIRE(undo.CheckUndoConflicts().empty());

    std::filesystem::rename(moved, saved);
    UndoTestEnv::WriteFile(moved, "replaced");
    const auto result = undo.ExecuteUndo(true);
    CHECK_FALSE(result.success);
    CHECK_FALSE(std::filesystem::exists(original));
    CHECK(UndoTestEnv::ReadFile(saved) == "expected");
    CHECK(UndoTestEnv::ReadFile(moved) == "replaced");
}

TEST_CASE("FileUndo only accepts the versions presented for move confirmation")
{
    UndoTestEnv env("move_confirmed_entries");
    const auto a = env.root / "a.txt";
    const auto b = env.root / "b.txt";
    const auto moved_a = env.root / "moved-a.txt";
    const auto moved_b = env.root / "moved-b.txt";
    UndoTestEnv::WriteFile(moved_a, "first");
    UndoTestEnv::WriteFile(moved_b, "second");
    const auto entry = [&](const std::filesystem::path &_original, const std::filesystem::path &_moved) {
        return MoveOrRenameUndoCommand::Entry{
            .src_host = env.host,
            .src_path = _original.string(),
            .dst_host = env.host,
            .dst_path = _moved.string(),
            .dst_snapshot = FileSnapshot::Capture(*env.host, _moved.string()),
            .src_snapshot = {},
        };
    };
    MoveOrRenameUndoCommand command(UndoActionKind::Move, {entry(b, moved_b), entry(a, moved_a)});

    UndoTestEnv::WriteFile(moved_a, "first edit");
    const auto confirmed = command.CheckUndoConflicts();
    REQUIRE(confirmed.size() == 1);
    CHECK_FALSE(confirmed.front().fatal);
    CHECK(confirmed.front().path == moved_a.native());

    UndoTestEnv::WriteFile(moved_b, "second edit while confirmation was open");
    const auto result = command.ExecuteUndo(true, confirmed);
    CHECK_FALSE(result.success);
    CHECK_FALSE(result.inconsistent);
    CHECK_FALSE(std::filesystem::exists(a));
    CHECK_FALSE(std::filesystem::exists(b));
    CHECK(UndoTestEnv::ReadFile(moved_a) == "first edit");
    CHECK(UndoTestEnv::ReadFile(moved_b) == "second edit while confirmation was open");

    const auto refreshed = command.CheckUndoConflicts();
    REQUIRE(refreshed.size() == 2);
    REQUIRE(command.ExecuteUndo(true, refreshed).success);
    CHECK(UndoTestEnv::ReadFile(a) == "first edit");
    CHECK(UndoTestEnv::ReadFile(b) == "second edit while confirmation was open");
}

TEST_CASE("FileUndo reports an inconsistent move when its result cannot be identified")
{
    UndoTestEnv env("move_result_replaced");
    const auto original = env.root / "original.txt";
    const auto moved = env.root / "moved.txt";
    const auto saved = env.root / "saved.txt";
    UndoTestEnv::WriteFile(moved, "expected");
    auto host = std::make_shared<HostWithStatCallback>(env);
    MoveOrRenameUndoCommand::Entry entry;
    entry.src_host = host;
    entry.src_path = original.string();
    entry.dst_host = host;
    entry.dst_path = moved.string();
    entry.dst_snapshot = FileSnapshot::Capture(*host, moved.string());
    MoveOrRenameUndoCommand command(UndoActionKind::Move, {entry});
    bool replaced = false;
    host->before_stat = [&](std::string_view _path) {
        if( !replaced && _path == original.native() && std::filesystem::exists(original) ) {
            std::filesystem::rename(original, saved);
            UndoTestEnv::WriteFile(original, "replacement");
            replaced = true;
        }
    };

    const auto result = command.ExecuteUndo(false);
    CHECK_FALSE(result.success);
    CHECK(result.inconsistent);
    CHECK(replaced);
    CHECK(UndoTestEnv::ReadFile(saved) == "expected");
    CHECK(UndoTestEnv::ReadFile(original) == "replacement");
}

TEST_CASE("FileUndo does not accept a file edit made after the move")
{
    UndoTestEnv env("move_late_edit");
    const auto original = env.root / "original.txt";
    const auto moved = env.root / "moved.txt";
    UndoTestEnv::WriteFile(moved, "expected");
    auto host = std::make_shared<HostWithStatCallback>(env);
    MoveOrRenameUndoCommand::Entry entry;
    entry.src_host = host;
    entry.src_path = original.string();
    entry.dst_host = host;
    entry.dst_path = moved.string();
    entry.dst_snapshot = FileSnapshot::Capture(*host, moved.string());
    MoveOrRenameUndoCommand command(UndoActionKind::Move, {entry});
    bool edited = false;
    host->before_stat = [&](std::string_view _path) {
        if( !edited && _path == original.native() && std::filesystem::exists(original) ) {
            UndoTestEnv::WriteFile(original, "edited after the move");
            edited = true;
        }
    };

    REQUIRE(command.ExecuteUndo(false).success);
    REQUIRE(edited);
    const auto conflicts = command.CheckRedoConflicts();
    REQUIRE(conflicts.size() == 1);
    CHECK_FALSE(conflicts.front().fatal);
    CHECK_FALSE(command.ExecuteRedo(false).success);
    CHECK(UndoTestEnv::ReadFile(original) == "edited after the move");
}

TEST_CASE("FileUndo does not register a copy replaced before its operation finishes")
{
    UndoTestEnv env("copy_replaced_before_completion");
    const auto src = env.root / "source.txt";
    const auto dst = env.root / "destination.txt";
    const auto saved = env.root / "saved.txt";
    UndoTestEnv::WriteFile(src, "copy payload");
    const auto listing = env.host->FetchSingleItemListing(src.string(), 0);
    REQUIRE(listing.has_value());

    nc::ops::CopyingOptions opts;
    opts.docopy = true;
    opts.copy_xattrs = false;
    auto op = std::make_shared<nc::ops::Copying>(
        std::vector<VFSListingItem>{(*listing)->Item(0)}, dst.string(), env.host, opts);
    op->SetItemStatusCallback([&](nc::ops::ItemStateReport _report) {
        if( _report.status == nc::ops::ItemStatus::Processed && _report.path == src.native() ) {
            std::filesystem::rename(dst, saved);
            UndoTestEnv::WriteFile(dst, "replacement");
        }
    });
    FileUndoManager mgr(30);
    mgr.AttachToOperation(op);
    op->Start();
    op->Wait();

    CHECK(UndoTestEnv::ReadFile(saved) == "copy payload");
    CHECK(UndoTestEnv::ReadFile(dst) == "replacement");
    CHECK_FALSE(mgr.CanUndo());
}

TEST_CASE("FileUndo does not register a batch rename with a replaced result")
{
    UndoTestEnv env("batch_rename_replaced_before_registration");
    const auto src = env.root / "source.txt";
    const auto dst = env.root / "destination.txt";
    const auto saved = env.root / "saved.txt";
    UndoTestEnv::WriteFile(src, "rename payload");
    auto op = std::make_shared<nc::ops::BatchRenaming>(
        std::vector<std::string>{src.string()}, std::vector<std::string>{dst.string()}, env.host);
    op->ObserveUnticketed(nc::ops::Operation::NotifyAboutCompletion, [&] {
        std::filesystem::rename(dst, saved);
        UndoTestEnv::WriteFile(dst, "replacement");
    });
    FileUndoManager mgr(30);
    mgr.AttachToOperation(op);
    op->Start();
    op->Wait();

    CHECK_FALSE(std::filesystem::exists(src));
    CHECK(UndoTestEnv::ReadFile(saved) == "rename payload");
    CHECK(UndoTestEnv::ReadFile(dst) == "replacement");
    CHECK_FALSE(mgr.CanUndo());
}

TEST_CASE("FileUndo identifies a streamed copy before looking up its completed path")
{
    UndoTestEnv env("streamed_copy_identity");
    const auto src = env.root / "source.txt";
    const auto dst = env.root / "destination.txt";
    const auto saved = env.root / "saved.txt";
    UndoTestEnv::WriteFile(src, "copy payload");
    auto host = std::make_shared<HostWithStatCallback>(env);
    const auto listing = host->FetchSingleItemListing(src.string(), 0);
    REQUIRE(listing.has_value());

    bool replaced = false;
    host->before_stat = [&](std::string_view _path) {
        if( !replaced && _path == dst.native() && std::filesystem::exists(dst) ) {
            std::filesystem::rename(dst, saved);
            UndoTestEnv::WriteFile(dst, "replacement");
            replaced = true;
        }
    };
    nc::ops::CopyingOptions opts;
    opts.docopy = true;
    opts.copy_xattrs = false;
    auto op =
        std::make_shared<nc::ops::Copying>(std::vector<VFSListingItem>{(*listing)->Item(0)}, dst.string(), host, opts);
    FileUndoManager mgr(30);
    mgr.AttachToOperation(op);
    op->Start();
    op->Wait();

    CHECK(replaced);
    CHECK(UndoTestEnv::ReadFile(saved) == "copy payload");
    CHECK(UndoTestEnv::ReadFile(dst) == "replacement");
    CHECK_FALSE(mgr.CanUndo());
}

TEST_CASE("FileUndo does not recreate a removed directory inside a replacement parent")
{
    UndoTestEnv env("folder_undo_replacement_parent");
    const auto parent = env.root / "parent";
    const auto child = parent / "child";
    const auto saved = env.root / "saved";
    std::filesystem::create_directories(child);
    auto host = std::make_shared<HostWithStatCallback>(env);
    NewFolderUndoCommand command(host, {parent.string(), child.string()});
    REQUIRE(command.CheckUndoConflicts().empty());

    bool replaced = false;
    host->before_stat = [&](std::string_view _path) {
        if( !replaced && _path == parent.native() ) {
            std::filesystem::rename(parent, saved);
            std::filesystem::create_directory(parent);
            replaced = true;
        }
    };
    const auto result = command.ExecuteUndo(true);
    CHECK(replaced);
    CHECK_FALSE(result.success);
    CHECK(result.inconsistent);
    CHECK(std::filesystem::is_empty(parent));
    CHECK(std::filesystem::is_empty(saved));
}

TEST_CASE("FileUndo rollback stops when a recreated parent is replaced by a symlink")
{
    UndoTestEnv env("folder_undo_symlink_rollback");
    const auto parent = env.root / "parent";
    const auto middle = parent / "middle";
    const auto child = middle / "child";
    const auto target = env.root / "target";
    std::filesystem::create_directories(child);
    std::filesystem::create_directory(target);
    auto host = std::make_shared<HostWithStatCallback>(env);
    NewFolderUndoCommand command(host, {parent.string(), middle.string(), child.string()});
    REQUIRE(command.CheckUndoConflicts().empty());
    UndoTestEnv::WriteFile(parent / "keep.txt", "block parent removal");

    bool removed_middle = false;
    bool substituted = false;
    host->before_stat = [&](std::string_view _path) {
        if( _path == parent.native() && !std::filesystem::exists(middle) )
            removed_middle = true;
        if( removed_middle && !substituted && _path == middle.native() && std::filesystem::is_directory(middle) ) {
            std::filesystem::remove(middle);
            std::filesystem::create_directory_symlink(target, middle);
            substituted = true;
        }
    };
    const auto result = command.ExecuteUndo(true);
    CHECK(substituted);
    CHECK_FALSE(result.success);
    CHECK(result.inconsistent);
    CHECK(std::filesystem::is_symlink(middle));
    CHECK(std::filesystem::is_empty(target));
    CHECK(UndoTestEnv::ReadFile(parent / "keep.txt") == "block parent removal");
}

TEST_CASE("FileUndo refuses to record a replacement directory created before registration")
{
    UndoTestEnv env("mkdir_replaced_before_registration");
    const auto path = env.root / "created";
    const auto saved = env.root / "saved";
    auto host = std::make_shared<HostWithStatCallback>(env);
    auto op = std::make_shared<nc::ops::DirectoryCreation>("created", env.root.string() + "/", *host);
    bool replaced = false;
    host->before_stat = [&](std::string_view _path) {
        if( !replaced && _path == path.native() && std::filesystem::is_directory(path) ) {
            std::filesystem::rename(path, saved);
            std::filesystem::create_directory(path);
            replaced = true;
        }
    };
    FileUndoManager mgr(30);
    mgr.AttachToOperation(op);
    op->Start();
    op->Wait();

    CHECK(op->State() == nc::ops::OperationState::Completed);
    CHECK(replaced);
    CHECK_FALSE(mgr.CanUndo());
    CHECK(std::filesystem::is_directory(path));
    CHECK(std::filesystem::is_directory(saved));
}

TEST_CASE("New Folder tracks Undo when staging preserves permissions and cleanup")
{
    UndoTestEnv env("mkdir_inherited_acl");
    enum class ParentACL : std::uint8_t {
        NonInheriting,
        LimitedInheritance,
        DenyDeleteChild,
    };
    const auto rule = GENERATE(ParentACL::NonInheriting, ParentACL::LimitedInheritance, ParentACL::DenyDeleteChild);
    acl_t acl = ::acl_init(1);
    REQUIRE(acl != nullptr);
    const auto free_acl = at_scope_end([&] { ::acl_free(acl); });
    acl_entry_t entry = nullptr;
    REQUIRE(::acl_create_entry(&acl, &entry) == 0);
    REQUIRE(::acl_set_tag_type(entry, ACL_EXTENDED_DENY) == 0);
    uuid_t principal{};
    REQUIRE(::mbr_uid_to_uuid(::getuid(), principal) == 0);
    REQUIRE(::acl_set_qualifier(entry, principal) == 0);
    acl_permset_t permissions = nullptr;
    REQUIRE(::acl_get_permset(entry, &permissions) == 0);
    const auto denied_permission = rule == ParentACL::DenyDeleteChild ? ACL_DELETE_CHILD : ACL_WRITE_ATTRIBUTES;
    REQUIRE(::acl_add_perm(permissions, denied_permission) == 0);
    REQUIRE(::acl_set_permset(entry, permissions) == 0);
    acl_flagset_t flags = nullptr;
    REQUIRE(::acl_get_flagset_np(entry, &flags) == 0);
    if( rule == ParentACL::LimitedInheritance ) {
        REQUIRE(::acl_add_flag_np(flags, ACL_ENTRY_DIRECTORY_INHERIT) == 0);
        REQUIRE(::acl_add_flag_np(flags, ACL_ENTRY_LIMIT_INHERIT) == 0);
    }
    REQUIRE(::acl_set_flagset_np(entry, flags) == 0);
    REQUIRE(::acl_set_file(env.root.c_str(), ACL_TYPE_EXTENDED, acl) == 0);
    const auto clear_parent_acl = at_scope_end([&] {
        if( acl_t empty = ::acl_init(0) ) {
            ::acl_set_file(env.root.c_str(), ACL_TYPE_EXTENDED, empty);
            ::acl_free(empty);
        }
    });

    const auto path = env.root / "created";
    auto op = std::make_shared<nc::ops::DirectoryCreation>("created", env.root.string() + "/", *env.host);
    FileUndoManager mgr(30);
    mgr.AttachToOperation(op);
    op->Start();
    op->Wait();

    REQUIRE(op->State() == nc::ops::OperationState::Completed);
    CHECK(mgr.CanUndo() == (rule == ParentACL::NonInheriting));
    CHECK(std::filesystem::is_directory(path));
    CHECK(std::distance(std::filesystem::directory_iterator(env.root), std::filesystem::directory_iterator()) == 1);
    if( rule == ParentACL::NonInheriting ) {
        REQUIRE(mgr.ExecuteUndoSync().success);
        CHECK_FALSE(std::filesystem::exists(path));
        REQUIRE(mgr.ExecuteRedoSync().success);
        CHECK(std::filesystem::is_directory(path));
    }
    if( rule != ParentACL::LimitedInheritance )
        return;
    acl_t inherited = ::acl_get_file(path.c_str(), ACL_TYPE_EXTENDED);
    REQUIRE(inherited != nullptr);
    const auto free_inherited = at_scope_end([&] { ::acl_free(inherited); });
    acl_entry_t inherited_entry = nullptr;
    REQUIRE(::acl_get_entry(inherited, ACL_FIRST_ENTRY, &inherited_entry) == 0);
    acl_tag_t type{};
    REQUIRE(::acl_get_tag_type(inherited_entry, &type) == 0);
    CHECK(type == ACL_EXTENDED_DENY);
}

TEST_CASE("FileUndo Copy and Duplicate undo/redo")
{
    UndoTestEnv env("copy_dup");
    FileUndoManager mgr(30);

    const auto src = env.root / "source.txt";
    const auto dup = env.root / "source copy.txt";
    UndoTestEnv::WriteFile(src, "copy payload");

    const auto listing = env.host->FetchSingleItemListing(src.string(), 0);
    REQUIRE(listing.has_value());

    nc::ops::CopyingOptions opts;
    opts.docopy = true;
    auto op = std::make_shared<nc::ops::Copying>(
        std::vector<VFSListingItem>{(*listing)->Item(0)}, dup.string(), env.host, opts);
    mgr.AttachToOperation(op, UndoActionKind::Duplicate);
    op->Start();
    op->Wait();

    REQUIRE(std::filesystem::exists(dup));
    REQUIRE(mgr.CanUndo());
    CHECK(mgr.HistorySnapshot().front().kind == UndoActionKind::Duplicate);

    // Undo removes duplicate (moves to Trash on NativeFS)
    const auto undo_res = mgr.ExecuteUndoSync();
    CHECK(undo_res.success);
    CHECK(std::filesystem::exists(src));
    CHECK(!std::filesystem::exists(dup));

    // Redo restores duplicate
    const auto redo_res = mgr.ExecuteRedoSync();
    CHECK(redo_res.success);
    CHECK(std::filesystem::exists(dup));
    CHECK(UndoTestEnv::ReadFile(dup) == "copy payload");
}

TEST_CASE("FileUndo excludes directory copies whose creation identity cannot be verified")
{
    UndoTestEnv env("directory_copy_not_undoable");
    const auto source = env.root / "source";
    const auto destination = env.root / "destination";
    UndoTestEnv::WriteFile(source / "item.txt", "payload");
    const auto listing = env.host->FetchSingleItemListing(source.string(), 0);
    REQUIRE(listing.has_value());

    nc::ops::CopyingOptions opts;
    opts.docopy = true;
    auto op = std::make_shared<nc::ops::Copying>(
        std::vector<VFSListingItem>{(*listing)->Item(0)}, destination.string(), env.host, opts);
    FileUndoManager mgr(30);
    mgr.AttachToOperation(op);
    op->Start();
    op->Wait();

    REQUIRE(op->State() == nc::ops::OperationState::Completed);
    CHECK(UndoTestEnv::ReadFile(destination / "item.txt") == "payload");
    CHECK_FALSE(mgr.CanUndo());
}

TEST_CASE("FileUndo BatchRename handles multi-file and cyclic renames")
{
    UndoTestEnv env("batch_rename");
    FileUndoManager mgr(30);

    const auto a = env.root / "a.txt";
    const auto b = env.root / "b.txt";
    const auto c = env.root / "c.txt";
    UndoTestEnv::WriteFile(a, "A");
    UndoTestEnv::WriteFile(b, "B");

    // Batch rename a -> c, b -> a (overlapping chain)
    auto op = std::make_shared<nc::ops::BatchRenaming>(
        std::vector<std::string>{a.string(), b.string()}, std::vector<std::string>{c.string(), a.string()}, env.host);
    mgr.AttachToOperation(op);
    op->Start();
    op->Wait();

    REQUIRE(UndoTestEnv::ReadFile(c) == "A");
    REQUIRE(UndoTestEnv::ReadFile(a) == "B");
    REQUIRE(!std::filesystem::exists(b));

    const auto undo_res = mgr.ExecuteUndoSync();
    CHECK(undo_res.success);
    CHECK(UndoTestEnv::ReadFile(a) == "A");
    CHECK(UndoTestEnv::ReadFile(b) == "B");
    CHECK(!std::filesystem::exists(c));

    const auto redo_res = mgr.ExecuteRedoSync();
    CHECK(redo_res.success);
    CHECK(UndoTestEnv::ReadFile(c) == "A");
    CHECK(UndoTestEnv::ReadFile(a) == "B");
    CHECK(!std::filesystem::exists(b));
}

TEST_CASE("FileUndo Trash Put Back and Redo")
{
    UndoTestEnv env("trash");
    FileUndoManager mgr(30);

    const auto f = env.root / "trash_me.txt";
    UndoTestEnv::WriteFile(f, "trashable");

    const auto listing = env.host->FetchSingleItemListing(f.string(), 0);
    REQUIRE(listing.has_value());

    nc::ops::DeletionOptions opts;
    opts.type = nc::ops::DeletionType::Trash;
    auto op = std::make_shared<nc::ops::Deletion>(std::vector<VFSListingItem>{(*listing)->Item(0)}, opts);
    mgr.AttachToOperation(op);
    op->Start();
    op->Wait();

    REQUIRE(!std::filesystem::exists(f));
    REQUIRE(mgr.CanUndo());

    // Undo puts item back from Trash
    const auto undo_res = mgr.ExecuteUndoSync();
    CHECK(undo_res.success);
    CHECK(std::filesystem::exists(f));
    CHECK(UndoTestEnv::ReadFile(f) == "trashable");

    // Redo trashes it again
    const auto redo_res = mgr.ExecuteRedoSync();
    CHECK(redo_res.success);
    CHECK(!std::filesystem::exists(f));

    // Clean up by restoring once more so temp dir destructor deletes it cleanly without leaving Trash clutter
    CHECK(mgr.ExecuteUndoSync().success);
}

TEST_CASE("FileUndo rejects a different item at the recorded Trash path")
{
    UndoTestEnv env("trash_path_reuse");
    const auto original = env.root / "file.txt";
    const auto trashed = env.root / "Trash" / "file.txt";
    UndoTestEnv::WriteFile(trashed, "original payload");
    const auto snapshot = FileSnapshot::Capture(*env.host, trashed.string());
    REQUIRE(snapshot.valid);
    auto command = std::make_shared<TrashUndoCommand>(std::vector<TrashUndoCommand::Entry>{
        {.host = env.host, .orig_path = original.string(), .trashed_path = trashed.string(), .snapshot = snapshot}});
    FileUndoManager mgr(30);
    mgr.PushCommand(command);
    REQUIRE(command->CheckUndoConflicts().empty());

    const auto saved = trashed.parent_path() / "saved.txt";
    std::filesystem::rename(trashed, saved);
    UndoTestEnv::WriteFile(trashed, "different contents");

    const auto conflicts = command->CheckUndoConflicts();
    REQUIRE(conflicts.size() == 1);
    CHECK(conflicts.front().fatal);
    CHECK(!mgr.ExecuteUndoSync(true).success);
    CHECK(!std::filesystem::exists(original));
    CHECK(UndoTestEnv::ReadFile(trashed) == "different contents");
    CHECK(UndoTestEnv::ReadFile(saved) == "original payload");
}

TEST_CASE("FileUndo reports an inconsistent restore when the restored Trash item is replaced")
{
    UndoTestEnv env("trash_restore_identity");
    const auto original = env.root / "file.txt";
    const auto trashed = env.root / "Trash" / "file.txt";
    const auto saved = env.root / "saved.txt";
    UndoTestEnv::WriteFile(trashed, "original payload");
    auto host = std::make_shared<HostWithStatCallback>(env);
    const auto snapshot = FileSnapshot::Capture(*host, trashed.string());
    REQUIRE(snapshot.valid);
    TrashUndoCommand command(
        {{.host = host, .orig_path = original.string(), .trashed_path = trashed.string(), .snapshot = snapshot}});
    bool replaced = false;
    host->before_stat = [&](std::string_view _path) {
        if( !replaced && _path == original.native() && std::filesystem::exists(original) ) {
            std::filesystem::rename(original, saved);
            UndoTestEnv::WriteFile(original, "replacement");
            replaced = true;
        }
    };
    const auto result = command.ExecuteUndo(false);

    CHECK_FALSE(result.success);
    CHECK(result.inconsistent);
    CHECK(replaced);
    CHECK(UndoTestEnv::ReadFile(saved) == "original payload");
    CHECK(UndoTestEnv::ReadFile(original) == "replacement");
}

TEST_CASE("FileUndoManager enforces 30-item history limit and clears redo on new command")
{
    UndoTestEnv env("history_limit");
    FileUndoManager mgr(30);

    for( int i = 0; i < 40; ++i ) {
        auto dir = (env.root / ("d_" + std::to_string(i))).string();
        mgr.PushCommand(std::make_shared<NewFolderUndoCommand>(env.host, std::vector<std::string>{dir}));
    }

    CHECK(mgr.UndoCount() == 30);
    CHECK(mgr.RedoCount() == 0);
    CHECK(mgr.HistorySnapshot().size() == 30);
}

static bool HasUndoTempFiles(const std::filesystem::path &_dir)
{
    for( const auto &ent : std::filesystem::directory_iterator(_dir) )
        if( ent.path().filename().string().starts_with(".nc_undo_tmp_") )
            return true;
    return false;
}

TEST_CASE("FileUndo never replaces an item that now occupies the original location")
{
    UndoTestEnv env("no_replace");
    FileUndoManager mgr(30);

    const auto src = env.root / "orig.txt";
    const auto dst = env.root / "moved.txt";
    UndoTestEnv::WriteFile(src, "moved content");

    const auto listing = env.host->FetchSingleItemListing(src.string(), 0);
    REQUIRE(listing.has_value());
    nc::ops::CopyingOptions opts;
    opts.docopy = false;
    auto op = std::make_shared<nc::ops::Copying>(
        std::vector<VFSListingItem>{(*listing)->Item(0)}, dst.string(), env.host, opts);
    mgr.AttachToOperation(op);
    op->Start();
    op->Wait();
    REQUIRE(mgr.CanUndo());

    // Someone creates a new file at the original location.
    UndoTestEnv::WriteFile(src, "new unrelated file");

    // The conflict is fatal...
    const auto res = mgr.ExecuteUndoSync(false);
    CHECK(!res.success);
    REQUIRE(!res.conflicts.empty());
    CHECK(std::ranges::any_of(res.conflicts, [](const UndoConflict &_c) { return _c.fatal; }));

    // ...and even a forced execution must not overwrite the new file.
    const auto forced = mgr.ExecuteUndoSync(true);
    CHECK(!forced.success);
    CHECK(UndoTestEnv::ReadFile(src) == "new unrelated file");
    CHECK(UndoTestEnv::ReadFile(dst) == "moved content");
    CHECK(mgr.CanUndo());
}

TEST_CASE("FileUndo Trash Put Back does not overwrite a new item with the same name")
{
    UndoTestEnv env("trash_no_replace");
    FileUndoManager mgr(30);

    const auto f = env.root / "same_name.txt";
    UndoTestEnv::WriteFile(f, "trashed version");

    const auto listing = env.host->FetchSingleItemListing(f.string(), 0);
    REQUIRE(listing.has_value());
    nc::ops::DeletionOptions opts;
    opts.type = nc::ops::DeletionType::Trash;
    auto op = std::make_shared<nc::ops::Deletion>(std::vector<VFSListingItem>{(*listing)->Item(0)}, opts);
    mgr.AttachToOperation(op);
    op->Start();
    op->Wait();
    REQUIRE(mgr.CanUndo());

    UndoTestEnv::WriteFile(f, "new version");
    CHECK(!mgr.ExecuteUndoSync(true).success);
    CHECK(UndoTestEnv::ReadFile(f) == "new version");

    // Clean up: remove the new file and put the trashed one back so that nothing is left in Trash.
    std::filesystem::remove(f);
    CHECK(mgr.ExecuteUndoSync().success);
    CHECK(UndoTestEnv::ReadFile(f) == "trashed version");
}

TEST_CASE("FileUndo rolls back already moved items when a later step fails")
{
    UndoTestEnv env("rollback");
    FileUndoManager mgr(30);

    const auto a = env.root / "a.txt";
    const auto b = env.root / "b.txt";
    const auto c = env.root / "c.txt";
    const auto d = env.root / "d.txt";
    UndoTestEnv::WriteFile(a, "A");
    UndoTestEnv::WriteFile(b, "B");

    auto op = std::make_shared<nc::ops::BatchRenaming>(
        std::vector<std::string>{a.string(), b.string()}, std::vector<std::string>{c.string(), d.string()}, env.host);
    mgr.AttachToOperation(op);
    op->Start();
    op->Wait();
    REQUIRE(UndoTestEnv::ReadFile(c) == "A");
    REQUIRE(UndoTestEnv::ReadFile(d) == "B");

    // Undo runs d->b first (succeeds), then c->a which is blocked by an external file.
    UndoTestEnv::WriteFile(a, "external");
    const auto res = mgr.ExecuteUndoSync(true);
    CHECK(!res.success);
    CHECK(UndoTestEnv::ReadFile(a) == "external");
    CHECK(UndoTestEnv::ReadFile(c) == "A");
    CHECK(UndoTestEnv::ReadFile(d) == "B"); // rolled back
    CHECK(!std::filesystem::exists(b));
    CHECK(!HasUndoTempFiles(env.root));
    CHECK(mgr.CanUndo());
}

TEST_CASE("FileUndo cyclic rename failure leaves no temporary files behind")
{
    UndoTestEnv env("cycle_rollback");
    FileUndoManager mgr(30);

    const auto a = env.root / "a.txt";
    const auto b = env.root / "b.txt";
    const auto c = env.root / "c.txt";
    UndoTestEnv::WriteFile(a, "A");
    UndoTestEnv::WriteFile(b, "B");

    auto op = std::make_shared<nc::ops::BatchRenaming>(
        std::vector<std::string>{a.string(), b.string()}, std::vector<std::string>{c.string(), a.string()}, env.host);
    mgr.AttachToOperation(op);
    op->Start();
    op->Wait();
    REQUIRE(UndoTestEnv::ReadFile(c) == "A");
    REQUIRE(UndoTestEnv::ReadFile(a) == "B");

    // The original location of "b" is now taken by an external file.
    UndoTestEnv::WriteFile(b, "external");
    const auto res = mgr.ExecuteUndoSync(true);
    CHECK(!res.success);
    CHECK(UndoTestEnv::ReadFile(a) == "B");
    CHECK(UndoTestEnv::ReadFile(b) == "external");
    CHECK(UndoTestEnv::ReadFile(c) == "A");
    CHECK(!HasUndoTempFiles(env.root));
}

TEST_CASE("FileUndo handles broken symlinks without losing or overwriting them")
{
    UndoTestEnv env("broken_symlink");
    FileUndoManager mgr(30);

    const auto src = env.root / "broken_src";
    const auto dst = env.root / "broken_dst";
    std::filesystem::create_symlink("/nonexistent_nc_undo_target_12345", src);

    const auto listing = env.host->FetchSingleItemListing(src.string(), 0);
    REQUIRE(listing.has_value());
    nc::ops::CopyingOptions opts;
    opts.docopy = false;
    auto op = std::make_shared<nc::ops::Copying>(
        std::vector<VFSListingItem>{(*listing)->Item(0)}, dst.string(), env.host, opts);
    mgr.AttachToOperation(op);
    op->Start();
    op->Wait();

    REQUIRE(!std::filesystem::is_symlink(src));
    REQUIRE(std::filesystem::is_symlink(dst));
    REQUIRE(mgr.CanUndo());

    // Undo and Redo of moving a broken symlink must both succeed.
    CHECK(mgr.ExecuteUndoSync(false).success);
    CHECK(std::filesystem::is_symlink(src));
    CHECK(!std::filesystem::is_symlink(dst));

    CHECK(mgr.ExecuteRedoSync(false).success);
    CHECK(!std::filesystem::is_symlink(src));
    CHECK(std::filesystem::is_symlink(dst));

    // Place an unrelated broken symlink at the original location -> Undo must treat it as fatal and never overwrite it.
    std::filesystem::create_symlink("/other_unrelated_target", src);
    const auto conflict_res = mgr.ExecuteUndoSync(false);
    CHECK(!conflict_res.success);
    REQUIRE(!conflict_res.conflicts.empty());
    CHECK(std::ranges::any_of(conflict_res.conflicts, [](const UndoConflict &_c) { return _c.fatal; }));

    const auto forced_res = mgr.ExecuteUndoSync(true);
    CHECK(!forced_res.success);
    CHECK(std::filesystem::read_symlink(src) == "/other_unrelated_target");
    CHECK(std::filesystem::read_symlink(dst) == "/nonexistent_nc_undo_target_12345");
}

TEST_CASE("FileUndo NewFolder checks intermediate parent emptiness and blocks Redo onto existing files")
{
    UndoTestEnv env("newfolder_edge");
    FileUndoManager mgr(30);

    auto op = std::make_shared<nc::ops::DirectoryCreation>("alpha/beta", env.root.string() + "/", *env.host);
    mgr.AttachToOperation(op);
    op->Start();
    op->Wait();

    const auto alpha = env.root / "alpha";
    const auto beta = alpha / "beta";
    REQUIRE(std::filesystem::is_directory(beta));

    // External file inside intermediate directory "alpha" (not "beta") must be caught as fatal conflict
    // before touching "beta".
    UndoTestEnv::WriteFile(alpha / "keep.txt", "important");
    const auto undo_conflict = mgr.ExecuteUndoSync(false);
    CHECK(!undo_conflict.success);
    REQUIRE(!undo_conflict.conflicts.empty());
    CHECK(std::ranges::any_of(undo_conflict.conflicts, [](const UndoConflict &_c) { return _c.fatal; }));
    CHECK(std::filesystem::is_directory(beta));

    std::filesystem::remove(alpha / "keep.txt");
    REQUIRE(mgr.ExecuteUndoSync(false).success);
    REQUIRE(!std::filesystem::exists(alpha));

    // Someone creates a regular file where "alpha" used to be -> Redo must fail fatally even if forced.
    UndoTestEnv::WriteFile(alpha, "not a directory");
    const auto redo_conflict = mgr.ExecuteRedoSync(false);
    CHECK(!redo_conflict.success);
    REQUIRE(!redo_conflict.conflicts.empty());
    CHECK(std::ranges::any_of(redo_conflict.conflicts, [](const UndoConflict &_c) { return _c.fatal; }));

    const auto redo_forced = mgr.ExecuteRedoSync(true);
    CHECK(!redo_forced.success);
    CHECK(UndoTestEnv::ReadFile(alpha) == "not a directory");
    CHECK(mgr.CanRedo());
}

TEST_CASE("FileUndo Move does not silently recreate deleted parent directory via Copying fallback")
{
    UndoTestEnv env("move_missing_parent");
    FileUndoManager mgr(30);

    const auto sub = env.root / "sub";
    const auto src = sub / "item.txt";
    const auto dst = env.root / "item.txt";
    UndoTestEnv::WriteFile(src, "payload");

    const auto listing = env.host->FetchSingleItemListing(src.string(), 0);
    REQUIRE(listing.has_value());
    nc::ops::CopyingOptions opts;
    opts.docopy = false;
    auto op = std::make_shared<nc::ops::Copying>(
        std::vector<VFSListingItem>{(*listing)->Item(0)}, dst.string(), env.host, opts);
    mgr.AttachToOperation(op);
    op->Start();
    op->Wait();
    REQUIRE(std::filesystem::exists(dst));

    // Delete original parent directory before Undo.
    std::filesystem::remove(sub);
    REQUIRE(!std::filesystem::exists(sub));

    const auto undo_res = mgr.ExecuteUndoSync(true);
    CHECK(!undo_res.success);
    CHECK(!std::filesystem::exists(sub));
    CHECK(UndoTestEnv::ReadFile(dst) == "payload");
}

namespace {

// Delegating host that simulates a NativeFS volume with controllable Trash errors (e.g. ENOTSUP on SMB,
// or EACCES on permission failure).
class MockTrashErrorHost final : public VFSHost
{
public:
    MockTrashErrorHost(std::shared_ptr<nc::vfs::NativeHost> _base,
                       int _trash_errno,
                       std::filesystem::path _trash_dir = {})
        : VFSHost("", nullptr, "mock_trash"), m_Base(std::move(_base)), m_TrashErrno(_trash_errno),
          m_TrashDir(std::move(_trash_dir))
    {
    }

    bool IsWritable() const override { return true; }
    bool IsNativeFS() const noexcept override { return true; }

    std::expected<VFSStat, Error>
    Stat(std::string_view _path, unsigned long _flags, const VFSCancelChecker &_cancel_checker = {}) override
    {
        return m_Base->Stat(_path, _flags, _cancel_checker);
    }

    std::expected<VFSListingPtr, Error> FetchSingleItemListing(std::string_view _path,
                                                               unsigned long _flags,
                                                               const VFSCancelChecker &_cancel_checker = {}) override
    {
        return m_Base->FetchSingleItemListing(_path, _flags, _cancel_checker);
    }

    std::expected<void, Error> IterateDirectoryListing(std::string_view _path,
                                                       const std::function<bool(const VFSDirEnt &)> &_handler) override
    {
        return m_Base->IterateDirectoryListing(_path, _handler);
    }

    std::expected<void, Error> Unlink(std::string_view _path, const VFSCancelChecker &_cancel_checker = {}) override
    {
        return m_Base->Unlink(_path, _cancel_checker);
    }

    std::expected<void, Error> RemoveDirectory(std::string_view _path,
                                               const VFSCancelChecker &_cancel_checker = {}) override
    {
        return m_Base->RemoveDirectory(_path, _cancel_checker);
    }

    std::expected<void, Error>
    Rename(std::string_view _from, std::string_view _to, const VFSCancelChecker &_cancel_checker = {}) override
    {
        return m_Base->Rename(_from, _to, _cancel_checker);
    }

    std::expected<std::string, Error> TrashReturningPath(std::string_view _path,
                                                         [[maybe_unused]] const VFSCancelChecker &_cancel = {}) override
    {
        if( m_TrashErrno )
            return std::unexpected(nc::Error{nc::Error::POSIX, m_TrashErrno});
        const auto trashed = m_TrashDir / std::filesystem::path(_path).filename();
        if( auto result = m_Base->Rename(_path, trashed.native()); !result )
            return std::unexpected(result.error());
        return trashed.filename() == "unknown.txt" ? std::string{} : trashed.native();
    }

private:
    std::shared_ptr<nc::vfs::NativeHost> m_Base;
    int m_TrashErrno;
    std::filesystem::path m_TrashDir;
};

// Minimal host simulating a case-sensitive filesystem where "foo.txt" and "Foo.txt" are distinct inodes.
class MockCaseSensitiveHost final : public VFSHost
{
public:
    MockCaseSensitiveHost() : VFSHost("", nullptr, "mock_cs") {}

    bool IsWritable() const override { return true; }
    bool same_inode = false;
    bool rename_called = false;

    std::expected<VFSStat, Error> Stat(std::string_view _path,
                                       [[maybe_unused]] unsigned long _flags,
                                       [[maybe_unused]] const VFSCancelChecker &_cancel = {}) override
    {
        VFSStat st{};
        st.meaning.inode = 1;
        st.meaning.dev = 1;
        st.dev = 1;
        st.mode = S_IFREG | 0644;
        if( _path == "/dir/Foo.txt" ) {
            st.inode = 100;
            return st;
        }
        if( _path == "/dir/foo.txt" ) {
            st.inode = same_inode ? 100 : 200;
            return st;
        }
        return std::unexpected(nc::Error{nc::Error::POSIX, ENOENT});
    }

    std::expected<void, Error> Rename([[maybe_unused]] std::string_view _from,
                                      [[maybe_unused]] std::string_view _to,
                                      [[maybe_unused]] const VFSCancelChecker &_cancel = {}) override
    {
        rename_called = true;
        return {};
    }
};

} // namespace

TEST_CASE("FileUndo Copy never permanently deletes a file if Trash is unavailable")
{
    UndoTestEnv env("trashless_copy");

    // 1. Directory copy on ENOTSUP volume: must NOT permanently delete (especially with internal edits).
    {
        auto host = std::make_shared<MockTrashErrorHost>(env.host, ENOTSUP);
        const auto src_dir = env.root / "src_dir";
        const auto dst_dir = env.root / "dst_dir";
        UndoTestEnv::WriteFile(src_dir / "a.txt", "orig");
        UndoTestEnv::WriteFile(dst_dir / "a.txt", "orig");

        CopyOrDuplicateUndoCommand::Entry entry;
        entry.src_host = host;
        entry.src_path = src_dir.string();
        entry.dst_host = host;
        entry.dst_path = dst_dir.string();
        entry.is_dir = true;
        entry.dst_snapshot = FileSnapshot::Capture(*host, dst_dir.string());

        // User edits inside copied directory after copy completes.
        UndoTestEnv::WriteFile(dst_dir / "user_edit.txt", "precious work");

        FileUndoManager mgr(30);
        mgr.PushCommand(std::make_shared<CopyOrDuplicateUndoCommand>(
            UndoActionKind::Copy, std::vector<CopyOrDuplicateUndoCommand::Entry>{entry}));

        const auto res = mgr.ExecuteUndoSync(false);
        CHECK(!res.success);
        CHECK(UndoTestEnv::ReadFile(dst_dir / "user_edit.txt") == "precious work");
    }

    // 2. File copy when Trash fails with EACCES (not ENOTSUP): must NOT escalate to permanent delete.
    {
        auto host = std::make_shared<MockTrashErrorHost>(env.host, EACCES);
        const auto src_file = env.root / "src_perm.txt";
        const auto dst_file = env.root / "dst_perm.txt";
        UndoTestEnv::WriteFile(src_file, "data");
        UndoTestEnv::WriteFile(dst_file, "data");

        CopyOrDuplicateUndoCommand::Entry entry;
        entry.src_host = host;
        entry.src_path = src_file.string();
        entry.dst_host = host;
        entry.dst_path = dst_file.string();
        entry.is_dir = false;
        entry.dst_snapshot = FileSnapshot::Capture(*host, dst_file.string());

        FileUndoManager mgr(30);
        mgr.PushCommand(std::make_shared<CopyOrDuplicateUndoCommand>(
            UndoActionKind::Copy, std::vector<CopyOrDuplicateUndoCommand::Entry>{entry}));

        const auto res = mgr.ExecuteUndoSync(false);
        CHECK(!res.success);
        CHECK(UndoTestEnv::ReadFile(dst_file) == "data");
    }

    // An intact source does not authorize permanently deleting its copy.
    {
        auto host = std::make_shared<MockTrashErrorHost>(env.host, ENOTSUP);
        const auto src_file = env.root / "src_ok.txt";
        const auto dst_file = env.root / "dst_ok.txt";
        UndoTestEnv::WriteFile(src_file, "data");
        UndoTestEnv::WriteFile(dst_file, "data");

        CopyOrDuplicateUndoCommand::Entry entry;
        entry.src_host = env.host;
        entry.src_path = src_file.string();
        entry.dst_host = host;
        entry.dst_path = dst_file.string();
        entry.is_dir = false;
        entry.dst_snapshot = FileSnapshot::Capture(*host, dst_file.string());

        FileUndoManager mgr(30);
        mgr.PushCommand(std::make_shared<CopyOrDuplicateUndoCommand>(
            UndoActionKind::Copy, std::vector<CopyOrDuplicateUndoCommand::Entry>{entry}));

        const auto res = mgr.ExecuteUndoSync(false);
        CHECK_FALSE(res.success);
        CHECK(UndoTestEnv::ReadFile(dst_file) == "data");
        CHECK(std::filesystem::exists(src_file));
    }
}

TEST_CASE("FileUndo rolls back recoverable copies when a later Trash result has no path")
{
    UndoTestEnv env("copy_unknown_trash_path");
    const auto trash = env.root / "Trash";
    std::filesystem::create_directory(trash);
    auto host = std::make_shared<MockTrashErrorHost>(env.host, 0, trash);
    std::vector<CopyOrDuplicateUndoCommand::Entry> entries;
    for( const auto name : {"known.txt", "unknown.txt"} ) {
        const auto path = env.root / name;
        UndoTestEnv::WriteFile(path, name);
        CopyOrDuplicateUndoCommand::Entry entry;
        entry.dst_host = host;
        entry.dst_path = path.string();
        entry.dst_snapshot = FileSnapshot::Capture(*host, path.string());
        entries.push_back(std::move(entry));
    }
    CopyOrDuplicateUndoCommand command(UndoActionKind::Copy, std::move(entries));
    const auto result = command.ExecuteUndo(false);
    CHECK_FALSE(result.success);
    CHECK(result.inconsistent);
    CHECK(UndoTestEnv::ReadFile(env.root / "known.txt") == "known.txt");
    CHECK(UndoTestEnv::ReadFile(trash / "unknown.txt") == "unknown.txt");
    CHECK_FALSE(std::filesystem::exists(trash / "known.txt"));
}

TEST_CASE("FileUndo never overwrites distinct case-only sibling on case-sensitive filesystems")
{
    auto host = std::make_shared<MockCaseSensitiveHost>();
    SECTION("Distinct files")
    {
    }
    SECTION("Hard links to the same file")
    {
        host->same_inode = true;
    }
    MoveOrRenameUndoCommand::Entry entry;
    entry.src_host = host;
    entry.src_path = "/dir/foo.txt";
    entry.dst_host = host;
    entry.dst_path = "/dir/Foo.txt";
    entry.dst_snapshot = FileSnapshot::Capture(*host, entry.dst_path);

    FileUndoManager mgr(30);
    mgr.PushCommand(std::make_shared<MoveOrRenameUndoCommand>(UndoActionKind::Rename,
                                                              std::vector<MoveOrRenameUndoCommand::Entry>{entry}));

    const auto conflicts = mgr.ExecuteUndoSync(false);
    CHECK(!conflicts.success);
    REQUIRE(!conflicts.conflicts.empty());
    CHECK(std::ranges::any_of(conflicts.conflicts, [](const UndoConflict &_c) { return _c.fatal; }));

    const auto forced = mgr.ExecuteUndoSync(true);
    CHECK(!forced.success);
    CHECK(!host->rename_called);
}

TEST_CASE("FileUndoManager safely destroys with pending async notifications and unstarted operations")
{
    UndoTestEnv env("lifetime");
    {
        FileUndoManager mgr(30);
        auto unstarted = std::make_shared<nc::ops::DirectoryCreation>("never_run", env.root.string() + "/", *env.host);
        mgr.AttachToOperation(unstarted);
        mgr.PushCommand(
            std::make_shared<NewFolderUndoCommand>(env.host, std::vector<std::string>{(env.root / "x").string()}));
        unstarted.reset(); // destroyed without NotifyAboutFinish
    }
    // Pump the main queue so any queued NotifyObserversAsync blocks execute after mgr is destroyed.
    CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.05, false);
    CHECK(true);
}
