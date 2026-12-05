// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "PanelListViewTree.h"
#include "PanelListViewGeometry.h"
#include <Panel/PanelData.h>
#include <Panel/PanelDataTree.h>

namespace nc::panel {

static constexpr double g_DisclosureWidth = 13.;
static constexpr double g_IndentPerLevel = 16.;

double PanelListViewTreeRow::Leading() const noexcept
{
    if( !active )
        return 0.;
    return g_DisclosureWidth + (g_IndentPerLevel * depth);
}

NSRect PanelListViewTreeRow::DisclosureRect(NSRect _bounds) const noexcept
{
    if( !active )
        return NSZeroRect;
    const double x = PanelListViewGeometry::LeftInset() - 3. + (g_IndentPerLevel * depth);
    return NSMakeRect(x, 0., g_DisclosureWidth, _bounds.size.height);
}

PanelListViewTreeRow PanelListViewTreeRowForItem(const data::Model &_data, const VFSListingItem &_item)
{
    PanelListViewTreeRow row;
    const auto &tree = _data.Tree();
    if( !tree.enabled || tree.root.empty() || _data.Type() != data::Model::PanelType::Directory || !_item )
        return row;
    row.active = true;
    if( _data.IsTreeComposed() )
        row.depth = data::TreeDepth(tree.root, _item.Directory());
    row.expandable = _item.IsDir() && !_item.IsDotDot();
    if( row.expandable && !tree.expanded.empty() )
        row.expanded = tree.IsExpanded(data::TreeChildrenDirectory(*_item.Listing(), _item.Index()));
    return row;
}

void PanelListViewDrawDisclosure(const PanelListViewTreeRow &_row, NSRect _bounds, NSColor *_color)
{
    if( !_row.active || !_row.expandable )
        return;
    const NSRect rect = _row.DisclosureRect(_bounds);
    const double cx = NSMidX(rect);
    const double cy = NSMidY(rect);
    const double half = 3.5;
    NSBezierPath *const path = [NSBezierPath bezierPath];
    if( _row.expanded ) { // pointing down; the view isn't flipped, so down is towards smaller y
        [path moveToPoint:NSMakePoint(cx - half, cy + (half * 0.6))];
        [path lineToPoint:NSMakePoint(cx + half, cy + (half * 0.6))];
        [path lineToPoint:NSMakePoint(cx, cy - (half * 0.9))];
    }
    else { // pointing right
        [path moveToPoint:NSMakePoint(cx - (half * 0.6), cy + half)];
        [path lineToPoint:NSMakePoint(cx + (half * 0.9), cy)];
        [path lineToPoint:NSMakePoint(cx - (half * 0.6), cy - half)];
    }
    [path closePath];
    [[_color colorWithAlphaComponent:_color.alphaComponent * 0.7] setFill];
    [path fill];
}

} // namespace nc::panel
