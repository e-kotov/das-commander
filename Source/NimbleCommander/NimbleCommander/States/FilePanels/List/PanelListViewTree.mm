// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "PanelListViewTree.h"
#include "PanelListViewGeometry.h"
#include <Panel/PanelData.h>
#include <Panel/PanelDataTree.h>
#include <algorithm>
#include <cmath>

namespace nc::panel {

static constexpr double g_DisclosureWidth = 13.;
static constexpr double g_IndentPerLevel = 16.;
static constexpr double g_ChevronWidth = 14.;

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

double PanelListViewTreeRow::Trailing() const noexcept
{
    return chevron ? g_ChevronWidth : 0.;
}

PanelListViewTreeRow
PanelListViewTreeRowForItem(const data::Model &_data, const VFSListingItem &_item, bool _folder_chevron)
{
    PanelListViewTreeRow row;
    row.chevron = _folder_chevron && _item && _item.IsDir() && !_item.IsDotDot();
    if( _folder_chevron )
        return row; // the Columns view shows nested folders in columns, not expanded in place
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
    if( _row.chevron )
        PanelListViewDrawFolderChevron(_bounds, _color);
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

double PanelListViewFolderChevronWidth() noexcept
{
    return g_ChevronWidth;
}

void PanelListViewDrawFolderChevron(NSRect _bounds, NSColor *_color)
{
    // A thin right-pointing chevron like Finder's column view; the view isn't flipped.
    const double half_height = std::min(4., _bounds.size.height / 4.);
    const double half_width = half_height * 0.6;
    const double cx = NSMaxX(_bounds) - PanelListViewGeometry::RightInset() - (g_ChevronWidth / 2.) + 3.;
    const double cy = std::round(NSMidY(_bounds)) + 0.5;
    NSBezierPath *const path = [NSBezierPath bezierPath];
    [path moveToPoint:NSMakePoint(cx - half_width, cy + half_height)];
    [path lineToPoint:NSMakePoint(cx + half_width, cy)];
    [path lineToPoint:NSMakePoint(cx - half_width, cy - half_height)];
    path.lineWidth = 1.5;
    path.lineCapStyle = NSLineCapStyleRound;
    path.lineJoinStyle = NSLineJoinStyleRound;
    [[_color colorWithAlphaComponent:_color.alphaComponent * 0.6] setStroke];
    [path stroke];
}

} // namespace nc::panel
