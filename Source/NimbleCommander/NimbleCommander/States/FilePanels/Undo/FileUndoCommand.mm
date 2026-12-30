// Copyright (C) 2026 Michael Kazakov. Subject to GNU General Public License version 3.
#include "FileUndoCommand.h"
#include <Cocoa/Cocoa.h>
#include <RoutedIO/Trash.h>
#include <VFS/Native.h>
#include <cstdio>
#include <Utility/StringExtras.h>
#include <algorithm>
#include <cerrno>
#include <expected>
#include <filesystem>
#include <sys/stat.h>

namespace nc::panel::undo {

namespace {

std::string FilenameFromPath(const std::string &_path)
{
    if( _path.empty() )
        return {};
    std::string trimmed = _path;
    while( trimmed.size() > 1 && trimmed.back() == '/' )
        trimmed.pop_back();
    const auto slash = trimmed.rfind('/');
    if( slash == std::string::npos )
        return trimmed;
    return trimmed.substr(slash + 1);
}

std::string ParentDirFromPath(const std::string &_path)
{
    if( _path.empty() )
        return {};
    std::string trimmed = _path;
    while( trimmed.size() > 1 && trimmed.back() == '/' )
        trimmed.pop_back();
    const auto slash = trimmed.rfind('/');
    if( slash == std::string::npos )
        return {};
    if( slash == 0 )
        return "/";
    return trimmed.substr(0, slash + 1);
}

bool EntryExists(VFSHost &_host, const std::string &_path)
{
    return _host.Stat(_path, VFSFlags::F_NoFollow).has_value();
}

bool IsDirectoryEmpty(VFSHost &_host, const std::string &_path)
{
    bool has_child = false;
    const auto rc = _host.IterateDirectoryListing(_path, [&](const VFSDirEnt &_ent) {
        const std::string_view name(_ent.name);
        if( name != "." && name != ".." ) {
            has_child = true;
            return false;
        }
        return true;
    });
    if( !rc )
        return false;
    return !has_child;
}

bool DirectoryContainsOnly(VFSHost &_host, const std::string &_path, std::string_view _expected_child)
{
    bool has_unexpected = false;
    const auto rc = _host.IterateDirectoryListing(_path, [&](const VFSDirEnt &_ent) {
        const std::string_view name(_ent.name);
        if( name == "." || name == ".." )
            return true;
        if( name != _expected_child ) {
            has_unexpected = true;
            return false;
        }
        return true;
    });
    if( !rc )
        return false;
    return !has_unexpected;
}

std::string LocalizedString(NSString *_key)
{
    NSString *const s = NSLocalizedString(_key, "");
    return s ? std::string(s.UTF8String) : std::string(_key.UTF8String);
}

NSString *ActionVerbNS(UndoActionKind _kind)
{
    switch( _kind ) {
        case UndoActionKind::Move:
            return NSLocalizedString(@"Move", "Undo action name for file move");
        case UndoActionKind::Copy:
            return NSLocalizedString(@"Copy", "Undo action name for file copy");
        case UndoActionKind::Rename:
            return NSLocalizedString(@"Rename", "Undo action name for file rename");
        case UndoActionKind::Trash:
            return NSLocalizedString(@"Move to Trash", "Undo action name for moving to Trash");
        case UndoActionKind::Duplicate:
            return NSLocalizedString(@"Duplicate", "Undo action name for file duplicate");
        case UndoActionKind::BatchRename:
            return NSLocalizedString(@"Batch Rename", "Undo action name for batch rename");
        case UndoActionKind::NewFolder:
            return NSLocalizedString(@"New Folder", "Undo action name for creating a new folder");
    }
    return NSLocalizedString(@"File Operation", "Fallback undo action name");
}

// Copies/moves a single item. Never overwrites or nests into an existing directory.
std::string MakeTempSiblingPath(VFSHost &_host, const std::string &_path, size_t _idx)
{
    const std::string parent = ParentDirFromPath(_path);
    const std::string base = parent + ".nc_undo_tmp_" + std::to_string(_idx) + "_" +
                             std::to_string(std::chrono::steady_clock::now().time_since_epoch().count());
    std::string candidate = base;
    for( int attempt = 0; attempt < 32 && EntryExists(_host, candidate); ++attempt )
        candidate = base + "_" + std::to_string(attempt);
    return candidate;
}

// True when _a and _b refer to the exact same directory entry (e.g. case-only rename on a
// case-insensitive filesystem), verified via lstat (inode + dev) so case-sensitive filesystems
// never mistake distinct files that differ only in case.
bool IsSameEntry(VFSHost &_host, const std::string &_a, const std::string &_b)
{
    if( _a == _b )
        return true;
    if( !LowercaseEqual(_a, _b) || _host.IsCaseSensitiveAtPath(ParentDirFromPath(_b)) )
        return false;
    const auto st_a = _host.Stat(_a, VFSFlags::F_NoFollow);
    const auto st_b = _host.Stat(_b, VFSFlags::F_NoFollow);
    if( !st_a || !st_b )
        return false;
    if( !st_a->meaning.inode || !st_b->meaning.inode || st_a->inode == 0 )
        return false;
    if( st_a->inode != st_b->inode )
        return false;
    if( st_a->meaning.dev && st_b->meaning.dev && st_a->dev != st_b->dev )
        return false;
    return true;
}

// True when _target is occupied by something other than _source itself.
bool TargetIsOccupied(VFSHost &_host, const std::string &_source, const std::string &_target)
{
    if( !EntryExists(_host, _target) )
        return false;
    return !IsSameEntry(_host, _source, _target);
}

// Renames without ever replacing an existing item (POSIX rename() would silently overwrite it).
std::expected<void, std::string> RenameNoReplace(VFSHost &_host, const std::string &_from, const std::string &_to)
{
    if( TargetIsOccupied(_host, _from, _to) )
        return std::unexpected(LocalizedString(@"Destination already exists"));
    if( auto *const native = dynamic_cast<nc::vfs::NativeHost *>(&_host); native && !IsSameEntry(_host, _from, _to) ) {
        if( ::renamex_np(_from.c_str(), _to.c_str(), RENAME_EXCL) != 0 ) {
            const int error = errno;
            return std::unexpected(nc::Error{nc::Error::POSIX, error}.LocalizedFailureReason());
        }
        native->InvalidateDirectoryCacheFor(ParentDirFromPath(_from));
        native->InvalidateDirectoryCacheFor(ParentDirFromPath(_to));
        native->NotifyPathMutated(_from);
        native->NotifyPathMutated(_to);
        return {};
    }
    const auto rc = _host.Rename(_from, _to);
    if( !rc )
        return std::unexpected(rc.error().LocalizedFailureReason());
    return {};
}

struct MoveStep {
    VFSHostPtr from_host;
    std::string from;
    VFSHostPtr to_host;
    std::string to;
    FileSnapshot snapshot;
};

// Keep each move atomic. A cross-volume copy followed by deletion cannot provide this guarantee.
std::expected<void, std::string> MoveItemNoReplace(const MoveStep &_step, bool _allow_modified, bool &_inconsistent)
{
    if( !_step.from_host || _step.from_host != _step.to_host )
        return std::unexpected(LocalizedString(@"Undo requires the original filesystem"));
    if( !_step.snapshot.Matches(*_step.from_host, _step.from, _allow_modified) )
        return std::unexpected(LocalizedString(@"The item changed before it could be moved"));
    const auto rc = RenameNoReplace(*_step.from_host, _step.from, _step.to);
    if( !rc )
        return std::unexpected(rc.error());
    if( !_step.snapshot.Matches(*_step.to_host, _step.to, true) ) {
        _inconsistent = true;
        return std::unexpected(LocalizedString(@"The moved item could not be verified"));
    }
    return {};
}

// Executes the steps in order. On failure, already completed steps are reverted in reverse order.
// result.inconsistent is set when that revert itself fails.
UndoExecutionResult RunMovePlan(const std::vector<MoveStep> &_plan)
{
    UndoExecutionResult res;
    for( size_t i = 0; i < _plan.size(); ++i ) {
        const auto rc = MoveItemNoReplace(_plan[i], false, res.inconsistent);
        if( rc )
            continue;
        res.error_message = rc.error();
        for( size_t j = i; j-- > 0; ) {
            const auto &s = _plan[j];
            if( !MoveItemNoReplace(MoveStep{.from_host = s.to_host,
                                            .from = s.to,
                                            .to_host = s.from_host,
                                            .to = s.from,
                                            .snapshot = s.snapshot},
                                   true,
                                   res.inconsistent) )
                res.inconsistent = true;
        }
        return res;
    }
    res.success = true;
    return res;
}

// Builds a plan to move every _from[i] to _to[i]. When a target is currently occupied by another item of the same
// set (e.g. a->b, b->a), items are first parked under temporary names in their current directory.
std::vector<MoveStep> BuildMovePlan(const std::vector<MoveStep> &_moves)
{
    const bool same_host = !_moves.empty() && std::ranges::all_of(_moves, [&](const MoveStep &_m) {
        return _m.from_host && _m.from_host == _m.to_host && _m.from_host == _moves.front().from_host;
    });
    const bool has_cycle =
        _moves.size() >= 2 && std::ranges::any_of(_moves, [&](const MoveStep &_m) {
            return std::ranges::any_of(_moves, [&](const MoveStep &_other) {
                return &_other != &_m && _other.from_host == _m.to_host && LowercaseEqual(_other.from, _m.to);
            });
        });
    if( !has_cycle || !same_host )
        return _moves;

    std::vector<MoveStep> plan;
    plan.reserve(_moves.size() * 2);
    std::vector<std::string> temps(_moves.size());
    for( size_t i = 0; i < _moves.size(); ++i ) {
        temps[i] = MakeTempSiblingPath(*_moves[i].from_host, _moves[i].from, i);
        plan.push_back(MoveStep{.from_host = _moves[i].from_host,
                                .from = _moves[i].from,
                                .to_host = _moves[i].from_host,
                                .to = temps[i],
                                .snapshot = _moves[i].snapshot});
    }
    for( size_t i = 0; i < _moves.size(); ++i )
        plan.push_back(MoveStep{.from_host = _moves[i].from_host,
                                .from = temps[i],
                                .to_host = _moves[i].to_host,
                                .to = _moves[i].to,
                                .snapshot = _moves[i].snapshot});
    return plan;
}

} // namespace

FileSnapshot FileSnapshot::FromStat(const VFSStat &_stat)
{
    FileSnapshot snap;
    snap.size = _stat.size;
    snap.mtime = _stat.mtime;
    snap.inode = _stat.inode;
    snap.dev = _stat.dev;
    snap.mode = _stat.mode;
    snap.has_identity = _stat.meaning.inode && _stat.meaning.dev && _stat.inode != 0;
    snap.is_dir = S_ISDIR(_stat.mode);
    snap.valid = snap.has_identity;
    return snap;
}

FileSnapshot FileSnapshot::Capture(VFSHost &_host, const std::string &_path)
{
    const auto st = _host.Stat(_path, VFSFlags::F_NoFollow);
    return st ? FromStat(*st) : FileSnapshot{};
}

bool FileSnapshot::MatchesIdentity(const FileSnapshot &_other) const
{
    return valid && _other.valid && inode == _other.inode && dev == _other.dev &&
           (mode & S_IFMT) == (_other.mode & S_IFMT);
}

bool FileSnapshot::Matches(VFSHost &_host, const std::string &_path, bool _allow_modified) const
{
    if( !valid )
        return false;
    const auto current = Capture(_host, _path);
    if( !MatchesIdentity(current) )
        return false;
    return is_dir || _allow_modified ||
           (current.size == size && current.mtime.tv_sec == mtime.tv_sec && current.mtime.tv_nsec == mtime.tv_nsec);
}

FileUndoCommand::FileUndoCommand(UndoActionKind _kind, std::vector<std::string> _display_names)
    : m_Kind(_kind), m_Timestamp(std::chrono::system_clock::now()), m_DisplayNames(std::move(_display_names))
{
}

std::string FileUndoCommand::SummaryTitle() const
{
    NSString *const verb = ActionVerbNS(m_Kind);
    if( m_DisplayNames.empty() )
        return verb.UTF8String;

    NSString *const first = [NSString stringWithUTF8StdStringFallback:m_DisplayNames.front()];
    if( m_DisplayNames.size() == 1 ) {
        NSString *const fmt =
            NSLocalizedString(@"%@ \"%@\"", "Undo history summary for a single item, e.g. Move \"foo.txt\"");
        return [NSString stringWithFormat:fmt, verb, first].UTF8String;
    }
    NSString *const fmt = NSLocalizedString(@"%@ \"%@\" and %lu more", "Undo history summary for multiple items");
    return
        [NSString stringWithFormat:fmt, verb, first, static_cast<unsigned long>(m_DisplayNames.size() - 1)].UTF8String;
}

std::string FileUndoCommand::UndoMenuTitle() const
{
    NSString *const summary = [NSString stringWithUTF8StdStringFallback:SummaryTitle()];
    NSString *const fmt = NSLocalizedString(@"Undo %@", "Edit menu dynamic Undo title");
    return [NSString stringWithFormat:fmt, summary].UTF8String;
}

std::string FileUndoCommand::RedoMenuTitle() const
{
    NSString *const summary = [NSString stringWithUTF8StdStringFallback:SummaryTitle()];
    NSString *const fmt = NSLocalizedString(@"Redo %@", "Edit menu dynamic Redo title");
    return [NSString stringWithFormat:fmt, summary].UTF8String;
}

// MARK: - MoveOrRenameUndoCommand

std::vector<std::string> MoveOrRenameUndoCommand::ExtractDisplayNames(const std::vector<Entry> &_entries)
{
    std::vector<std::string> names;
    names.reserve(_entries.size());
    for( const auto &e : _entries )
        names.push_back(FilenameFromPath(e.dst_path.empty() ? e.src_path : e.dst_path));
    return names;
}

MoveOrRenameUndoCommand::MoveOrRenameUndoCommand(UndoActionKind _kind, std::vector<Entry> _entries)
    : FileUndoCommand(_kind, ExtractDisplayNames(_entries)), m_Entries(std::move(_entries))
{
}

std::vector<UndoConflict> MoveOrRenameUndoCommand::CheckUndoConflicts() const
{
    std::vector<UndoConflict> conflicts;

    for( const auto &e : m_Entries ) {
        if( e.was_overwritten ) {
            conflicts.push_back(
                {.path = e.dst_path, .reason = LocalizedString(@"Original file was overwritten"), .fatal = true});
            continue;
        }
        if( !e.src_host || !e.dst_host || !e.src_host->IsWritable() || !e.dst_host->IsWritable() ) {
            conflicts.push_back({.path = e.dst_path,
                                 .reason = LocalizedString(@"Filesystem is read-only or disconnected"),
                                 .fatal = true});
            continue;
        }
        if( !EntryExists(*e.dst_host, e.dst_path) ) {
            conflicts.push_back(
                {.path = e.dst_path, .reason = LocalizedString(@"File no longer exists"), .fatal = true});
            continue;
        }
        if( !e.dst_snapshot.Matches(*e.dst_host, e.dst_path) ) {
            const auto observed = FileSnapshot::Capture(*e.dst_host, e.dst_path);
            conflicts.push_back({.path = e.dst_path,
                                 .reason = LocalizedString(@"File was modified externally"),
                                 .fatal = !e.dst_snapshot.MatchesIdentity(observed),
                                 .observed = observed});
        }
        // Never replace an unrelated item that now occupies the original location.
        const bool occupied_by_sibling = std::ranges::any_of(m_Entries, [&](const Entry &_other) {
            return _other.dst_host == e.src_host && IsSameEntry(*e.src_host, _other.dst_path, e.src_path);
        });
        if( !occupied_by_sibling && TargetIsOccupied(*e.src_host, e.dst_path, e.src_path) ) {
            conflicts.push_back(
                {.path = e.src_path, .reason = LocalizedString(@"Destination already exists"), .fatal = true});
        }
    }
    return conflicts;
}

std::vector<UndoConflict> MoveOrRenameUndoCommand::CheckRedoConflicts() const
{
    std::vector<UndoConflict> conflicts;

    for( const auto &e : m_Entries ) {
        if( !e.src_host || !e.dst_host || !e.src_host->IsWritable() || !e.dst_host->IsWritable() ) {
            conflicts.push_back({.path = e.src_path,
                                 .reason = LocalizedString(@"Filesystem is read-only or disconnected"),
                                 .fatal = true});
            continue;
        }
        if( !EntryExists(*e.src_host, e.src_path) ) {
            conflicts.push_back(
                {.path = e.src_path, .reason = LocalizedString(@"File no longer exists"), .fatal = true});
            continue;
        }
        if( !e.src_snapshot.Matches(*e.src_host, e.src_path) ) {
            const auto observed = FileSnapshot::Capture(*e.src_host, e.src_path);
            conflicts.push_back({.path = e.src_path,
                                 .reason = LocalizedString(@"File was modified externally"),
                                 .fatal = !e.src_snapshot.MatchesIdentity(observed),
                                 .observed = observed});
        }
        const bool occupied_by_sibling = std::ranges::any_of(m_Entries, [&](const Entry &_other) {
            return _other.src_host == e.dst_host && IsSameEntry(*e.dst_host, _other.src_path, e.dst_path);
        });
        if( !occupied_by_sibling && TargetIsOccupied(*e.dst_host, e.src_path, e.dst_path) ) {
            conflicts.push_back(
                {.path = e.dst_path, .reason = LocalizedString(@"Destination already exists"), .fatal = true});
        }
    }
    return conflicts;
}

static FileSnapshot
ExpectedMoveSnapshot(const FileSnapshot &_original, const std::string &_path, std::span<const UndoConflict> _confirmed)
{
    const auto match = std::ranges::find_if(_confirmed, [&](const UndoConflict &_entry) {
        return _entry.path == _path && !_entry.fatal && _original.MatchesIdentity(_entry.observed);
    });
    return match != _confirmed.end() ? match->observed : _original;
}

UndoExecutionResult MoveOrRenameUndoCommand::ExecuteUndo(bool _skip_preflight, std::span<const UndoConflict> _confirmed)
{
    if( !_skip_preflight ) {
        UndoExecutionResult res;
        res.conflicts = CheckUndoConflicts();
        if( !res.conflicts.empty() )
            return res;
    }

    // Revert in reverse order so that chained moves unwind correctly.
    std::vector<MoveStep> moves;
    moves.reserve(m_Entries.size());
    for( auto it = m_Entries.rbegin(); it != m_Entries.rend(); ++it )
        moves.push_back(MoveStep{.from_host = it->dst_host,
                                 .from = it->dst_path,
                                 .to_host = it->src_host,
                                 .to = it->src_path,
                                 .snapshot = ExpectedMoveSnapshot(it->dst_snapshot, it->dst_path, _confirmed)});

    auto res = RunMovePlan(BuildMovePlan(moves));
    if( res.success ) {
        for( auto &e : m_Entries ) {
            if( const auto current = FileSnapshot::Capture(*e.src_host, e.src_path);
                current.valid && current.inode == e.dst_snapshot.inode && current.dev == e.dst_snapshot.dev )
                e.src_snapshot = current;
            else
                e.src_snapshot = e.dst_snapshot;
        }
    }
    return res;
}

UndoExecutionResult MoveOrRenameUndoCommand::ExecuteRedo(bool _skip_preflight, std::span<const UndoConflict> _confirmed)
{
    if( !_skip_preflight ) {
        UndoExecutionResult res;
        res.conflicts = CheckRedoConflicts();
        if( !res.conflicts.empty() )
            return res;
    }

    std::vector<MoveStep> moves;
    moves.reserve(m_Entries.size());
    for( const auto &e : m_Entries )
        moves.push_back(MoveStep{.from_host = e.src_host,
                                 .from = e.src_path,
                                 .to_host = e.dst_host,
                                 .to = e.dst_path,
                                 .snapshot = ExpectedMoveSnapshot(e.src_snapshot, e.src_path, _confirmed)});

    auto res = RunMovePlan(BuildMovePlan(moves));
    if( res.success ) {
        for( auto &e : m_Entries ) {
            if( const auto current = FileSnapshot::Capture(*e.dst_host, e.dst_path);
                current.valid && current.inode == e.src_snapshot.inode && current.dev == e.src_snapshot.dev )
                e.dst_snapshot = current;
            else
                e.dst_snapshot = e.src_snapshot;
        }
    }
    return res;
}

std::vector<std::string> MoveOrRenameUndoCommand::AffectedDirectories() const
{
    std::vector<std::string> dirs;
    dirs.reserve(2 * m_Entries.size());
    for( const auto &e : m_Entries ) {
        dirs.push_back(ParentDirFromPath(e.src_path));
        dirs.push_back(ParentDirFromPath(e.dst_path));
    }
    return dirs;
}

// MARK: - CopyOrDuplicateUndoCommand

std::vector<std::string> CopyOrDuplicateUndoCommand::ExtractDisplayNames(const std::vector<Entry> &_entries)
{
    std::vector<std::string> names;
    names.reserve(_entries.size());
    for( const auto &e : _entries )
        names.push_back(FilenameFromPath(e.dst_path));
    return names;
}

CopyOrDuplicateUndoCommand::CopyOrDuplicateUndoCommand(UndoActionKind _kind, std::vector<Entry> _entries)
    : FileUndoCommand(_kind, ExtractDisplayNames(_entries)), m_Entries(std::move(_entries))
{
}

std::vector<UndoConflict> CopyOrDuplicateUndoCommand::CheckUndoConflicts() const
{
    std::vector<UndoConflict> conflicts;
    for( const auto &e : m_Entries ) {
        if( e.was_overwritten ) {
            conflicts.push_back(
                {.path = e.dst_path, .reason = LocalizedString(@"Original file was overwritten"), .fatal = true});
            continue;
        }
        if( !e.dst_host || !e.dst_host->IsWritable() ) {
            conflicts.push_back({.path = e.dst_path,
                                 .reason = LocalizedString(@"Filesystem is read-only or disconnected"),
                                 .fatal = true});
            continue;
        }
        if( !EntryExists(*e.dst_host, e.dst_path) ) {
            conflicts.push_back(
                {.path = e.dst_path, .reason = LocalizedString(@"File no longer exists"), .fatal = true});
            continue;
        }
        if( !e.dst_snapshot.Matches(*e.dst_host, e.dst_path) ) {
            conflicts.push_back(
                {.path = e.dst_path, .reason = LocalizedString(@"File was modified externally"), .fatal = true});
        }
    }
    return conflicts;
}

std::vector<UndoConflict> CopyOrDuplicateUndoCommand::CheckRedoConflicts() const
{
    std::vector<UndoConflict> conflicts;
    for( const auto &e : m_Entries ) {
        if( !e.dst_host || !e.dst_host->IsWritable() ) {
            conflicts.push_back({.path = e.dst_path,
                                 .reason = LocalizedString(@"Filesystem is read-only or disconnected"),
                                 .fatal = true});
            continue;
        }
        if( EntryExists(*e.dst_host, e.dst_path) ) {
            conflicts.push_back(
                {.path = e.dst_path, .reason = LocalizedString(@"Destination already exists"), .fatal = true});
            continue;
        }
        if( e.trashed_path_for_redo.empty() || !e.trash_snapshot.Matches(*e.dst_host, e.trashed_path_for_redo) )
            conflicts.push_back({.path = e.dst_path,
                                 .reason = LocalizedString(@"The copied item is no longer available in Trash"),
                                 .fatal = true});
    }
    return conflicts;
}

// A copy can only be removed through recoverable Trash.
static bool RemoveCopiedItem(CopyOrDuplicateUndoCommand::Entry &_e, UndoExecutionResult &_result)
{
    if( !_e.dst_host || !_e.dst_host->IsNativeFS() || !_e.dst_snapshot.Matches(*_e.dst_host, _e.dst_path) ) {
        _result.error_message = LocalizedString(@"The original copied item could not be verified");
        return false;
    }
    const auto trashed = _e.dst_host->TrashReturningPath(_e.dst_path);
    if( !trashed ) {
        _result.error_message = trashed.error().LocalizedFailureReason();
        return false;
    }
    if( trashed->empty() || !_e.dst_snapshot.Matches(*_e.dst_host, *trashed) ) {
        _result.error_message = LocalizedString(@"The copied item could not be located in Trash");
        _result.inconsistent = true;
        return false;
    }
    _e.trashed_path_for_redo = *trashed;
    _e.trash_snapshot = _e.dst_snapshot;
    return true;
}

static bool RestoreItemFromTrash(VFSHost &_host,
                                 const std::string &_trashed_path,
                                 const std::string &_destination,
                                 const FileSnapshot &_snapshot,
                                 UndoExecutionResult &_result)
{
    if( _trashed_path.empty() || !_snapshot.Matches(_host, _trashed_path) ) {
        _result.error_message = LocalizedString(@"The item is no longer available in Trash");
        return false;
    }
    const auto renamed = RenameNoReplace(_host, _trashed_path, _destination);
    if( !renamed ) {
        _result.error_message = renamed.error();
        return false;
    }
    if( !_snapshot.Matches(_host, _destination, true) ) {
        _result.error_message = LocalizedString(@"The item restored from Trash could not be verified");
        _result.inconsistent = true;
        return false;
    }
    if( _host.IsNativeFS() )
        nc::routedio::RemoveOriginalPathAttribute(_destination);
    return true;
}

static bool RestoreCopiedItem(CopyOrDuplicateUndoCommand::Entry &_e, UndoExecutionResult &_result)
{
    if( !_e.dst_host ) {
        _result.error_message = LocalizedString(@"The original filesystem is not available");
        return false;
    }
    if( !RestoreItemFromTrash(*_e.dst_host, _e.trashed_path_for_redo, _e.dst_path, _e.trash_snapshot, _result) )
        return false;
    _e.trashed_path_for_redo.clear();
    return true;
}

UndoExecutionResult CopyOrDuplicateUndoCommand::ExecuteUndo(bool _skip_preflight,
                                                            [[maybe_unused]] std::span<const UndoConflict> _confirmed)
{
    UndoExecutionResult res;
    if( !_skip_preflight ) {
        res.conflicts = CheckUndoConflicts();
        if( !res.conflicts.empty() )
            return res;
    }

    for( size_t i = 0; i < m_Entries.size(); ++i ) {
        if( RemoveCopiedItem(m_Entries[i], res) )
            continue;
        // Roll back: restore what was already removed.
        UndoExecutionResult rollback;
        for( size_t j = i; j-- > 0; )
            if( !RestoreCopiedItem(m_Entries[j], rollback) )
                res.inconsistent = true;
        return res;
    }

    res.success = true;
    return res;
}

UndoExecutionResult CopyOrDuplicateUndoCommand::ExecuteRedo(bool _skip_preflight,
                                                            [[maybe_unused]] std::span<const UndoConflict> _confirmed)
{
    UndoExecutionResult res;
    if( !_skip_preflight ) {
        res.conflicts = CheckRedoConflicts();
        if( !res.conflicts.empty() )
            return res;
    }

    for( size_t i = 0; i < m_Entries.size(); ++i ) {
        if( RestoreCopiedItem(m_Entries[i], res) )
            continue;
        // Roll back: remove the items that were already brought back.
        UndoExecutionResult rollback;
        for( size_t j = i; j-- > 0; )
            if( !RemoveCopiedItem(m_Entries[j], rollback) )
                res.inconsistent = true;
        return res;
    }

    res.success = true;
    return res;
}

std::vector<std::string> CopyOrDuplicateUndoCommand::AffectedDirectories() const
{
    std::vector<std::string> dirs;
    dirs.reserve(m_Entries.size());
    for( const auto &e : m_Entries )
        dirs.push_back(ParentDirFromPath(e.dst_path));
    return dirs;
}

// MARK: - TrashUndoCommand

std::vector<std::string> TrashUndoCommand::ExtractDisplayNames(const std::vector<Entry> &_entries)
{
    std::vector<std::string> names;
    names.reserve(_entries.size());
    for( const auto &e : _entries )
        names.push_back(FilenameFromPath(e.orig_path));
    return names;
}

TrashUndoCommand::TrashUndoCommand(std::vector<Entry> _entries)
    : FileUndoCommand(UndoActionKind::Trash, ExtractDisplayNames(_entries)), m_Entries(std::move(_entries))
{
}

std::vector<UndoConflict> TrashUndoCommand::CheckUndoConflicts() const
{
    std::vector<UndoConflict> conflicts;
    for( const auto &e : m_Entries ) {
        if( !e.host || !e.host->IsWritable() ) {
            conflicts.push_back({.path = e.orig_path,
                                 .reason = LocalizedString(@"Filesystem is read-only or disconnected"),
                                 .fatal = true});
            continue;
        }
        if( e.trashed_path.empty() || !EntryExists(*e.host, e.trashed_path) ) {
            conflicts.push_back(
                {.path = e.orig_path, .reason = LocalizedString(@"Item is no longer in Trash"), .fatal = true});
            continue;
        }
        if( !e.snapshot.Matches(*e.host, e.trashed_path) ) {
            conflicts.push_back(
                {.path = e.orig_path, .reason = LocalizedString(@"The item in Trash has changed"), .fatal = true});
            continue;
        }
        if( EntryExists(*e.host, e.orig_path) ) {
            conflicts.push_back(
                {.path = e.orig_path, .reason = LocalizedString(@"Destination already exists"), .fatal = true});
        }
    }
    return conflicts;
}

std::vector<UndoConflict> TrashUndoCommand::CheckRedoConflicts() const
{
    std::vector<UndoConflict> conflicts;
    for( const auto &e : m_Entries ) {
        if( !e.host || !e.host->IsWritable() ) {
            conflicts.push_back({.path = e.orig_path,
                                 .reason = LocalizedString(@"Filesystem is read-only or disconnected"),
                                 .fatal = true});
            continue;
        }
        if( !EntryExists(*e.host, e.orig_path) ) {
            conflicts.push_back(
                {.path = e.orig_path, .reason = LocalizedString(@"File no longer exists"), .fatal = true});
            continue;
        }
        if( !e.snapshot.Matches(*e.host, e.orig_path) ) {
            conflicts.push_back(
                {.path = e.orig_path, .reason = LocalizedString(@"File was modified externally"), .fatal = true});
        }
    }
    return conflicts;
}

UndoExecutionResult TrashUndoCommand::ExecuteUndo(bool _skip_preflight,
                                                  [[maybe_unused]] std::span<const UndoConflict> _confirmed)
{
    UndoExecutionResult res;
    if( !_skip_preflight ) {
        res.conflicts = CheckUndoConflicts();
        if( !res.conflicts.empty() )
            return res;
    }

    for( size_t i = 0; i < m_Entries.size(); ++i ) {
        auto &e = m_Entries[i];
        if( !e.host ) {
            res.error_message = LocalizedString(@"The original filesystem is not available");
        }
        else if( RestoreItemFromTrash(*e.host, e.trashed_path, e.orig_path, e.snapshot, res) ) {
            continue;
        }
        // Roll back: send the already restored items to Trash again.
        for( size_t j = i; j-- > 0; ) {
            auto &done = m_Entries[j];
            if( !done.snapshot.Matches(*done.host, done.orig_path) ) {
                res.inconsistent = true;
                continue;
            }
            const auto trashed = done.host->TrashReturningPath(done.orig_path);
            if( trashed && !trashed->empty() && done.snapshot.Matches(*done.host, *trashed) )
                done.trashed_path = *trashed;
            else
                res.inconsistent = true;
        }
        return res;
    }

    res.success = true;
    return res;
}

UndoExecutionResult TrashUndoCommand::ExecuteRedo(bool _skip_preflight,
                                                  [[maybe_unused]] std::span<const UndoConflict> _confirmed)
{
    UndoExecutionResult res;
    if( !_skip_preflight ) {
        res.conflicts = CheckRedoConflicts();
        if( !res.conflicts.empty() )
            return res;
    }

    for( size_t i = 0; i < m_Entries.size(); ++i ) {
        auto &e = m_Entries[i];
        if( !e.host || !e.snapshot.Matches(*e.host, e.orig_path) ) {
            res.error_message = LocalizedString(@"The item changed before it could be moved to Trash");
        }
        else {
            const auto trashed = e.host->TrashReturningPath(e.orig_path);
            if( trashed && !trashed->empty() && e.snapshot.Matches(*e.host, *trashed) ) {
                e.trashed_path = *trashed;
                continue;
            }
            if( trashed ) {
                // Trashed, but the location inside Trash is unknown - Put Back is no longer possible.
                res.error_message = LocalizedString(@"Item is no longer in Trash");
                res.inconsistent = true;
            }
            else {
                res.error_message = trashed.error().LocalizedFailureReason();
            }
        }
        // Roll back: put the already trashed items back.
        UndoExecutionResult rollback;
        for( size_t j = i; j-- > 0; ) {
            auto &done = m_Entries[j];
            if( !RestoreItemFromTrash(*done.host, done.trashed_path, done.orig_path, done.snapshot, rollback) )
                res.inconsistent = true;
        }
        return res;
    }

    res.success = true;
    return res;
}

std::vector<std::string> TrashUndoCommand::AffectedDirectories() const
{
    std::vector<std::string> dirs;
    dirs.reserve(m_Entries.size());
    for( const auto &e : m_Entries )
        dirs.push_back(ParentDirFromPath(e.orig_path));
    return dirs;
}

// MARK: - NewFolderUndoCommand

std::vector<std::string> NewFolderUndoCommand::ExtractDisplayNames(const std::vector<std::string> &_dirs)
{
    if( _dirs.empty() )
        return {};
    return {FilenameFromPath(_dirs.back())};
}

NewFolderUndoCommand::NewFolderUndoCommand(VFSHostPtr _host,
                                           std::vector<std::string> _created_dirs,
                                           std::vector<FileSnapshot> _snapshots)
    : FileUndoCommand(UndoActionKind::NewFolder, ExtractDisplayNames(_created_dirs)), m_Host(std::move(_host)),
      m_CreatedDirs(std::move(_created_dirs)), m_Snapshots(std::move(_snapshots))
{
    if( m_Host && m_Snapshots.empty() )
        for( const auto &dir : m_CreatedDirs )
            m_Snapshots.push_back(FileSnapshot::Capture(*m_Host, dir));
}

std::vector<UndoConflict> NewFolderUndoCommand::CheckUndoConflicts() const
{
    std::vector<UndoConflict> conflicts;
    if( !m_Host || !m_Host->IsWritable() ) {
        conflicts.push_back({.path = m_CreatedDirs.empty() ? "" : m_CreatedDirs.back(),
                             .reason = LocalizedString(@"Filesystem is read-only or disconnected"),
                             .fatal = true});
        return conflicts;
    }

    // Check deepest folder first: every directory in the chain must still be a directory and contain
    // no external entries (the deepest must be empty; each parent must contain only the next child).
    for( size_t i = m_CreatedDirs.size(); i-- > 0; ) {
        const auto &dir = m_CreatedDirs[i];
        const auto st = m_Host->Stat(dir, VFSFlags::F_NoFollow);
        if( !st || !S_ISDIR(st->mode) || !m_Snapshots[i].Matches(*m_Host, dir) ) {
            conflicts.push_back(
                {.path = dir, .reason = LocalizedString(@"Folder identity has changed"), .fatal = true});
            continue;
        }
        if( i + 1 == m_CreatedDirs.size() ) {
            if( !IsDirectoryEmpty(*m_Host, dir) )
                conflicts.push_back(
                    {.path = dir, .reason = LocalizedString(@"Folder is no longer empty"), .fatal = true});
        }
        else {
            const std::string expected_child = FilenameFromPath(m_CreatedDirs[i + 1]);
            if( !DirectoryContainsOnly(*m_Host, dir, expected_child) )
                conflicts.push_back(
                    {.path = dir, .reason = LocalizedString(@"Folder is no longer empty"), .fatal = true});
        }
    }
    return conflicts;
}

std::vector<UndoConflict> NewFolderUndoCommand::CheckRedoConflicts() const
{
    std::vector<UndoConflict> conflicts;
    if( !m_Host || !m_Host->IsWritable() ) {
        conflicts.push_back({.path = m_CreatedDirs.empty() ? "" : m_CreatedDirs.back(),
                             .reason = LocalizedString(@"Filesystem is read-only or disconnected"),
                             .fatal = true});
        return conflicts;
    }
    for( const auto &dir : m_CreatedDirs ) {
        if( EntryExists(*m_Host, dir) ) {
            conflicts.push_back({.path = dir, .reason = LocalizedString(@"Destination already exists"), .fatal = true});
        }
    }
    return conflicts;
}

UndoExecutionResult NewFolderUndoCommand::ExecuteUndo(bool _skip_preflight,
                                                      [[maybe_unused]] std::span<const UndoConflict> _confirmed)
{
    UndoExecutionResult res;
    if( !_skip_preflight ) {
        res.conflicts = CheckUndoConflicts();
        if( !res.conflicts.empty() )
            return res;
    }
    auto *const native = dynamic_cast<nc::vfs::NativeHost *>(m_Host.get());
    if( !native ) {
        res.error_message = LocalizedString(@"Filesystem is read-only or disconnected");
        return res;
    }

    for( size_t i = m_CreatedDirs.size(); i-- > 0; ) {
        const auto rc = m_Snapshots[i].is_dir && m_Snapshots[i].Matches(*m_Host, m_CreatedDirs[i])
                            ? m_Host->RemoveDirectory(m_CreatedDirs[i])
                            : std::expected<void, nc::Error>{std::unexpected(nc::Error{nc::Error::POSIX, ESTALE})};
        if( rc )
            continue;
        res.error_message = rc.error().LocalizedFailureReason();
        // Roll back: recreate the deeper folders that were already removed.
        for( size_t j = i + 1; j < m_CreatedDirs.size(); ++j ) {
            if( !m_Snapshots[j - 1].is_dir || !m_Snapshots[j - 1].Matches(*m_Host, m_CreatedDirs[j - 1]) ) {
                res.inconsistent = true;
                break;
            }
            const auto created = native->CreateDirectoryWithStat(m_CreatedDirs[j], m_Snapshots[j].mode & 0777);
            if( !created ) {
                res.inconsistent = true;
                break;
            }
            const auto snapshot = FileSnapshot::FromStat(*created);
            if( !snapshot.is_dir || !snapshot.Matches(*m_Host, m_CreatedDirs[j]) ) {
                res.inconsistent = true;
                break;
            }
            m_Snapshots[j] = snapshot;
        }
        return res;
    }
    res.success = true;
    return res;
}

UndoExecutionResult NewFolderUndoCommand::ExecuteRedo(bool _skip_preflight,
                                                      [[maybe_unused]] std::span<const UndoConflict> _confirmed)
{
    UndoExecutionResult res;
    if( !_skip_preflight ) {
        res.conflicts = CheckRedoConflicts();
        if( !res.conflicts.empty() )
            return res;
    }
    auto *const native = dynamic_cast<nc::vfs::NativeHost *>(m_Host.get());
    if( !native ) {
        res.error_message = LocalizedString(@"Filesystem is read-only or disconnected");
        return res;
    }

    std::vector<FileSnapshot> created;
    created.reserve(m_CreatedDirs.size());
    for( size_t i = 0; i < m_CreatedDirs.size(); ++i ) {
        const auto &dir = m_CreatedDirs[i];
        if( i > 0 && !created.back().Matches(*m_Host, m_CreatedDirs[i - 1]) ) {
            res.error_message = LocalizedString(@"Folder identity has changed");
        }
        else if( EntryExists(*m_Host, dir) ) {
            res.error_message = LocalizedString(@"Destination already exists");
        }
        else if( const auto rc = native->CreateDirectoryWithStat(dir, m_Snapshots[i].mode & 0777) ) {
            created.push_back(FileSnapshot::FromStat(*rc));
            if( created.back().is_dir && created.back().Matches(*m_Host, dir) )
                continue;
            res.error_message = LocalizedString(@"The new folder could not be verified");
            res.inconsistent = true;
        }
        else {
            res.error_message = rc.error().LocalizedFailureReason();
        }
        // Roll back: remove the folders created by this attempt, deepest first.
        for( size_t j = created.size(); j-- > 0; )
            if( !created[j].is_dir || !created[j].Matches(*m_Host, m_CreatedDirs[j]) ||
                !m_Host->RemoveDirectory(m_CreatedDirs[j]) )
                res.inconsistent = true;
        return res;
    }
    m_Snapshots = std::move(created);
    res.success = true;
    return res;
}

std::vector<std::string> NewFolderUndoCommand::AffectedDirectories() const
{
    if( m_CreatedDirs.empty() )
        return {};
    return {ParentDirFromPath(m_CreatedDirs.front())};
}

} // namespace nc::panel::undo
