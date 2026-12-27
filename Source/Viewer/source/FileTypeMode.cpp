// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include <Viewer/FileTypeMode.h>
#include <Config/Config.h>
#include <Config/RapidJSON.h>
#include <Utility/PathManip.h>
#include <Utility/UTIImpl.h>
#include <algorithm>
#include <string>
#include <utility>

namespace nc::viewer {
namespace {

constexpr auto g_RememberedTypeModesKey = "viewer.rememberedTypeModes";

std::string ASCIILowercase(std::string_view _value)
{
    std::string result{_value};
    std::ranges::transform(result, result.begin(), [](char _ch) {
        return _ch >= 'A' && _ch <= 'Z' ? static_cast<char>(_ch - 'A' + 'a') : _ch;
    });
    return result;
}

bool IsKnownTextName(std::string_view _name)
{
    constexpr std::array<std::string_view, 11> names{"makefile",
                                                     "dockerfile",
                                                     "containerfile",
                                                     "cmakelists.txt",
                                                     "readme",
                                                     "license",
                                                     "copying",
                                                     "changelog",
                                                     "gemfile",
                                                     "rakefile",
                                                     "procfile"};
    return std::ranges::find(names, _name) != names.end();
}

std::string FileTypeExtension(std::string_view _path)
{
    const auto name = utility::PathManip::Filename(_path);
    // A lone leading dot marks a hidden file, not an extension.
    return name.starts_with('.') && name.find('.', 1) == std::string_view::npos
               ? std::string{}
               : ASCIILowercase(utility::PathManip::Extension(name));
}

std::string RememberedTypeKey(std::string_view _path)
{
    if( auto ext = FileTypeExtension(_path); !ext.empty() )
        return ext;
    if( auto name = ASCIILowercase(utility::PathManip::Filename(_path)); IsKnownTextName(name) )
        return "@" + name;
    return {};
}

std::optional<ViewMode> DecodeMode(int _raw)
{
    switch( _raw ) {
        case std::to_underlying(ViewMode::Text):
            return ViewMode::Text;
        case std::to_underlying(ViewMode::Hex):
            return ViewMode::Hex;
        case std::to_underlying(ViewMode::Preview):
            return ViewMode::Preview;
        case std::to_underlying(ViewMode::Table):
            return ViewMode::Table;
        case std::to_underlying(ViewMode::Archive):
            return ViewMode::Archive;
        default:
            return std::nullopt;
    }
}

// A Table preference applies to table files only; for other files it counts as unset.
std::optional<ViewMode> UsableMode(std::optional<ViewMode> _mode, std::string_view _path)
{
    if( _mode == ViewMode::Table && !IsTableFile(_path) )
        return std::nullopt;
    return _mode;
}

} // namespace

bool IsTableFile(std::string_view _path)
{
    constexpr std::array<std::string_view, 3> extensions{"csv", "tsv", "tab"};
    return std::ranges::find(extensions, FileTypeExtension(_path)) != extensions.end();
}

bool IsArchiveFile(std::string_view _path)
{
    static constexpr std::array<std::string_view, 38> extensions{
        "7z",   "apk", "ar",  "bz2", "bzip2", "cab",  "cpgz", "cpio",  "deb", "ear", "gz",  "gzip", "ipa",
        "iso",  "jar", "lha", "lz",  "lz4",   "lzma", "lzo",  "mtree", "pax", "rar", "rpm", "tar",  "tbz",
        "tbz2", "tgz", "tlz", "txz", "tzst",  "war",  "whl",  "xar",   "xz",  "z",   "zip", "zst",
    };
    static_assert(std::ranges::is_sorted(extensions));
    return std::ranges::binary_search(extensions, FileTypeExtension(_path));
}

FileTypeGroup ClassifyViewerFileType(std::string_view _path)
{
    if( IsTableFile(_path) )
        return FileTypeGroup::Table;
    const auto extension = FileTypeExtension(_path);
    if( extension.empty() )
        return IsKnownTextName(ASCIILowercase(utility::PathManip::Filename(_path))) ? FileTypeGroup::Text
                                                                                    : FileTypeGroup::Other;

    [[clang::no_destroy]] static utility::UTIDBImpl types;
    const auto uti = types.UTIForExtension(extension);
    const auto conforms = [&](std::string_view _id) { return uti == _id || types.ConformsTo(uti, _id); };
    if( extension == "pdf" || conforms("public.image") )
        return FileTypeGroup::PDFAndImage;

    // Quick Look supports these document formats even when Launch Services reports them as text
    // (RTF) or only provides their type after the corresponding editor has been installed.
    constexpr std::array<std::string_view, 23> documents{
        "rtf", "rtfd", "pages", "numbers",    "key", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "odt",
        "ods", "odp",  "epub",  "webarchive", "mp3", "m4a", "aac",  "wav", "aiff", "mov", "mp4"};
    if( std::ranges::find(documents, extension) != documents.end() || conforms("public.audiovisual-content") )
        return FileTypeGroup::DocumentAndMedia;

    if( IsArchiveFile(_path) )
        return FileTypeGroup::Archive;

    constexpr std::array<std::string_view, 23> text_extensions{
        "txt", "md",  "markdown", "rst", "log", "json",  "yaml", "yml", "toml", "ini", "sh", "py",
        "r",   "qmd", "c",        "h",   "cpp", "swift", "js",   "ts",  "html", "xml", "sql"};
    if( std::ranges::find(text_extensions, extension) != text_extensions.end() || conforms("public.text") ||
        conforms("public.source-code") )
        return FileTypeGroup::Text;
    return FileTypeGroup::Other;
}

int FileTypeDefaultMode(const config::Config &_config, FileTypeGroup _group)
{
    const auto &preset = FileTypePresets[std::to_underlying(_group)];
    const auto value = _config.Get(preset.key);
    if( value.IsInt() && (value.GetInt() == AutomaticFileTypeMode || DecodeMode(value.GetInt())) )
        return value.GetInt();
    return preset.default_mode;
}

std::optional<ViewMode> ForcedViewerMode(const config::Config &_config)
{
    const auto value = _config.Get(ForcedViewerModeKey);
    const auto mode = value.IsInt() ? DecodeMode(value.GetInt()) : std::nullopt;
    return (mode == ViewMode::Table || mode == ViewMode::Archive) ? std::nullopt : mode;
}

std::optional<ViewMode>
FileTypeOnlyMode(const config::Config &_config, std::string_view _path, std::optional<ViewMode> _saved_file_mode)
{
    if( const auto key = RememberedTypeKey(_path); !key.empty() ) {
        const auto rules = _config.Get(g_RememberedTypeModesKey);
        if( rules.IsObject() ) {
            if( const auto raw = config::GetOptionalIntFromObject(rules, key.c_str()) ) {
                if( const auto mode = UsableMode(DecodeMode(*raw), _path) )
                    return mode;
            }
        }
    }
    if( const auto preset = UsableMode(DecodeMode(FileTypeDefaultMode(_config, ClassifyViewerFileType(_path))), _path) )
        return preset;
    return UsableMode(_saved_file_mode, _path);
}

std::optional<ViewMode>
InitialFileTypeMode(const config::Config &_config, std::string_view _path, std::optional<ViewMode> _saved_file_mode)
{
    if( const auto forced = ForcedViewerMode(_config) )
        return forced;
    return FileTypeOnlyMode(_config, _path, _saved_file_mode);
}

void RememberFileTypeMode(config::Config &_config, std::string_view _path, ViewMode _mode)
{
    if( !_config.GetBool(RememberFileTypeModesKey) || ForcedViewerMode(_config) || !UsableMode(_mode, _path) )
        return;
    if( const auto key = RememberedTypeKey(_path); !key.empty() )
        SetExtensionMode(_config, key, _mode);
}

ViewMode NextViewMode(ViewMode _mode, std::string_view _path)
{
    switch( _mode ) {
        case ViewMode::Text:
            return ViewMode::Hex;
        case ViewMode::Hex:
            return ViewMode::Preview;
        case ViewMode::Preview:
            if( IsTableFile(_path) )
                return ViewMode::Table;
            if( IsArchiveFile(_path) )
                return ViewMode::Archive;
            return ViewMode::Text;
        case ViewMode::Table:
        case ViewMode::Archive:
            return ViewMode::Text;
    }
    return ViewMode::Text;
}

HistoryModeFields EncodeHistoryMode(ViewMode _mode) noexcept
{
    if( _mode == ViewMode::Table )
        return {.mode = std::to_underlying(ViewMode::Text), .table = true, .archive = false};
    if( _mode == ViewMode::Archive )
        return {.mode = std::to_underlying(ViewMode::Text), .table = false, .archive = true};
    return {.mode = std::to_underlying(_mode), .table = false, .archive = false};
}

ViewMode DecodeHistoryMode(std::optional<int> _mode, bool _table, bool _archive) noexcept
{
    if( _table )
        return ViewMode::Table;
    if( _archive )
        return ViewMode::Archive;
    // Builds before this kept Table in the "mode" field itself.
    return _mode ? DecodeMode(*_mode).value_or(ViewMode::Text) : ViewMode::Text;
}

std::vector<ExtensionMode> ExtensionModes(const config::Config &_config)
{
    std::vector<ExtensionMode> result;
    const auto rules = _config.Get(g_RememberedTypeModesKey);
    if( !rules.IsObject() )
        return result;
    for( const auto &rule : rules.GetObject() ) {
        if( !rule.name.IsString() || !rule.value.IsInt() )
            continue;
        if( const auto mode = DecodeMode(rule.value.GetInt()) )
            result.push_back({.key = rule.name.GetString(), .mode = *mode});
    }
    std::ranges::sort(result, {}, &ExtensionMode::key);
    return result;
}

std::string NormalizedExtension(std::string_view _input)
{
    while( !_input.empty() && (_input.front() == ' ' || _input.front() == '*' || _input.front() == '.') )
        _input.remove_prefix(1);
    while( !_input.empty() && _input.back() == ' ' )
        _input.remove_suffix(1);
    const bool valid = !_input.empty() && std::ranges::none_of(_input, [](char _ch) {
        return _ch == '/' || _ch == '.' || _ch == '*' || _ch == '@' || _ch == ' ' || _ch == ':';
    });
    return valid ? ASCIILowercase(_input) : std::string{};
}

void SetExtensionMode(config::Config &_config, std::string_view _key, std::optional<ViewMode> _mode)
{
    if( _key.empty() )
        return;
    const std::string key{_key};
    auto rules = _config.Get(g_RememberedTypeModesKey);
    if( !rules.IsObject() )
        rules.SetObject();
    const auto it = rules.FindMember(key.c_str());
    if( !_mode ) {
        if( it == rules.MemberEnd() )
            return;
        rules.RemoveMember(it);
    }
    else if( it != rules.MemberEnd() )
        it->value.SetInt(std::to_underlying(*_mode));
    else
        rules.AddMember(config::MakeStandaloneString(key),
                        config::Value{static_cast<int>(std::to_underlying(*_mode))},
                        config::g_CrtAllocator);
    _config.Set(g_RememberedTypeModesKey, rules);
}

void ClearRememberedFileTypeModes(config::Config &_config)
{
    _config.Set(g_RememberedTypeModesKey, config::Value{rapidjson::kObjectType});
}

void ResetViewerModeSettings(config::Config &_config)
{
    _config.Set(ForcedViewerModeKey, AutomaticFileTypeMode);
    for( const auto &preset : FileTypePresets )
        _config.Set(preset.key, preset.default_mode);
    _config.Set(RememberFileTypeModesKey, true);
    ClearRememberedFileTypeModes(_config);
}

} // namespace nc::viewer
