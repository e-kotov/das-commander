// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
// Adapted from bombadiltom/simplecommander commit e02967de8ad9bbc8f9c695162e72d82f7a082f71.
#pragma once

#include "DefaultAction.h"
#include <Cocoa/Cocoa.h>
#include <VFS/VFS.h>
#include <string>
#include <string_view>
#include <vector>

namespace nc::panel::actions::context {

// Returns the English context-menu title for copying item names ("Copy Name" / "Copy N Names").
NSString *CopyNameMenuTitle(size_t _count);

// Returns the English context-menu title for copying item paths ("Copy Path" / "Copy N Paths").
NSString *CopyPathMenuTitle(size_t _count);

// Writes a UTF-8 string as plain text to the given pasteboard (defaults to the general pasteboard).
void WriteStringToPasteboard(const std::string &_s, NSPasteboard *_pasteboard = NSPasteboard.generalPasteboard);

// Appends the always-visible "Copy Name" and "Copy Path" menu items (neither hidden behind Option)
// wired to _target with selectors @selector(OnCopyName:) and @selector(OnCopyPathname:).
void AddCopyNameAndPathMenuItems(NSMenu *_menu, id _target);

struct CopyName final : PanelAction {
    explicit CopyName(const std::vector<VFSListingItem> &_items);
    [[nodiscard]] bool ValidateMenuItem(PanelController *_source, NSMenuItem *_item) const override;
    void Perform(PanelController *_source, id _sender) const override;

    // Exposed for unit testing with an isolated pasteboard and separator.
    [[nodiscard]] std::string JoinedNames(std::string_view _separator) const;
    void PerformToPasteboard(NSPasteboard *_pasteboard, std::string_view _separator) const;

private:
    const std::vector<VFSListingItem> &m_Items;
};

} // namespace nc::panel::actions::context
