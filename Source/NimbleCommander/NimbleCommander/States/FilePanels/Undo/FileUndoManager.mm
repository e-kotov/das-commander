// Copyright (C) 2026 Michael Kazakov. Subject to GNU General Public License version 3.
#include "FileUndoManager.h"
#include <Base/dispatch_cpp.h>
#include <Cocoa/Cocoa.h>
#include <Operations/BatchRenaming.h>
#include <Operations/Copying.h>
#include <Operations/Deletion.h>
#include <Operations/DirectoryCreation.h>
#include <Utility/StringExtras.h>
#include <algorithm>
#include <unistd.h>

namespace nc::panel::undo {

namespace {

std::string ParentDirectory(const std::string &_path)
{
    if( _path.empty() )
        return {};
    std::string trimmed = _path;
    while( trimmed.size() > 1 && trimmed.back() == '/' )
        trimmed.pop_back();
    const auto slash = trimmed.rfind('/');
    if( slash == std::string::npos )
        return {};
    return trimmed.substr(0, slash + 1);
}

bool CanRenameWithoutHelper(const std::string &_from_parent, const std::string &_to_parent)
{
    return ::access(_from_parent.c_str(), W_OK | X_OK) == 0 && ::access(_to_parent.c_str(), W_OK | X_OK) == 0;
}

std::shared_ptr<FileUndoCommand> BuildCommandFromOperation(const std::shared_ptr<nc::ops::Operation> &_op,
                                                           std::optional<UndoActionKind> _kind_override)
{
    if( !_op )
        return nullptr;

    if( const auto copying = std::dynamic_pointer_cast<nc::ops::Copying>(_op) ) {
        const auto completed = copying->CompletedEntries();
        if( completed.empty() )
            return nullptr;

        if( copying->Options().docopy ) {
            const UndoActionKind kind = _kind_override.value_or(UndoActionKind::Copy);
            std::vector<CopyOrDuplicateUndoCommand::Entry> entries;
            entries.reserve(completed.size());
            for( const auto &c : completed ) {
                if( !c.source_host || !c.source_host->IsNativeFS() || !c.destination_host ||
                    !c.destination_host->IsNativeFS() || c.was_overwritten )
                    return nullptr;
                CopyOrDuplicateUndoCommand::Entry e;
                e.src_host = c.source_host;
                e.src_path = c.source_path;
                e.dst_host = c.destination_host;
                e.dst_path = c.destination_path;
                e.is_dir = c.is_dir;
                e.was_overwritten = c.was_overwritten;
                e.dst_snapshot = FileSnapshot::FromStat(c.destination_stat);
                if( !e.dst_snapshot.Matches(*e.dst_host, e.dst_path) )
                    return nullptr;
                entries.push_back(std::move(e));
            }
            return std::make_shared<CopyOrDuplicateUndoCommand>(kind, std::move(entries));
        }
        else {
            const bool is_same_dir_single_rename =
                completed.size() == 1 && completed.front().source_host == completed.front().destination_host &&
                ParentDirectory(completed.front().source_path) == ParentDirectory(completed.front().destination_path);
            const UndoActionKind kind =
                _kind_override.value_or(is_same_dir_single_rename ? UndoActionKind::Rename : UndoActionKind::Move);

            std::vector<MoveOrRenameUndoCommand::Entry> entries;
            entries.reserve(completed.size());
            for( const auto &c : completed ) {
                if( !c.source_host || !c.source_host->IsNativeFS() || !c.destination_host ||
                    !c.destination_host->IsNativeFS() || c.was_overwritten )
                    return nullptr;
                const auto source_parent_path = ParentDirectory(c.source_path);
                const auto destination_parent_path = ParentDirectory(c.destination_path);
                if( !CanRenameWithoutHelper(source_parent_path, destination_parent_path) )
                    return nullptr;
                const auto source_parent = c.source_host->Stat(source_parent_path, 0);
                const auto destination_parent = c.destination_host->Stat(destination_parent_path, 0);
                if( !source_parent || !destination_parent || !source_parent->meaning.dev ||
                    !destination_parent->meaning.dev || source_parent->dev != destination_parent->dev )
                    return nullptr;
                MoveOrRenameUndoCommand::Entry e;
                e.src_host = c.source_host;
                e.src_path = c.source_path;
                e.dst_host = c.destination_host;
                e.dst_path = c.destination_path;
                e.was_overwritten = c.was_overwritten;
                e.dst_snapshot = FileSnapshot::FromStat(c.destination_stat);
                if( !e.dst_snapshot.Matches(*e.dst_host, e.dst_path) )
                    return nullptr;
                entries.push_back(std::move(e));
            }
            return std::make_shared<MoveOrRenameUndoCommand>(kind, std::move(entries));
        }
    }

    if( const auto deletion = std::dynamic_pointer_cast<nc::ops::Deletion>(_op) ) {
        const auto trashed = deletion->TrashedItems();
        if( trashed.empty() )
            return nullptr;
        std::vector<TrashUndoCommand::Entry> entries;
        entries.reserve(trashed.size());
        for( const auto &t : trashed ) {
            TrashUndoCommand::Entry e;
            e.host = t.host;
            e.orig_path = t.orig_path;
            e.trashed_path = t.trashed_path;
            e.snapshot = FileSnapshot::FromStat(t.original_stat);
            if( !e.host || !e.host->IsNativeFS() ||
                !CanRenameWithoutHelper(ParentDirectory(e.orig_path), ParentDirectory(e.trashed_path)) ||
                !e.snapshot.Matches(*e.host, e.trashed_path) )
                return nullptr;
            entries.push_back(std::move(e));
        }
        return std::make_shared<TrashUndoCommand>(std::move(entries));
    }

    if( const auto batch = std::dynamic_pointer_cast<nc::ops::BatchRenaming>(_op) ) {
        const auto completed = batch->CompletedRenames();
        const auto host = batch->Host();
        if( completed.empty() || !host || !host->IsNativeFS() )
            return nullptr;
        std::vector<MoveOrRenameUndoCommand::Entry> entries;
        entries.reserve(completed.size());
        for( const auto &r : completed ) {
            if( !CanRenameWithoutHelper(ParentDirectory(r.src_path), ParentDirectory(r.dst_path)) )
                return nullptr;
            MoveOrRenameUndoCommand::Entry e;
            e.src_host = host;
            e.src_path = r.src_path;
            e.dst_host = host;
            e.dst_path = r.dst_path;
            e.dst_snapshot = FileSnapshot::FromStat(r.original_stat);
            if( !e.dst_snapshot.Matches(*host, r.dst_path) )
                return nullptr;
            entries.push_back(std::move(e));
        }
        return std::make_shared<MoveOrRenameUndoCommand>(UndoActionKind::BatchRename, std::move(entries));
    }

    if( const auto mkdir = std::dynamic_pointer_cast<nc::ops::DirectoryCreation>(_op) ) {
        const auto created = mkdir->CreatedDirectories();
        const auto host = mkdir->Host();
        if( created.empty() || !host || !host->IsNativeFS() )
            return nullptr;
        std::vector<std::string> paths;
        std::vector<FileSnapshot> snapshots;
        paths.reserve(created.size());
        snapshots.reserve(created.size());
        for( const auto &[path, stat] : created ) {
            auto snapshot = FileSnapshot::FromStat(stat);
            if( !snapshot.is_dir || !snapshot.Matches(*host, path) )
                return nullptr;
            paths.push_back(path);
            snapshots.push_back(snapshot);
        }
        return std::make_shared<NewFolderUndoCommand>(host, std::move(paths), std::move(snapshots));
    }

    return nullptr;
}

bool ShowConflictAlert(bool _is_undo,
                       const std::string &_summary,
                       const std::vector<UndoConflict> &_conflicts,
                       bool _has_fatal)
{
    NSAlert *const alert = [[NSAlert alloc] init];
    alert.alertStyle = _has_fatal ? NSAlertStyleCritical : NSAlertStyleWarning;
    alert.messageText =
        _is_undo ? NSLocalizedString(@"Undo Conflict Detected", "Alert title when Undo encounters conflicts")
                 : NSLocalizedString(@"Redo Conflict Detected", "Alert title when Redo encounters conflicts");

    alert.informativeText = [NSString stringWithUTF8StdStringFallback:_summary];
    NSMutableString *const details = [NSMutableString string];
    for( const auto &conflict : _conflicts )
        [details appendFormat:@"• %@ — %@\n",
                              [NSString stringWithUTF8StdStringFallback:conflict.path],
                              [NSString stringWithUTF8StdStringFallback:conflict.reason]];
    const NSRect frame = NSMakeRect(0., 0., 420., 160.);
    NSScrollView *const scroll = [[NSScrollView alloc] initWithFrame:frame];
    scroll.hasVerticalScroller = YES;
    scroll.autohidesScrollers = YES;
    scroll.borderType = NSBezelBorder;
    NSTextView *const list = [[NSTextView alloc] initWithFrame:NSMakeRect(0., 0., scroll.contentSize.width, 160.)];
    list.editable = NO;
    list.verticallyResizable = YES;
    list.maxSize = NSMakeSize(CGFLOAT_MAX, CGFLOAT_MAX);
    list.autoresizingMask = NSViewWidthSizable;
    list.textContainer.widthTracksTextView = YES;
    list.string = details;
    scroll.documentView = list;
    alert.accessoryView = scroll;

    if( _has_fatal ) {
        [alert addButtonWithTitle:NSLocalizedString(@"OK", "OK button")];
    }
    else {
        [alert addButtonWithTitle:NSLocalizedString(@"Cancel", "Cancel button")];
        [alert addButtonWithTitle:NSLocalizedString(@"Continue Anyway", "Force undo/redo despite conflict")];
    }

    const NSModalResponse resp = [alert runModal];
    return !_has_fatal && resp == NSAlertSecondButtonReturn;
}

} // namespace

FileUndoManager::FileUndoManager(size_t _max_history)
    : m_MaxHistory(std::max<size_t>(1, _max_history)), m_Alive(std::make_shared<std::atomic<bool>>(true))
{
}

FileUndoManager::~FileUndoManager()
{
    m_Alive->store(false, std::memory_order_release);
}

FileUndoManager &FileUndoManager::Shared()
{
    [[clang::no_destroy]] static FileUndoManager instance(kMaxHistory);
    return instance;
}

void FileUndoManager::NotifyObserversAsync()
{
    auto alive = m_Alive;
    dispatch_to_main_queue([this, alive = std::move(alive)] {
        if( !alive->load(std::memory_order_acquire) )
            return;
        FireObservers();
    });
}

void FileUndoManager::AttachToOperation(const std::shared_ptr<nc::ops::Operation> &_op,
                                        std::optional<UndoActionKind> _kind_override)
{
    if( !_op )
        return;

    const bool supported = std::dynamic_pointer_cast<nc::ops::Copying>(_op) != nullptr ||
                           std::dynamic_pointer_cast<nc::ops::Deletion>(_op) != nullptr ||
                           std::dynamic_pointer_cast<nc::ops::BatchRenaming>(_op) != nullptr ||
                           std::dynamic_pointer_cast<nc::ops::DirectoryCreation>(_op) != nullptr;
    if( !supported )
        return;

    const nc::ops::Operation *const raw_ptr = _op.get();
    {
        const std::lock_guard lock{m_Mutex};
        if( !m_AttachedOps.insert(raw_ptr).second )
            return; // already attached (e.g. explicitly tagged as Duplicate)
    }

    auto alive = m_Alive;
    // Ensures raw_ptr is always removed from m_AttachedOps even if _op is destroyed without finishing.
    std::shared_ptr<void> detach_guard(nullptr, [this, alive, raw_ptr](void *) {
        if( !alive->load(std::memory_order_acquire) )
            return;
        const std::lock_guard lock{m_Mutex};
        m_AttachedOps.erase(raw_ptr);
    });

    std::weak_ptr<nc::ops::Operation> weak_op = _op;
    _op->ObserveUnticketed(
        nc::ops::Operation::NotifyAboutFinish,
        [this, alive = std::move(alive), weak_op, raw_ptr, _kind_override, guard = std::move(detach_guard)] {
            (void)guard;
            if( !alive->load(std::memory_order_acquire) )
                return;
            {
                const std::lock_guard lock{m_Mutex};
                m_AttachedOps.erase(raw_ptr);
            }
            const auto strong_op = weak_op.lock();
            if( !strong_op || strong_op->State() != nc::ops::OperationState::Completed )
                return;
            if( auto cmd = BuildCommandFromOperation(strong_op, _kind_override) ) {
                PushCommand(std::move(cmd));
            }
        });
}

void FileUndoManager::PushCommand(std::shared_ptr<FileUndoCommand> _cmd)
{
    if( !_cmd )
        return;
    {
        const std::lock_guard lock{m_Mutex};
        m_RedoStack.clear();
        m_UndoStack.push_back(std::move(_cmd));
        while( m_UndoStack.size() > m_MaxHistory )
            m_UndoStack.pop_front();
    }
    NotifyObserversAsync();
}

bool FileUndoManager::CanUndo() const noexcept
{
    const std::lock_guard lock{m_Mutex};
    return !m_UndoStack.empty();
}

bool FileUndoManager::CanRedo() const noexcept
{
    const std::lock_guard lock{m_Mutex};
    return !m_RedoStack.empty();
}

bool FileUndoManager::IsBusy() const noexcept
{
    return m_IsBusy.load(std::memory_order_acquire);
}

size_t FileUndoManager::UndoCount() const noexcept
{
    const std::lock_guard lock{m_Mutex};
    return m_UndoStack.size();
}

size_t FileUndoManager::RedoCount() const noexcept
{
    const std::lock_guard lock{m_Mutex};
    return m_RedoStack.size();
}

std::string FileUndoManager::UndoMenuTitle() const
{
    const std::lock_guard lock{m_Mutex};
    if( m_UndoStack.empty() )
        return NSLocalizedString(@"Undo", "Default Edit menu Undo title").UTF8String;
    return m_UndoStack.back()->UndoMenuTitle();
}

std::string FileUndoManager::RedoMenuTitle() const
{
    const std::lock_guard lock{m_Mutex};
    if( m_RedoStack.empty() )
        return NSLocalizedString(@"Redo", "Default Edit menu Redo title").UTF8String;
    return m_RedoStack.back()->RedoMenuTitle();
}

std::vector<UndoHistoryItemView> FileUndoManager::HistorySnapshot() const
{
    const std::lock_guard lock{m_Mutex};
    std::vector<UndoHistoryItemView> out;
    out.reserve(m_RedoStack.size() + m_UndoStack.size());

    // Redo items (oldest redo -> next redo) shown at top as "Redoable"
    for( const auto &cmd : m_RedoStack ) {
        out.push_back(UndoHistoryItemView{
            .kind = cmd->Kind(),
            .summary = cmd->SummaryTitle(),
            .display_names = cmd->DisplayNames(),
            .timestamp = cmd->Timestamp(),
            .is_redo = true,
        });
    }
    // Undo items (most recent undoable first)
    for( auto it = m_UndoStack.rbegin(); it != m_UndoStack.rend(); ++it ) {
        const auto &cmd = *it;
        out.push_back(UndoHistoryItemView{
            .kind = cmd->Kind(),
            .summary = cmd->SummaryTitle(),
            .display_names = cmd->DisplayNames(),
            .timestamp = cmd->Timestamp(),
            .is_redo = false,
        });
    }
    return out;
}

void FileUndoManager::PerformUndo(NSWindow *_host_window)
{
    ExecuteInteractive(true, _host_window);
}

void FileUndoManager::PerformRedo(NSWindow *_host_window)
{
    ExecuteInteractive(false, _host_window);
}

void FileUndoManager::ExecuteInteractive(bool _is_undo, [[maybe_unused]] NSWindow *_host_window)
{
    std::shared_ptr<FileUndoCommand> cmd;
    {
        const std::lock_guard lock{m_Mutex};
        auto &stack = _is_undo ? m_UndoStack : m_RedoStack;
        if( stack.empty() ) {
            PlayUnavailableSound();
            return;
        }
        cmd = stack.back();
    }

    bool expected = false;
    if( !m_IsBusy.compare_exchange_strong(expected, true, std::memory_order_acq_rel) ) {
        PlayUnavailableSound();
        return;
    }
    NotifyObserversAsync();

    auto alive = m_Alive;
    dispatch_to_background([this, alive, _is_undo, cmd] {
        if( !alive->load(std::memory_order_acquire) )
            return;
        const auto conflicts = _is_undo ? cmd->CheckUndoConflicts() : cmd->CheckRedoConflicts();
        if( !conflicts.empty() ) {
            const bool has_fatal = std::ranges::any_of(conflicts, [](const UndoConflict &_c) { return _c.fatal; });
            dispatch_to_main_queue([this, alive, _is_undo, cmd, conflicts, has_fatal] {
                if( !alive->load(std::memory_order_acquire) )
                    return;
                PlayUnavailableSound();
                const bool proceed = ShowConflictAlert(_is_undo, cmd->SummaryTitle(), conflicts, has_fatal);
                if( !proceed ) {
                    m_IsBusy.store(false, std::memory_order_release);
                    FireObservers();
                    return;
                }
                dispatch_to_background([this, alive, _is_undo, cmd, conflicts] {
                    if( !alive->load(std::memory_order_acquire) )
                        return;
                    const auto res = _is_undo ? cmd->ExecuteUndo(true, conflicts) : cmd->ExecuteRedo(true, conflicts);
                    dispatch_to_main_queue([this, alive, _is_undo, cmd, res] {
                        if( !alive->load(std::memory_order_acquire) )
                            return;
                        FinishCommandExecution(_is_undo, cmd, res);
                    });
                });
            });
            return;
        }

        const auto res = _is_undo ? cmd->ExecuteUndo(false) : cmd->ExecuteRedo(false);
        dispatch_to_main_queue([this, alive, _is_undo, cmd, res] {
            if( !alive->load(std::memory_order_acquire) )
                return;
            FinishCommandExecution(_is_undo, cmd, res);
        });
    });
}

void FileUndoManager::FinishCommandExecution(bool _is_undo,
                                             const std::shared_ptr<FileUndoCommand> &_cmd,
                                             const UndoExecutionResult &_result)
{
    m_IsBusy.store(false, std::memory_order_release);

    if( !_result.success ) {
        PlayUnavailableSound();
        std::function<void(const std::vector<std::string> &)> refresh_cb;
        {
            const std::lock_guard lock{m_Mutex};
            refresh_cb = m_RefreshCallback;
        }
        if( _result.inconsistent ) {
            DropCommand(_cmd);
        }
        FireObservers();
        if( _result.inconsistent && refresh_cb )
            refresh_cb(_cmd->AffectedDirectories());

        if( !_result.error_message.empty() || _result.inconsistent ) {
            NSAlert *const alert = [[NSAlert alloc] init];
            alert.alertStyle = NSAlertStyleWarning;
            alert.messageText = _is_undo ? NSLocalizedString(@"Undo Failed", "Alert title when Undo fails")
                                         : NSLocalizedString(@"Redo Failed", "Alert title when Redo fails");
            NSString *info = [NSString stringWithUTF8StdStringFallback:_result.error_message];
            if( _result.inconsistent ) {
                NSString *const note = NSLocalizedString(
                    @"Some items could not be returned to their previous state, so this action was removed from the "
                    @"history.",
                    "Shown when Undo/Redo partially failed and could not be rolled back");
                info = info.length ? [NSString stringWithFormat:@"%@\n\n%@", info, note] : note;
            }
            alert.informativeText = info;
            [alert runModal];
        }
        return;
    }

    std::function<void(const std::vector<std::string> &)> refresh_cb;
    {
        const std::lock_guard lock{m_Mutex};
        auto &from = _is_undo ? m_UndoStack : m_RedoStack;
        auto &to = _is_undo ? m_RedoStack : m_UndoStack;
        if( !from.empty() && from.back() == _cmd ) {
            from.pop_back();
            to.push_back(_cmd);
            while( to.size() > m_MaxHistory )
                to.pop_front();
        }
        else {
            // A concurrent operation modified the stack while this command executed; ensure the
            // already-executed command does not stay behind in its old stack.
            std::erase(from, _cmd);
        }
        refresh_cb = m_RefreshCallback;
    }

    if( _is_undo )
        PlayUndoSound();
    else
        PlayRedoSound();

    FireObservers();
    if( refresh_cb )
        refresh_cb(_cmd->AffectedDirectories());
}

UndoExecutionResult FileUndoManager::ExecuteUndoSync(bool _force)
{
    std::shared_ptr<FileUndoCommand> cmd;
    {
        const std::lock_guard lock{m_Mutex};
        if( m_UndoStack.empty() )
            return UndoExecutionResult{.success = false, .error_message = "Nothing to undo"};
        cmd = m_UndoStack.back();
    }

    const auto conflicts = _force ? cmd->CheckUndoConflicts() : std::vector<UndoConflict>{};
    const auto res = cmd->ExecuteUndo(_force, conflicts);
    if( res.inconsistent )
        DropCommand(cmd);
    if( res.success ) {
        const std::lock_guard lock{m_Mutex};
        if( !m_UndoStack.empty() && m_UndoStack.back() == cmd ) {
            m_UndoStack.pop_back();
            m_RedoStack.push_back(cmd);
        }
    }
    return res;
}

UndoExecutionResult FileUndoManager::ExecuteRedoSync(bool _force)
{
    std::shared_ptr<FileUndoCommand> cmd;
    {
        const std::lock_guard lock{m_Mutex};
        if( m_RedoStack.empty() )
            return UndoExecutionResult{.success = false, .error_message = "Nothing to redo"};
        cmd = m_RedoStack.back();
    }

    const auto conflicts = _force ? cmd->CheckRedoConflicts() : std::vector<UndoConflict>{};
    const auto res = cmd->ExecuteRedo(_force, conflicts);
    if( res.inconsistent )
        DropCommand(cmd);
    if( res.success ) {
        const std::lock_guard lock{m_Mutex};
        if( !m_RedoStack.empty() && m_RedoStack.back() == cmd ) {
            m_RedoStack.pop_back();
            m_UndoStack.push_back(cmd);
        }
    }
    return res;
}

void FileUndoManager::DropCommand(const std::shared_ptr<FileUndoCommand> &_cmd)
{
    const std::lock_guard lock{m_Mutex};
    std::erase(m_UndoStack, _cmd);
    std::erase(m_RedoStack, _cmd);
}

void FileUndoManager::Clear()
{
    if( m_IsBusy.load(std::memory_order_acquire) )
        return;
    {
        const std::lock_guard lock{m_Mutex};
        m_UndoStack.clear();
        m_RedoStack.clear();
    }
    NotifyObserversAsync();
}

FileUndoManager::ObservationTicket FileUndoManager::ObserveChanges(std::function<void()> _callback)
{
    return AddObserver(std::move(_callback));
}

void FileUndoManager::SetRefreshCallback(std::function<void(const std::vector<std::string> &)> _cb)
{
    const std::lock_guard lock{m_Mutex};
    m_RefreshCallback = std::move(_cb);
}

void FileUndoManager::PlayUndoSound()
{
    dispatch_to_main_queue([] {
        if( NSSound *const snd = [NSSound soundNamed:@"Pop"] )
            [snd play];
    });
}

void FileUndoManager::PlayRedoSound()
{
    dispatch_to_main_queue([] {
        if( NSSound *const snd = [NSSound soundNamed:@"Glass"] )
            [snd play];
    });
}

void FileUndoManager::PlayUnavailableSound()
{
    dispatch_to_main_queue([] { NSBeep(); });
}

} // namespace nc::panel::undo
