// Copyright (C) 2017-2026 Michael Kazakov. Subject to GNU General Public License version 3.
#pragma once

#include "DefaultAction.h"
#include <VFS/VFS.h>
#include <cstdint>
#include <filesystem>
#include <functional>
#include <optional>

namespace nc::panel::actions {

enum class QuarantineStatus : std::uint8_t {
    Absent,
    Present,
    Unknown
};

[[nodiscard]] QuarantineStatus ReadQuarantineStatus(const std::filesystem::path &_path) noexcept;

struct PreparedTerminalExecution {
    VFSListingItem item;
    std::string command;
    QuarantineStatus quarantine;
    std::function<bool()> isCurrent;
};

struct ExecuteInTerminal final : PanelAction {
    [[nodiscard]] static bool CanExecute(const VFSListingItem &_item);
    [[nodiscard]] static std::optional<PreparedTerminalExecution> Prepare(const VFSListingItem &_item);
    static void PerformPrepared(const PreparedTerminalExecution &_execution, PanelController *_target);
    static void PerformForItem(const VFSListingItem &_item, PanelController *_target);

    [[nodiscard]] bool Predicate(PanelController *_target) const override;
    [[nodiscard]] bool ValidateMenuItem(PanelController *_target, NSMenuItem *_item) const override;
    void Perform(PanelController *_target, id _sender) const override;
};

} // namespace nc::panel::actions
