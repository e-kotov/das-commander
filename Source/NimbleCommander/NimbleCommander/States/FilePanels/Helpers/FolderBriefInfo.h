// Copyright (C) 2026 Nimble Commander-Fork contributors. Subject to GNU General Public License version 3.
#pragma once

#include <VFS/VFS.h>
#include <expected>
#include <string>
#include <vector>

namespace nc::panel {

struct FolderDirectContents {
    struct PreviewItem {
        std::string name;
        bool is_dir = false;
        bool is_symlink = false;
    };

    size_t folder_count = 0;
    size_t file_count = 0;
    std::vector<PreviewItem> preview_items;
};

[[nodiscard]] bool ShouldShowFolderBriefInfo(const VFSListingItem &_item);
[[nodiscard]] std::string FormatPosixPermissions(mode_t _mode);
[[nodiscard]] std::expected<FolderDirectContents, Error>
CollectFolderDirectContents(VFSHost &_host,
                            std::string_view _path,
                            bool _show_hidden,
                            size_t _max_preview,
                            const VFSCancelChecker &_cancel = {});

} // namespace nc::panel
