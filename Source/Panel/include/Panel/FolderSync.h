// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
// Synchronize Folders follows the window of the same name in Nimble Commander-Fork by cfanmaoli.
#pragma once

#include <Panel/DeepFolderComparison.h>
#include <cstdint>

namespace nc::panel::deep_compare {

// Which way Synchronize Folders makes the two trees alike.
enum class SyncMode : uint8_t {
    LeftToRight, // the right becomes like the left
    RightToLeft, // the left becomes like the right
    BothWays     // missing items are copied to the other side and the newer file wins
};

// What Synchronize Folders does with an item. It only copies: nothing is ever deleted.
enum class SyncAction : uint8_t {
    None,
    CopyToRight,
    CopyToLeft
};

struct SyncDecision {
    SyncAction action = SyncAction::None;
    // How the copy treats the item if something already exists at the destination when it runs.
    ExistingItemPolicy policy = ExistingItemPolicy::Skip;
    bool operator==(const SyncDecision &) const = default;
};

// What Synchronize Folders plans for an item the comparison classified as _difference:
// - one way, every item that is missing on the target or differs from the source goes to the target. An item
//   missing on the target is copied only while it is still missing, a newer source file replaces an older one,
//   and a target file that is newer than the source or otherwise differs is replaced only after asking;
// - both ways, missing items and newer files go to the other side, by the same rules as "Sync Both Ways", and
//   files that differ without a newer side are left alone.
// Items only on the target, items of different kinds, name clashes, unreadable items and identical items are left
// alone. The caller must still check that an item can be copied at all (special files and pairs whose names differ
// only in case or Unicode form can't).
SyncDecision DecideSync(Difference _difference, SyncMode _mode) noexcept;

// Whether an item exists only on the side that _mode copies to, which Synchronize Folders keeps.
bool OnlyOnTarget(Difference _difference, SyncMode _mode) noexcept;

} // namespace nc::panel::deep_compare
