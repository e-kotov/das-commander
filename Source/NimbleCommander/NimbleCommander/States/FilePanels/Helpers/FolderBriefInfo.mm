// Copyright (C) 2026 Nimble Commander-Fork contributors. Subject to GNU General Public License version 3.
#include "FolderBriefInfo.h"
#include <AppKit/AppKit.h>
#include <Utility/StringExtras.h>
#include <algorithm>
#include <array>
#include <fmt/core.h>
#include <cstring>

namespace nc::panel {

bool ShouldShowFolderBriefInfo(const VFSListingItem &_item)
{
    if( !_item || !_item.IsDir() || _item.IsDotDot() || !_item.Host()->IsNativeFS() )
        return false;
    NSString *const path = [NSString stringWithUTF8StdString:_item.Path()];
    return path && ![NSWorkspace.sharedWorkspace isFilePackageAtPath:path];
}

std::string FormatPosixPermissions(mode_t _mode)
{
    char permissions[12];
    strmode(_mode, permissions);
    return fmt::format("{} ({:04o})", std::string_view{permissions, 10}, _mode & 07777u);
}

namespace {

unsigned char LowerASCII(unsigned char _c)
{
    return _c >= 'A' && _c <= 'Z' ? _c + ('a' - 'A') : _c;
}

bool IsSystemMetadataEntry(std::string_view _name)
{
    static constexpr std::array<std::string_view, 15> names = {
        "$recycle.bin",
        "system volume information",
        "thumbs.db",
        "desktop.ini",
        "$extend",
        "$mft",
        "$mftmirr",
        "$logfile",
        "$volume",
        "$attrdef",
        "$bitmap",
        "$boot",
        "$badclus",
        "$secure",
        "$upcase",
    };
    const auto same_name = [_name](std::string_view _metadata) {
        return std::ranges::equal(
            _name, _metadata, [](char _lhs, char _rhs) { return LowerASCII(_lhs) == LowerASCII(_rhs); });
    };
    return std::ranges::any_of(names, same_name);
}

bool PreviewItemLess(const VFSListingItem &_lhs, const VFSListingItem &_rhs)
{
    if( _lhs.IsDir() != _rhs.IsDir() )
        return _lhs.IsDir();
    const auto lhs = _lhs.Filename();
    const auto rhs = _rhs.Filename();
    const auto mismatch =
        std::ranges::mismatch(lhs, rhs, [](char _a, char _b) { return LowerASCII(_a) == LowerASCII(_b); });
    if( mismatch.in1 == lhs.end() || mismatch.in2 == rhs.end() ) {
        if( lhs.size() != rhs.size() )
            return lhs.size() < rhs.size();
        return lhs < rhs;
    }
    return LowerASCII(*mismatch.in1) < LowerASCII(*mismatch.in2);
}

} // namespace

std::expected<FolderDirectContents, Error> CollectFolderDirectContents(VFSHost &_host,
                                                                       std::string_view _path,
                                                                       bool _show_hidden,
                                                                       size_t _max_preview,
                                                                       const VFSCancelChecker &_cancel)
{
    const Error cancelled{Error::POSIX, ECANCELED};
    if( _cancel && _cancel() )
        return std::unexpected(cancelled);
    const auto listing = _host.FetchDirectoryListing(_path, VFSFlags::F_NoDotDot, _cancel);
    if( !listing )
        return std::unexpected(listing.error());

    FolderDirectContents result;
    const auto count = (*listing)->Count();
    std::vector<VFSListingItem> preview;
    preview.reserve(std::min<size_t>(count, _max_preview));
    for( unsigned i = 0; i < count; ++i ) {
        if( _cancel && _cancel() )
            return std::unexpected(cancelled);
        const auto item = (*listing)->Item(i);
        if( item.IsDotDot() || IsSystemMetadataEntry(item.Filename()) || (!_show_hidden && item.IsHidden()) )
            continue;

        if( item.IsDir() )
            ++result.folder_count;
        else
            ++result.file_count;
        // Keep only the entries we can show, even when the folder has millions of children.
        if( preview.size() < _max_preview ) {
            preview.push_back(item);
            std::ranges::push_heap(preview, PreviewItemLess);
        }
        else if( !preview.empty() && PreviewItemLess(item, preview.front()) ) {
            std::ranges::pop_heap(preview, PreviewItemLess);
            preview.back() = item;
            std::ranges::push_heap(preview, PreviewItemLess);
        }
    }

    std::ranges::sort_heap(preview, PreviewItemLess);
    result.preview_items.reserve(preview.size());
    for( const auto &item : preview )
        result.preview_items.push_back(
            {.name = std::string{item.Filename()}, .is_dir = item.IsDir(), .is_symlink = item.IsSymlink()});
    if( _cancel && _cancel() )
        return std::unexpected(cancelled);
    return result;
}

} // namespace nc::panel
