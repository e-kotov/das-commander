// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#pragma once

#include "Modes.h"
#include <array>
#include <optional>
#include <string_view>

namespace nc::config {
class Config;
}

namespace nc::viewer {

enum class FileTypeGroup : uint8_t {
    Text,
    PDFAndImage,
    DocumentAndMedia,
    Other
};
struct FileTypePreset {
    std::string_view key;
    int default_mode;
};

inline constexpr int AutomaticFileTypeMode = -1;
inline constexpr std::array FileTypePresets{
    FileTypePreset{.key = "viewer.typeDefaults.text", .default_mode = static_cast<int>(ViewMode::Text)},
    FileTypePreset{.key = "viewer.typeDefaults.pdfAndImage", .default_mode = static_cast<int>(ViewMode::Preview)},
    FileTypePreset{.key = "viewer.typeDefaults.documentAndMedia", .default_mode = static_cast<int>(ViewMode::Preview)},
    FileTypePreset{.key = "viewer.typeDefaults.other", .default_mode = AutomaticFileTypeMode},
};
inline constexpr auto RememberFileTypeModesKey = "viewer.rememberTypeModes";

[[nodiscard]] FileTypeGroup ClassifyViewerFileType(std::string_view _path);
[[nodiscard]] int FileTypeDefaultMode(const config::Config &_config, FileTypeGroup _group);

// A remembered extension wins over the preset. In Automatic, use the saved mode for the
// individual file if available, or let the viewer distinguish text from binary bytes.
[[nodiscard]] std::optional<ViewMode>
InitialFileTypeMode(const config::Config &_config, std::string_view _path, std::optional<ViewMode> _saved_file_mode);

void RememberFileTypeMode(config::Config &_config, std::string_view _path, ViewMode _mode);
void ClearRememberedFileTypeModes(config::Config &_config);

} // namespace nc::viewer
