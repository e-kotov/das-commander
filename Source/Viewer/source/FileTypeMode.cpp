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
        default:
            return std::nullopt;
    }
}

} // namespace

FileTypeGroup ClassifyViewerFileType(std::string_view _path)
{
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

    constexpr std::array<std::string_view, 25> text_extensions{
        "txt", "md", "markdown", "rst", "csv", "tsv", "log",   "json", "yaml", "yml",  "toml", "ini", "sh",
        "py",  "r",  "qmd",      "c",   "h",   "cpp", "swift", "js",   "ts",   "html", "xml",  "sql"};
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
    return value.IsInt() ? DecodeMode(value.GetInt()) : std::nullopt;
}

std::optional<ViewMode>
FileTypeOnlyMode(const config::Config &_config, std::string_view _path, std::optional<ViewMode> _saved_file_mode)
{
    if( _config.GetBool(RememberFileTypeModesKey) ) {
        const auto key = RememberedTypeKey(_path);
        if( !key.empty() ) {
            const auto remembered = _config.Get(g_RememberedTypeModesKey);
            if( remembered.IsObject() ) {
                if( const auto raw = config::GetOptionalIntFromObject(remembered, key.c_str()) ) {
                    if( const auto mode = DecodeMode(*raw) )
                        return mode;
                }
            }
        }
    }
    if( const auto preset = DecodeMode(FileTypeDefaultMode(_config, ClassifyViewerFileType(_path))) )
        return preset;
    return _saved_file_mode;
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
    if( !_config.GetBool(RememberFileTypeModesKey) || ForcedViewerMode(_config) )
        return;
    const auto key = RememberedTypeKey(_path);
    if( key.empty() )
        return;

    auto remembered = _config.Get(g_RememberedTypeModesKey);
    if( !remembered.IsObject() )
        remembered.SetObject();
    if( const auto it = remembered.FindMember(key.c_str()); it != remembered.MemberEnd() )
        it->value.SetInt(std::to_underlying(_mode));
    else
        remembered.AddMember(config::MakeStandaloneString(key),
                             config::Value{static_cast<int>(std::to_underlying(_mode))},
                             config::g_CrtAllocator);
    _config.Set(g_RememberedTypeModesKey, remembered);
}

void ClearRememberedFileTypeModes(config::Config &_config)
{
    _config.Set(g_RememberedTypeModesKey, config::Value{rapidjson::kObjectType});
}

} // namespace nc::viewer
