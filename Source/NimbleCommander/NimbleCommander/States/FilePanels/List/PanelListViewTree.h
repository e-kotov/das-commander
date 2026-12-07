// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#pragma once

#include <Cocoa/Cocoa.h>
#include <VFS/VFS.h>

namespace nc::panel {

class PanelListViewGeometry;

namespace data {
class Model;
}

// How a row of a List presentation shows an entry of a panel with expandable folders.
struct PanelListViewTreeRow {
    bool active = false;     // the panel's folders can be expanded
    unsigned depth = 0;      // the levels below the panel's directory
    bool expandable = false; // a folder - gets a disclosure triangle
    bool expanded = false;
    bool chevron = false; // a folder in the Columns view - gets a chevron at the right edge
    bool operator==(const PanelListViewTreeRow &) const = default;

    // The horizontal shift of the icon and the filename.
    [[nodiscard]] double Leading() const noexcept;

    // The area of the disclosure triangle inside the filename column.
    [[nodiscard]] NSRect DisclosureRect(NSRect _bounds) const noexcept;

    // The space the chevron takes from the end of the filename.
    [[nodiscard]] double Trailing() const noexcept;
};

[[nodiscard]] PanelListViewTreeRow
PanelListViewTreeRowForItem(const data::Model &_data, const VFSListingItem &_item, bool _folder_chevron = false);

// Draws the disclosure triangle and the folder chevron of the row, if it has them.
void PanelListViewDrawDisclosure(const PanelListViewTreeRow &_row, NSRect _bounds, NSColor *_color);

// The width of the folder chevron of the Columns view, and the chevron itself at the right of _bounds.
[[nodiscard]] double PanelListViewFolderChevronWidth() noexcept;
void PanelListViewDrawFolderChevron(NSRect _bounds, NSColor *_color);

} // namespace nc::panel
