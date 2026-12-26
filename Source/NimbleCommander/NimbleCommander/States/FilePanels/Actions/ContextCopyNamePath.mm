// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
// Adapted from bombadiltom/simplecommander commit e02967de8ad9bbc8f9c695162e72d82f7a082f71.
#include "ContextCopyNamePath.h"
#include "CopyFilePaths.h"
#include <NimbleCommander/Bootstrap/Config.h>
#include <Utility/StringExtras.h>
#include <stdexcept>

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

void WriteStringToPasteboard(const std::string &_s, NSPasteboard *_pasteboard)
{
    if( !_pasteboard )
        return;
    NSString *const str = [NSString stringWithUTF8StdStringFallback:_s];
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
