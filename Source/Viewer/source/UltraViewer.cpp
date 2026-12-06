// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include <Viewer/UltraViewer.h>
#include <Utility/PathManip.h>
#include <algorithm>
#include <array>
#include <cctype>

namespace nc::viewer::ultra {

PreviewKind PreviewKindFor(std::string_view _path, uint64_t _size) noexcept
{
    // Apple's Office previewer draws these; it is slow to start on first use.
    static constexpr std::array<std::string_view, 12> office = {
        "doc", "docm", "docx", "dotx", "ppsx", "ppt", "pptm", "pptx", "xls", "xlsb", "xlsm", "xlsx"};
    std::string ext{utility::PathManip::Extension(utility::PathManip::Filename(_path))};
    std::ranges::transform(ext, ext.begin(), [](unsigned char _c) { return static_cast<char>(std::tolower(_c)); });
    if( std::ranges::binary_search(office, ext) )
        return PreviewKind::Office;
    if( ext == "epub" )
        return PreviewKind::Book;
    if( ext == "pdf" && _size >= LargePDFSize )
        return PreviewKind::LargePDF;
    return PreviewKind::Fast;
}

int DefaultKeptPreviews(uint64_t _physical_memory) noexcept
{
    // A kept book or large document takes 50-600 MB in Quick Look's helpers.
    constexpr uint64_t gb = 1024ull * 1024 * 1024;
    if( _physical_memory < 12 * gb )
        return 5;
    if( _physical_memory < 24 * gb )
        return 10;
    return 20;
}

int EffectiveKeptPreviews(int _configured, uint64_t _physical_memory) noexcept
{
    if( _configured < 0 )
        return DefaultKeptPreviews(_physical_memory);
    return std::min(_configured, MaxKeptPreviews);
}

bool AllowedInPowerState(bool _low_power, bool _allowed_in_low_power) noexcept
{
    return !_low_power || _allowed_in_low_power;
}

bool ShouldPreload(const PreloadCheck &_check) noexcept
{
    if( !_check.enabled || !AllowedInPowerState(_check.low_power, _check.allowed_in_low_power) )
        return false;
    if( !_check.native_host || !_check.user_initiated || _check.already_kept || !_check.can_keep )
        return false;
    if( _check.kind == PreviewKind::Fast || _check.mode != ViewMode::Preview )
        return false;
    if( _check.kind == PreviewKind::Book && _check.since_last_book_load &&
        *_check.since_last_book_load < BookLoadSpacing )
        return false;
    return true;
}

std::vector<uint64_t>
KeptPreviews::Keep(const FileIdentity &_file, uint64_t _id, Clock::time_point _now, size_t _capacity)
{
    std::vector<uint64_t> dropped;
    if( const auto it = std::ranges::find(m_Entries, _file.path, [](const Entry &_e) { return _e.file.path; });
        it != m_Entries.end() ) {
        if( it->id != _id )
            dropped.push_back(it->id);
        m_Entries.erase(it);
    }
    m_Entries.push_back({.file = _file, .id = _id, .last_used = _now});
    std::ranges::move(Trim(_capacity), std::back_inserter(dropped));
    return dropped;
}

KeptPreviews::Taken KeptPreviews::Take(const FileIdentity &_current)
{
    const auto it = std::ranges::find(m_Entries, _current.path, [](const Entry &_e) { return _e.file.path; });
    if( it == m_Entries.end() )
        return {};
    Taken taken;
    if( it->file == _current )
        taken.match = it->id;
    else
        taken.stale = it->id;
    m_Entries.erase(it);
    return taken;
}

bool KeptPreviews::Contains(std::string_view _path) const noexcept
{
    return std::ranges::any_of(m_Entries, [&](const Entry &_e) { return _e.file.path == _path; });
}

std::vector<uint64_t> KeptPreviews::Expire(Clock::time_point _now, std::chrono::nanoseconds _idle_limit)
{
    std::vector<uint64_t> dropped;
    std::erase_if(m_Entries, [&](const Entry &_e) {
        if( _now - _e.last_used < _idle_limit )
            return false;
        dropped.push_back(_e.id);
        return true;
    });
    return dropped;
}

std::vector<uint64_t> KeptPreviews::Trim(size_t _capacity)
{
    std::vector<uint64_t> dropped;
    while( m_Entries.size() > _capacity ) {
        dropped.push_back(m_Entries.front().id);
        m_Entries.erase(m_Entries.begin());
    }
    return dropped;
}

std::vector<uint64_t> KeptPreviews::RemoveUnder(std::string_view _folder)
{
    std::string prefix{_folder};
    if( !prefix.ends_with('/') )
        prefix += '/';
    std::vector<uint64_t> dropped;
    std::erase_if(m_Entries, [&](const Entry &_e) {
        if( !_e.file.path.starts_with(prefix) )
            return false;
        dropped.push_back(_e.id);
        return true;
    });
    return dropped;
}

std::vector<uint64_t> KeptPreviews::Clear()
{
    return Trim(0);
}

size_t KeptPreviews::Size() const noexcept
{
    return m_Entries.size();
}

} // namespace nc::viewer::ultra
