// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#pragma once

#include <algorithm>
#include <cmath>
#include <cstddef>

// Geometry and scrolling rules of the Columns view (PanelColumnsView.mm), kept free of AppKit so they
// can be tested. The strip shows the ancestor columns, the current folder and one column for the
// contents of the folder under the cursor, side by side.
namespace nc::panel::columns {

inline constexpr double MinColumnWidth = 150.;
inline constexpr double MaxColumnWidth = 260.;

// Every column has the same width, which depends only on the visible width of the strip, so moving
// the cursor or entering a folder never resizes a column. A panel of usual width fits three: the
// parent folder, the current one and the contents of the folder under the cursor.
[[nodiscard]] inline double ColumnWidth(double _viewport_width) noexcept
{
    return std::floor(std::clamp(_viewport_width / 3., MinColumnWidth, MaxColumnWidth));
}

// The column of the folder under the cursor always has its place, even while it is empty, so the
// width of the strip only changes when the number of ancestor columns does. The part of a column
// that doesn't fit the visible width is added at the end, so that scrolling can start at a column.
[[nodiscard]] inline double DocumentWidth(double _viewport_width, std::size_t _ancestors, double _column_width) noexcept
{
    const double columns = static_cast<double>(_ancestors + 2) * _column_width;
    return std::max(_viewport_width, columns + std::fmod(_viewport_width, _column_width));
}

// The horizontal scroll offset that shows the current column and the one after it, and the parent
// column too when three columns fit, while moving the strip as little as possible: the current offset
// when they are already visible. A scrolled strip starts at the edge of a column rather than with a
// sliver of one.
[[nodiscard]] inline double
RevealOffset(double _offset, double _viewport_width, std::size_t _ancestors, double _column_width) noexcept
{
    const double document = DocumentWidth(_viewport_width, _ancestors, _column_width);
    const double current = static_cast<double>(_ancestors) * _column_width;
    const bool parent_fits = _ancestors > 0 && _viewport_width >= 3. * _column_width;
    const double first = parent_fits ? current - _column_width : current;
    const double end = current + (2. * _column_width);
    double offset = _offset;
    if( end > offset + _viewport_width )
        offset = std::min(first, std::ceil((end - _viewport_width) / _column_width) * _column_width);
    offset = std::min(first, offset);
    return std::clamp(offset, 0., std::max(0., document - _viewport_width));
}

// The phases of a scroll event, as NSEvent reports them for a trackpad or Magic Mouse gesture.
// A classic mouse wheel sends events without any phase.
enum class ScrollPhase : unsigned char {
    None,
    MayBegin,
    Began,
    Changed,
    Stationary,
    Ended,
    Cancelled
};

struct ScrollEvent {
    ScrollPhase phase = ScrollPhase::None;
    ScrollPhase momentum = ScrollPhase::None;
    double dx = 0.;
    double dy = 0.;
};

// Decides whether scroll events move the strip of columns (horizontal) or the column under the
// pointer (vertical). A gesture keeps the direction it started with until the next gesture, including
// its momentum, so a slightly diagonal swipe neither jumps between the two nor scrolls both.
class ScrollAxisLock
{
public:
    [[nodiscard]] bool IsHorizontal(const ScrollEvent &_event) noexcept
    {
        if( _event.phase == ScrollPhase::None && _event.momentum == ScrollPhase::None )
            return Dominant(_event) == Axis::Horizontal; // a mouse wheel, every event on its own
        if( _event.phase == ScrollPhase::MayBegin || _event.phase == ScrollPhase::Began )
            m_Axis = Axis::Undecided;
        if( m_Axis == Axis::Undecided && _event.momentum == ScrollPhase::None )
            m_Axis = Dominant(_event);
        return m_Axis == Axis::Horizontal;
    }

private:
    enum class Axis : unsigned char {
        Undecided,
        Horizontal,
        Vertical
    };
    static Axis Dominant(const ScrollEvent &_event) noexcept
    {
        if( _event.dx == 0. && _event.dy == 0. )
            return Axis::Undecided;
        return std::abs(_event.dx) > std::abs(_event.dy) ? Axis::Horizontal : Axis::Vertical;
    }
    Axis m_Axis = Axis::Undecided;
};

} // namespace nc::panel::columns
