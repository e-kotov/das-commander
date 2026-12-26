// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
// Adapted from bombadiltom/simplecommander commit e02967de8ad9bbc8f9c695162e72d82f7a082f71.
#include "ContextCopyNamePath.h"
#include "CopyFilePaths.h"
#include <CoreFoundation/CFString.h>
#include <NimbleCommander/Bootstrap/Config.h>
#include <Utility/StringExtras.h>
#include <cstdint>
#include <stdexcept>
#include <string_view>

namespace nc::panel::actions::context {

static const char *Separator()
{
    static const auto config_path = "filePanel.general.separatorForCopyingMultipleFilenames";
    [[clang::no_destroy]] static const auto s = GlobalConfig().GetString(config_path);
    return s.c_str();
}

NSString *CopyNameMenuTitle(size_t _count)
{
    if( _count > 1 ) {
        return [NSString stringWithFormat:NSLocalizedStringFromTable(@"Copy %lu Names",
                                                                     @"FilePanelsContextMenu",
                                                                     "Copy many items as plain-text filenames"),
                                          static_cast<unsigned long>(_count)];
    }
    return NSLocalizedStringFromTable(@"Copy Name", @"FilePanelsContextMenu", "Copy one item as a plain-text filename");
}

NSString *CopyPathMenuTitle(size_t _count)
{
    if( _count > 1 ) {
        return [NSString stringWithFormat:NSLocalizedStringFromTable(@"Copy %lu Paths",
                                                                     @"FilePanelsContextMenu",
                                                                     "Copy many items as plain-text pathnames"),
                                          static_cast<unsigned long>(_count)];
    }
    return NSLocalizedStringFromTable(@"Copy Path", @"FilePanelsContextMenu", "Copy one item as a plain-text pathname");
}

static bool IsUTF8Continuation(uint8_t _byte) noexcept
{
    return (_byte & 0xC0u) == 0x80u;
}

static size_t ValidUTF8SequenceLength(const uint8_t *_bytes, size_t _remaining) noexcept
{
    if( _remaining == 0 )
        return 0;
    const uint8_t b0 = _bytes[0];
    if( b0 <= 0x7Fu )
        return 1;
    if( b0 >= 0xC2u && b0 <= 0xDFu ) {
        return (_remaining >= 2 && IsUTF8Continuation(_bytes[1])) ? 2 : 0;
    }
    if( b0 == 0xE0u ) {
        return (_remaining >= 3 && _bytes[1] >= 0xA0u && _bytes[1] <= 0xBFu && IsUTF8Continuation(_bytes[2])) ? 3 : 0;
    }
    if( (b0 >= 0xE1u && b0 <= 0xECu) || (b0 >= 0xEEu && b0 <= 0xEFu) ) {
        return (_remaining >= 3 && IsUTF8Continuation(_bytes[1]) && IsUTF8Continuation(_bytes[2])) ? 3 : 0;
    }
    if( b0 == 0xEDu ) {
        return (_remaining >= 3 && _bytes[1] >= 0x80u && _bytes[1] <= 0x9Fu && IsUTF8Continuation(_bytes[2])) ? 3 : 0;
    }
    if( b0 == 0xF0u ) {
        return (_remaining >= 4 && _bytes[1] >= 0x90u && _bytes[1] <= 0xBFu && IsUTF8Continuation(_bytes[2]) &&
                IsUTF8Continuation(_bytes[3]))
                   ? 4
                   : 0;
    }
    if( b0 >= 0xF1u && b0 <= 0xF3u ) {
        return (_remaining >= 4 && IsUTF8Continuation(_bytes[1]) && IsUTF8Continuation(_bytes[2]) &&
                IsUTF8Continuation(_bytes[3]))
                   ? 4
                   : 0;
    }
    if( b0 == 0xF4u ) {
        return (_remaining >= 4 && _bytes[1] >= 0x80u && _bytes[1] <= 0x8Fu && IsUTF8Continuation(_bytes[2]) &&
                IsUTF8Continuation(_bytes[3]))
                   ? 4
                   : 0;
    }
    return 0;
}

static NSString *ClipboardStringPreservingValidUTF8(std::string_view _bytes)
{
    if( _bytes.empty() )
        return @"";

    const auto *const raw = reinterpret_cast<const UInt8 *>(_bytes.data());
    if( CFStringRef const utf8 =
            CFStringCreateWithBytes(nullptr, raw, static_cast<CFIndex>(_bytes.size()), kCFStringEncodingUTF8, false) ) {
        return CFBridgingRelease(utf8);
    }

    NSMutableString *const result = [[NSMutableString alloc] initWithCapacity:_bytes.size()];
    size_t i = 0;
    while( i < _bytes.size() ) {
        const size_t run_start = i;
        while( i < _bytes.size() ) {
            const size_t seq_len = ValidUTF8SequenceLength(raw + i, _bytes.size() - i);
            if( seq_len == 0 )
                break;
            i += seq_len;
        }
        if( i > run_start ) {
            CFStringRef const valid = CFStringCreateWithBytes(
                nullptr, raw + run_start, static_cast<CFIndex>(i - run_start), kCFStringEncodingUTF8, false);
            if( !valid )
                return nil;
            [result appendString:CFBridgingRelease(valid)];
        }
        if( i < _bytes.size() ) {
            CFStringRef const fallback =
                CFStringCreateWithBytes(nullptr, raw + i, 1, kCFStringEncodingMacRoman, false);
            if( !fallback )
                return nil;
            [result appendString:CFBridgingRelease(fallback)];
            ++i;
        }
    }
    return result;
}

void WriteStringToPasteboard(const std::string &_s, NSPasteboard *_pasteboard)
{
    if( !_pasteboard )
        return;
    NSString *const str = ClipboardStringPreservingValidUTF8(_s);
    if( !str )
        return;
    [_pasteboard clearContents];
    [_pasteboard setString:str forType:NSPasteboardTypeString];
}

void AddCopyNameAndPathMenuItems(NSMenu *_menu, id _target)
{
    if( !_menu )
        return;

    NSMenuItem *const name_item = [NSMenuItem new];
    name_item.target = _target;
    name_item.action = NSSelectorFromString(@"OnCopyName:");
    name_item.alternate = NO;
    name_item.keyEquivalent = @"";
    name_item.keyEquivalentModifierMask = 0;
    [_menu addItem:name_item];

    NSMenuItem *const path_item = [NSMenuItem new];
    path_item.target = _target;
    path_item.action = NSSelectorFromString(@"OnCopyPathname:");
    path_item.alternate = NO;
    path_item.keyEquivalent = @"";
    path_item.keyEquivalentModifierMask = 0;
    [_menu addItem:path_item];
}

CopyName::CopyName(const std::vector<VFSListingItem> &_items) : m_Items(_items)
{
    if( _items.empty() )
        throw std::invalid_argument("CopyName was made with empty items set");
}

bool CopyName::ValidateMenuItem(PanelController *_source, NSMenuItem *_item) const
{
    _item.title = CopyNameMenuTitle(m_Items.size());
    return Predicate(_source);
}

std::string CopyName::JoinedNames(std::string_view _separator) const
{
    return JoinItemStrings(m_Items, _separator, [](const auto &_item) { return std::string{_item.Filename()}; });
}

void CopyName::PerformToPasteboard(NSPasteboard *_pasteboard, std::string_view _separator) const
{
    WriteStringToPasteboard(JoinedNames(_separator), _pasteboard);
}

void CopyName::Perform([[maybe_unused]] PanelController *_source, id /*_sender*/) const
{
    PerformToPasteboard(NSPasteboard.generalPasteboard, Separator());
}

} // namespace nc::panel::actions::context
