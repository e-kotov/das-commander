// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "PanelCommandLine.h"
#include <Utility/PathManip.h>
#include <algorithm>

namespace nc::panel::cmdline {

static bool IsBlank(char _c) noexcept
{
    return _c == ' ' || _c == '\t';
}

static std::string_view Trim(std::string_view _s) noexcept
{
    while( !_s.empty() && IsBlank(_s.front()) )
        _s.remove_prefix(1);
    while( !_s.empty() && IsBlank(_s.back()) )
        _s.remove_suffix(1);
    return _s;
}

static std::string_view WithoutTrailingSlashes(std::string_view _s) noexcept
{
    while( _s.size() > 1 && _s.back() == '/' )
        _s.remove_suffix(1);
    return _s;
}

ParsedLine Parse(std::string_view _line)
{
    const std::string_view line = Trim(_line);
    if( line.empty() )
        return {};

    if( line.front() == '!' )
        return {.kind = ParsedLine::Kind::Run, .argument = std::string(Trim(line.substr(1)))};

    if( line == "cd" )
        return {.kind = ParsedLine::Kind::Navigate, .argument = "~"};

    if( line == "cd.." )
        return {.kind = ParsedLine::Kind::Navigate, .argument = ".."};

    if( line.size() > 2 && line.starts_with("cd") && IsBlank(line[2]) ) {
        const std::string_view path = Trim(line.substr(2));
        return {.kind = ParsedLine::Kind::Navigate, .argument = Unquote(path)};
    }

    return {.kind = ParsedLine::Kind::Navigate, .argument = Unquote(line)};
}

std::string Unquote(std::string_view _path)
{
    if( _path.size() >= 2 && (_path.front() == '\'' || _path.front() == '"') && _path.back() == _path.front() )
        return std::string(_path.substr(1, _path.size() - 2));

    std::string result;
    result.reserve(_path.size());
    for( size_t i = 0; i < _path.size(); ++i ) {
        if( _path[i] == '\\' && i + 1 < _path.size() && _path[i + 1] == ' ' )
            continue; // "\ " -> " "
        result += _path[i];
    }
    return result;
}

bool IsHomeRelative(std::string_view _path) noexcept
{
    return _path == "~" || _path.starts_with("~/");
}

std::string Resolve(std::string_view _path, std::string_view _base, std::string_view _home)
{
    if( _path.empty() )
        return {};

    std::string path(_path);
    if( path.front() == '~' && !IsHomeRelative(path) )
        path.insert(0, "./"); // "~name" is an item in the base folder, not another user's home folder

    const std::string expanded = utility::PathManip::Expand(path, _home, _base).native();
    return std::string(WithoutTrailingSlashes(expanded));
}

bool HasControlCharacters(std::string_view _text) noexcept
{
    return std::ranges::any_of(_text, [](char _c) {
        const auto c = static_cast<unsigned char>(_c);
        return (c < 0x20 && c != '\t') || c == 0x7F;
    });
}

std::string QuoteForShell(std::string_view _text)
{
    std::string result;
    result.reserve(_text.size() + 2);
    result += '\'';
    for( const char c : _text ) {
        if( c == '\'' )
            result += "'\\''";
        else if( c == '!' )
            result += "'\\!'";
        else
            result += c;
    }
    result += '\'';
    return result;
}

bool SameFolder(std::string_view _a, std::string_view _b) noexcept
{
    return WithoutTrailingSlashes(_a) == WithoutTrailingSlashes(_b);
}

std::string ComposeShellInput(std::string_view _command, std::string_view _folder, std::string_view _shell_cwd)
{
    std::string input;
    if( !_folder.empty() && !SameFolder(_folder, _shell_cwd) ) {
        input += "cd ";
        input += QuoteForShell(WithoutTrailingSlashes(_folder));
        input += " && ";
    }
    input += _command;
    input += '\n';
    return input;
}

std::string PromptPath(std::string_view _folder, std::string_view _home)
{
    const std::string_view folder = WithoutTrailingSlashes(_folder);
    const std::string_view home = WithoutTrailingSlashes(_home);
    if( home.size() > 1 && folder.starts_with(home) && (folder.size() == home.size() || folder[home.size()] == '/') ) {
        std::string result = "~";
        result += folder.substr(home.size());
        return result;
    }
    return std::string(folder);
}

History::History(std::size_t _capacity) : m_Capacity(std::max<std::size_t>(_capacity, 1))
{
}

void History::Add(std::string_view _line)
{
    if( !Trim(_line).empty() ) {
        std::erase(m_Entries, _line);
        m_Entries.emplace_back(_line);
        ApplyCapacity();
    }
    ResetNavigation();
}

void History::Assign(const std::vector<std::string> &_entries)
{
    m_Entries.clear();
    for( const auto &entry : _entries )
        if( !Trim(entry).empty() ) {
            std::erase(m_Entries, entry);
            m_Entries.emplace_back(entry);
        }
    ApplyCapacity();
    ResetNavigation();
}

const std::vector<std::string> &History::Entries() const noexcept
{
    return m_Entries;
}

std::optional<std::string> History::Previous(std::string_view _current)
{
    if( m_Position == 0 )
        return std::nullopt;
    if( m_Position == m_Entries.size() )
        m_Draft = _current;
    --m_Position;
    return m_Entries[m_Position];
}

std::optional<std::string> History::Next()
{
    if( m_Position >= m_Entries.size() )
        return std::nullopt;
    ++m_Position;
    if( m_Position == m_Entries.size() )
        return m_Draft;
    return m_Entries[m_Position];
}

void History::ResetNavigation() noexcept
{
    m_Position = m_Entries.size();
    m_Draft.clear();
}

void History::ApplyCapacity()
{
    if( m_Entries.size() > m_Capacity )
        m_Entries.erase(m_Entries.begin(),
                        m_Entries.begin() + static_cast<std::ptrdiff_t>(m_Entries.size() - m_Capacity));
}

} // namespace nc::panel::cmdline
