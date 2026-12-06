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
// -1 (or no value) follows the file type defaults; 0 Text, 1 Hex or 2 Preview opens every file in that mode.
inline constexpr auto ForcedViewerModeKey = "viewer.forceMode";

[[nodiscard]] FileTypeGroup ClassifyViewerFileType(std::string_view _path);
[[nodiscard]] int FileTypeDefaultMode(const config::Config &_config, FileTypeGroup _group);

// The mode that opens every file, if one is chosen. It overrides remembered choices and presets.
[[nodiscard]] std::optional<ViewMode> ForcedViewerMode(const config::Config &_config);

// The mode chosen by the file type alone, ignoring a forced mode.
// A remembered extension wins over the preset. In Automatic, use the saved mode for the
// individual file if available, or let the viewer distinguish text from binary bytes.
[[nodiscard]] std::optional<ViewMode>
FileTypeOnlyMode(const config::Config &_config, std::string_view _path, std::optional<ViewMode> _saved_file_mode);

// The forced mode if one is chosen, otherwise FileTypeOnlyMode.
[[nodiscard]] std::optional<ViewMode>
InitialFileTypeMode(const config::Config &_config, std::string_view _path, std::optional<ViewMode> _saved_file_mode);

// Does nothing while a forced mode is chosen, so turning it off restores the earlier choices.
void RememberFileTypeMode(config::Config &_config, std::string_view _path, ViewMode _mode);
void ClearRememberedFileTypeModes(config::Config &_config);

} // namespace nc::viewer
