// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#pragma once

#include "Modes.h"
#include <array>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

namespace nc::config {
class Config;
}

namespace nc::viewer {

enum class FileTypeGroup : uint8_t {
    Text,
    PDFAndImage,
    DocumentAndMedia,
    Table,
    Archive,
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
    FileTypePreset{.key = "viewer.typeDefaults.table", .default_mode = static_cast<int>(ViewMode::Table)},
    FileTypePreset{.key = "viewer.typeDefaults.archive", .default_mode = static_cast<int>(ViewMode::Archive)},
    FileTypePreset{.key = "viewer.typeDefaults.other", .default_mode = AutomaticFileTypeMode},
};
static_assert(FileTypePresets.size() == static_cast<size_t>(FileTypeGroup::Other) + 1);
inline constexpr auto RememberFileTypeModesKey = "viewer.rememberTypeModes";
// -1 (or no value) follows the file type defaults; 0 Text, 1 Hex or 2 Preview opens every file in that mode.
// Table is not a forced mode: it shows only table files.
inline constexpr auto ForcedViewerModeKey = "viewer.forceMode";

[[nodiscard]] FileTypeGroup ClassifyViewerFileType(std::string_view _path);

// True for files the Table mode can show: .csv, .tsv and .tab. Table is offered, cycled through and
// applied only for these files; a Table preference for any other file falls back as if it were unset.
[[nodiscard]] bool IsTableFile(std::string_view _path);
// True for recognized archive formats (excluding ZIP-based Office/book containers such as .docx/.epub).
[[nodiscard]] bool IsArchiveFile(std::string_view _path);
[[nodiscard]] int FileTypeDefaultMode(const config::Config &_config, FileTypeGroup _group);

// The mode that opens every file, if one is chosen. It overrides remembered choices and presets.
[[nodiscard]] std::optional<ViewMode> ForcedViewerMode(const config::Config &_config);

// The mode chosen by the file type alone, ignoring a forced mode.
// An extension rule wins over the preset. In Automatic, use the saved mode for the
// individual file if available, or let the viewer distinguish text from binary bytes.
[[nodiscard]] std::optional<ViewMode>
FileTypeOnlyMode(const config::Config &_config, std::string_view _path, std::optional<ViewMode> _saved_file_mode);

// The forced mode if one is chosen, otherwise FileTypeOnlyMode.
[[nodiscard]] std::optional<ViewMode>
InitialFileTypeMode(const config::Config &_config, std::string_view _path, std::optional<ViewMode> _saved_file_mode);

// Adds or updates the extension rule for the file's extension when the Viewer's mode is changed by
// hand, if remembering is on. Does nothing while a forced mode is chosen, so turning it off restores
// the earlier choices.
void RememberFileTypeMode(config::Config &_config, std::string_view _path, ViewMode _mode);

// The mode after _mode for Next Viewer Mode: Text, Hex, Preview, then Text again. Table files also
// cycle through Table after Preview, and archive files cycle through Archive after Preview.
[[nodiscard]] ViewMode NextViewMode(ViewMode _mode, std::string_view _path);

// The Viewer history is shared with older builds, which know Text, Hex and Preview only and show
// nothing for another mode. Its "mode" field therefore stores Text for Table and Archive, and those
// modes are kept in separate fields that older builds ignore.
inline constexpr auto HistoryTableModeKey = "tableMode";
inline constexpr auto HistoryArchiveModeKey = "archiveMode";
struct HistoryModeFields {
    int mode;
    bool table;
    bool archive;
};
[[nodiscard]] HistoryModeFields EncodeHistoryMode(ViewMode _mode) noexcept;
// _mode is the "mode" field, if present; _table and _archive the separate fields. Unknown values give Text.
[[nodiscard]] ViewMode DecodeHistoryMode(std::optional<int> _mode, bool _table, bool _archive = false) noexcept;

// Extension rules: a mode for every file with an extension, set in Settings or remembered from the
// Viewer. The key is a lowercase extension without the dot, or "@name" for extensionless text files
// known by name, such as "@makefile".
struct ExtensionMode {
    std::string key;
    ViewMode mode;
};
[[nodiscard]] std::vector<ExtensionMode> ExtensionModes(const config::Config &_config);
// "PDF", ".pdf" and "*.pdf" become "pdf". Returns an empty string for text that is not an extension.
[[nodiscard]] std::string NormalizedExtension(std::string_view _input);
// Sets the rule for a key, or removes it when _mode is empty.
void SetExtensionMode(config::Config &_config, std::string_view _key, std::optional<ViewMode> _mode);
void ClearRememberedFileTypeModes(config::Config &_config);
// Restores the file type presets, removes the forced mode and every extension rule.
void ResetViewerModeSettings(config::Config &_config);

} // namespace nc::viewer
