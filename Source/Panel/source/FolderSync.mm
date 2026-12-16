// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
// Synchronize Folders follows the window of the same name in Nimble Commander-Fork by cfanmaoli.
#include <Panel/FolderSync.h>

namespace nc::panel::deep_compare {

SyncDecision DecideSync(Difference _difference, SyncMode _mode) noexcept
{
    switch( _mode ) {
        case SyncMode::LeftToRight:
            if( _difference == Difference::RightNewer )
                return {.action = SyncAction::CopyToRight, .policy = ExistingItemPolicy::Ask};
            if( CopiesToRight(_difference) )
                return {.action = SyncAction::CopyToRight, .policy = PolicyForCopy(_difference)};
            return {};
        case SyncMode::RightToLeft:
            if( _difference == Difference::LeftNewer )
                return {.action = SyncAction::CopyToLeft, .policy = ExistingItemPolicy::Ask};
            if( CopiesToLeft(_difference) )
                return {.action = SyncAction::CopyToLeft, .policy = PolicyForCopy(_difference)};
            return {};
        case SyncMode::BothWays:
            switch( SyncBothWays(_difference) ) {
                case SyncDirection::ToRight:
                    return {.action = SyncAction::CopyToRight, .policy = PolicyForCopy(_difference)};
                case SyncDirection::ToLeft:
                    return {.action = SyncAction::CopyToLeft, .policy = PolicyForCopy(_difference)};
                case SyncDirection::None:
                    return {};
            }
            return {};
    }
    return {};
}

bool OnlyOnTarget(Difference _difference, SyncMode _mode) noexcept
{
    return (_mode == SyncMode::LeftToRight && _difference == Difference::RightOnly) ||
           (_mode == SyncMode::RightToLeft && _difference == Difference::LeftOnly);
}

} // namespace nc::panel::deep_compare
