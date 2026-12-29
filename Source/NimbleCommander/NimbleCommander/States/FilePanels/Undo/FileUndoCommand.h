// Copyright (C) 2026 Michael Kazakov. Subject to GNU General Public License version 3.
#pragma once

#include <VFS/VFS.h>
#include <chrono>
#include <cstdint>
#include <memory>
#include <span>
#include <string>
#include <vector>

namespace nc::panel::undo {

enum class UndoActionKind : uint8_t {
    Move = 0,
    Copy = 1,
    Rename = 2,
    Trash = 3,
    Duplicate = 4,
    BatchRename = 5,
    NewFolder = 6
};

struct FileSnapshot {
    uint64_t size = 0;
    timespec mtime = {};
    uint64_t inode = 0;
    int32_t dev = 0;
    uint16_t mode = 0;
    bool has_identity = false;
    bool is_dir = false;
    bool valid = false;

    static FileSnapshot FromStat(const VFSStat &_stat);
    static FileSnapshot Capture(VFSHost &_host, const std::string &_path);
    [[nodiscard]] bool MatchesIdentity(const FileSnapshot &_other) const;
    [[nodiscard]] bool Matches(VFSHost &_host, const std::string &_path, bool _allow_modified = false) const;
};

struct UndoConflict {
    std::string path;
    std::string reason;
    bool fatal = false;      // true when recovery is impossible (e.g. missing file or overwritten original)
    FileSnapshot observed{}; // The changed version presented for confirmation, when one is available.
};

struct UndoExecutionResult {
    bool success = false;
    std::vector<UndoConflict> conflicts;
    std::string error_message;
    // Set when execution failed midway and the already-processed items could not be rolled back.
    bool inconsistent = false;
};

class FileUndoCommand
{
public:
    FileUndoCommand(UndoActionKind _kind, std::vector<std::string> _display_names);
    virtual ~FileUndoCommand() = default;

    [[nodiscard]] UndoActionKind Kind() const noexcept { return m_Kind; }
    [[nodiscard]] std::chrono::system_clock::time_point Timestamp() const noexcept { return m_Timestamp; }
    [[nodiscard]] const std::vector<std::string> &DisplayNames() const noexcept { return m_DisplayNames; }

    // Localized human-readable descriptions (e.g. "Move \"report.pdf\"", "Undo Move of \"report.pdf\"").
    [[nodiscard]] std::string SummaryTitle() const;
    [[nodiscard]] std::string UndoMenuTitle() const;
    [[nodiscard]] std::string RedoMenuTitle() const;

    // Pre-flight conflict detection (safe to run on a background thread).
    [[nodiscard]] virtual std::vector<UndoConflict> CheckUndoConflicts() const = 0;
    [[nodiscard]] virtual std::vector<UndoConflict> CheckRedoConflicts() const = 0;

    // Executes the inverse (Undo) or forward (Redo) filesystem operation (safe to run on a background thread).
    virtual UndoExecutionResult ExecuteUndo(bool _skip_preflight, std::span<const UndoConflict> _confirmed = {}) = 0;
    virtual UndoExecutionResult ExecuteRedo(bool _skip_preflight, std::span<const UndoConflict> _confirmed = {}) = 0;

    // Returns directories affected by this command so panels can refresh.
    [[nodiscard]] virtual std::vector<std::string> AffectedDirectories() const = 0;

protected:
    UndoActionKind m_Kind;
    std::chrono::system_clock::time_point m_Timestamp;
    std::vector<std::string> m_DisplayNames;
};

// Handles Move, Inline Rename, and Batch Rename.
class MoveOrRenameUndoCommand final : public FileUndoCommand
{
public:
    struct Entry {
        VFSHostPtr src_host;
        std::string src_path;
        VFSHostPtr dst_host;
        std::string dst_path;
        FileSnapshot dst_snapshot;
        FileSnapshot src_snapshot; // updated after Undo for Redo conflict checks
        bool was_overwritten = false;
    };

    MoveOrRenameUndoCommand(UndoActionKind _kind, std::vector<Entry> _entries);

    [[nodiscard]] std::vector<UndoConflict> CheckUndoConflicts() const override;
    [[nodiscard]] std::vector<UndoConflict> CheckRedoConflicts() const override;
    UndoExecutionResult ExecuteUndo(bool _skip_preflight, std::span<const UndoConflict> _confirmed = {}) override;
    UndoExecutionResult ExecuteRedo(bool _skip_preflight, std::span<const UndoConflict> _confirmed = {}) override;
    [[nodiscard]] std::vector<std::string> AffectedDirectories() const override;

private:
    static std::vector<std::string> ExtractDisplayNames(const std::vector<Entry> &_entries);
    std::vector<Entry> m_Entries;
};

// Handles Copy and Duplicate.
class CopyOrDuplicateUndoCommand final : public FileUndoCommand
{
public:
    struct Entry {
        VFSHostPtr src_host;
        std::string src_path;
        VFSHostPtr dst_host;
        std::string dst_path;
        std::string trashed_path_for_redo; // populated when Undo moves dst to Trash on NativeFS
        FileSnapshot dst_snapshot;
        FileSnapshot trash_snapshot;
        bool is_dir = false;
        bool was_overwritten = false;
    };

    CopyOrDuplicateUndoCommand(UndoActionKind _kind, std::vector<Entry> _entries);

    [[nodiscard]] std::vector<UndoConflict> CheckUndoConflicts() const override;
    [[nodiscard]] std::vector<UndoConflict> CheckRedoConflicts() const override;
    UndoExecutionResult ExecuteUndo(bool _skip_preflight, std::span<const UndoConflict> _confirmed = {}) override;
    UndoExecutionResult ExecuteRedo(bool _skip_preflight, std::span<const UndoConflict> _confirmed = {}) override;
    [[nodiscard]] std::vector<std::string> AffectedDirectories() const override;

private:
    static std::vector<std::string> ExtractDisplayNames(const std::vector<Entry> &_entries);
    std::vector<Entry> m_Entries;
};

// Handles Trash (Move to Trash -> Put Back).
class TrashUndoCommand final : public FileUndoCommand
{
public:
    struct Entry {
        VFSHostPtr host;
        std::string orig_path;
        std::string trashed_path;
        FileSnapshot snapshot;
    };

    explicit TrashUndoCommand(std::vector<Entry> _entries);

    [[nodiscard]] std::vector<UndoConflict> CheckUndoConflicts() const override;
    [[nodiscard]] std::vector<UndoConflict> CheckRedoConflicts() const override;
    UndoExecutionResult ExecuteUndo(bool _skip_preflight, std::span<const UndoConflict> _confirmed = {}) override;
    UndoExecutionResult ExecuteRedo(bool _skip_preflight, std::span<const UndoConflict> _confirmed = {}) override;
    [[nodiscard]] std::vector<std::string> AffectedDirectories() const override;

private:
    static std::vector<std::string> ExtractDisplayNames(const std::vector<Entry> &_entries);
    std::vector<Entry> m_Entries;
};

// Handles New Folder (including nested chains like "a/b/c").
class NewFolderUndoCommand final : public FileUndoCommand
{
public:
    NewFolderUndoCommand(VFSHostPtr _host,
                         std::vector<std::string> _created_dirs,
                         std::vector<FileSnapshot> _snapshots = {});

    [[nodiscard]] std::vector<UndoConflict> CheckUndoConflicts() const override;
    [[nodiscard]] std::vector<UndoConflict> CheckRedoConflicts() const override;
    UndoExecutionResult ExecuteUndo(bool _skip_preflight, std::span<const UndoConflict> _confirmed = {}) override;
    UndoExecutionResult ExecuteRedo(bool _skip_preflight, std::span<const UndoConflict> _confirmed = {}) override;
    [[nodiscard]] std::vector<std::string> AffectedDirectories() const override;

private:
    static std::vector<std::string> ExtractDisplayNames(const std::vector<std::string> &_dirs);
    VFSHostPtr m_Host;
    std::vector<std::string> m_CreatedDirs;
    std::vector<FileSnapshot> m_Snapshots; // shallowest to deepest
};

} // namespace nc::panel::undo
