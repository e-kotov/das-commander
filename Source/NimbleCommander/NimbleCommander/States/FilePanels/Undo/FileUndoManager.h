// Copyright (C) 2026 Michael Kazakov. Subject to GNU General Public License version 3.
#pragma once

#include "FileUndoCommand.h"
#include <Base/Observable.h>
#include <Operations/Operation.h>
#include <atomic>
#include <deque>
#include <functional>
#include <memory>
#include <mutex>
#include <optional>
#include <string>
#include <unordered_set>
#include <vector>

#ifdef __OBJC__
@class NSWindow;
#else
using NSWindow = void;
#endif

namespace nc::panel::undo {

struct UndoHistoryItemView {
    UndoActionKind kind = UndoActionKind::Move;
    std::string summary;
    std::vector<std::string> display_names;
    std::chrono::system_clock::time_point timestamp;
    bool is_redo = false; // false = in Undo stack, true = in Redo stack
};

// App-wide (Finder-style) file operation Undo/Redo manager with 30-item history,
// conflict detection, and distinct system sound feedback.
class FileUndoManager : public base::ObservableBase
{
public:
    static constexpr size_t kMaxHistory = 30;

    explicit FileUndoManager(size_t _max_history = kMaxHistory);
    ~FileUndoManager();

    FileUndoManager(const FileUndoManager &) = delete;
    FileUndoManager &operator=(const FileUndoManager &) = delete;

    static FileUndoManager &Shared();

    // Attaches a completion observer to supported file operations (Copying, Deletion, BatchRenaming,
    // DirectoryCreation).
    void AttachToOperation(const std::shared_ptr<nc::ops::Operation> &_op,
                           std::optional<UndoActionKind> _kind_override = std::nullopt);

    // Pushes a prepared command onto the Undo stack (clears Redo stack, trims to max history).
    void PushCommand(std::shared_ptr<FileUndoCommand> _cmd);

    [[nodiscard]] bool CanUndo() const noexcept;
    [[nodiscard]] bool CanRedo() const noexcept;
    [[nodiscard]] bool IsBusy() const noexcept;
    [[nodiscard]] size_t UndoCount() const noexcept;
    [[nodiscard]] size_t RedoCount() const noexcept;

    [[nodiscard]] std::string UndoMenuTitle() const;
    [[nodiscard]] std::string RedoMenuTitle() const;

    // Returns combined history for the Undo History UI (newest undo item first, plus redo items).
    [[nodiscard]] std::vector<UndoHistoryItemView> HistorySnapshot() const;

    // Interactive async Undo/Redo (plays system sounds, shows conflict alerts on _host_window).
    void PerformUndo(NSWindow *_host_window = nil);
    void PerformRedo(NSWindow *_host_window = nil);

    // Synchronous Undo/Redo for unit testing (no UI alerts or sound side-effects).
    UndoExecutionResult ExecuteUndoSync(bool _force = false);
    UndoExecutionResult ExecuteRedoSync(bool _force = false);

    void Clear();

    using ObservationTicket = ObservableBase::ObservationTicket;
    ObservationTicket ObserveChanges(std::function<void()> _callback);

    // Optional hook invoked on main thread after Undo/Redo succeeds so open panels can refresh.
    void SetRefreshCallback(std::function<void(const std::vector<std::string> &)> _cb);

    static void PlayUndoSound();
    static void PlayRedoSound();
    static void PlayUnavailableSound();

private:
    void ExecuteInteractive(bool _is_undo, NSWindow *_host_window);
    void FinishCommandExecution(bool _is_undo,
                                const std::shared_ptr<FileUndoCommand> &_cmd,
                                const UndoExecutionResult &_result);
    void DropCommand(const std::shared_ptr<FileUndoCommand> &_cmd);
    void NotifyObserversAsync();

    size_t m_MaxHistory = kMaxHistory;
    mutable std::mutex m_Mutex;
    std::deque<std::shared_ptr<FileUndoCommand>> m_UndoStack; // back = most recent undoable
    std::deque<std::shared_ptr<FileUndoCommand>> m_RedoStack; // back = next redoable
    std::unordered_set<const nc::ops::Operation *> m_AttachedOps;
    std::atomic<bool> m_IsBusy{false};
    std::shared_ptr<std::atomic<bool>> m_Alive;
    std::function<void(const std::vector<std::string> &)> m_RefreshCallback;
};

} // namespace nc::panel::undo
