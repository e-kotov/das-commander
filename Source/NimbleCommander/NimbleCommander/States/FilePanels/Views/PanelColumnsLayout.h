// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#pragma once

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
#include <span>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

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

// What the view needs to know about a host to decide whether to list folders on it in advance.
enum class HostKind : unsigned char {
    Native,  // the Mac's own file system
    Archive, // an archive, writable or not: it lists from an index in memory
    Other    // FTP, SFTP, WebDAV and the like
};

// Whether the view lists folders on a host before the user opens them: the enclosing folders after a
// jump and the folder under the cursor. _host_and_parents is the host, then the host it is opened
// on and so on. Only the native file system, which lists folders side by side, and archives on it
// (also archives in archives) qualify. Other hosts can serialise their listings: FTP lists through
// one connection under a lock (see NetFTP/Host.cpp) and can't be asked for its cache only, so a
// listing the user didn't ask for could hold up the panel's own navigation. An archive opened from
// such a host counts as that host. There, the columns build up as the user opens folders.
[[nodiscard]] inline bool ListsSpeculatively(std::span<const HostKind> _host_and_parents) noexcept
{
    if( _host_and_parents.empty() )
        return false;
    return std::ranges::all_of(_host_and_parents, [](HostKind _kind) { return _kind != HostKind::Other; });
}

// Where the view last placed the strip of columns itself, to tell when the user has scrolled it
// sideways since. A column loaded later scrolls into view only if the user hasn't, checked when the
// view lays out the strip, so a scroll between the column arriving and its layout counts too.
class StripPlacement
{
public:
    // The view placed the strip at _offset, e.g. to show the current column after a navigation.
    void Placed(double _offset) noexcept { m_Offset = _offset; }

    // Columns were inserted in front and the strip moved from _before by _shift to _after, so the
    // visible columns stay where they are on screen. A strip the user had scrolled stays theirs.
    void Shifted(double _before, double _shift, double _after) noexcept
    {
        m_Offset = MovedByUser(_before) ? m_Offset + _shift : _after;
    }

    [[nodiscard]] bool MovedByUser(double _offset) const noexcept { return std::abs(_offset - m_Offset) >= 0.5; }

private:
    double m_Offset = 0.;
};

// Whether the column after the current one is emptied when the current folder is listed again (a
// refresh: a new listing of the same folder). On a host the view doesn't list speculatively, its rows
// are a snapshot kept from going up, which the refresh may have outdated; it isn't listed again on
// such a host, so the column goes empty until the user opens the folder. Elsewhere it stays.
[[nodiscard]] inline bool
DropsChildOnRelisting(bool _same_folder_relisted, bool _child_shown, bool _child_lists_speculatively) noexcept
{
    return _same_folder_relisted && _child_shown && !_child_lists_speculatively;
}

// Whether the folder _current is the one enclosing _previous: the user went up one level. Either may
// end with slashes, and repeated slashes between a folder and its parent don't count.
[[nodiscard]] inline bool WentUp(std::string_view _previous, std::string_view _current) noexcept
{
    const auto trimmed = [](std::string_view _path) {
        while( _path.size() > 1 && _path.back() == '/' )
            _path.remove_suffix(1);
        return _path;
    };
    const auto previous = trimmed(_previous);
    if( previous.size() <= 1 )
        return false;
    const auto slash = previous.rfind('/');
    return slash != std::string_view::npos && trimmed(previous.substr(0, slash + 1)) == trimmed(_current);
}

// At most this many columns of enclosing folders are shown in front of the current one.
inline constexpr std::size_t MaxAncestorColumns = 12;

// How many enclosing folders to load after arriving at a folder other than by stepping in or out,
// on a host where the view ListsSpeculatively() or not.
[[nodiscard]] inline std::size_t AncestorsToLoad(bool _lists_speculatively) noexcept
{
    return _lists_speculatively ? MaxAncestorColumns : 0;
}

// One enclosing folder to load for the columns in front of the current one.
struct AncestorStep {
    std::string folder;  // the folder to list, with a trailing slash
    std::string below;   // the folder whose column the new one goes in front of, without one
    std::string on_path; // the filename of that folder, the row highlighted in the new column
};

// The enclosing folders of an absolute _directory, nearest first, at most _limit of them. Each is
// shown as soon as it is loaded, in front of the column of the folder it encloses. Repeated slashes
// ("/Users/me//Projects") are dropped between a folder and its parent, like the view's own trimming
// of the paths it compares.
[[nodiscard]] inline std::vector<AncestorStep> AncestorChain(std::string_view _directory, std::size_t _limit)
{
    const auto trimmed = [](std::string_view _path) {
        while( _path.size() > 1 && _path.back() == '/' )
            _path.remove_suffix(1);
        return _path;
    };
    std::vector<AncestorStep> chain;
    std::string_view path = trimmed(_directory);
    while( chain.size() < _limit && path.size() > 1 && path.front() == '/' ) {
        const auto slash = path.rfind('/');
        const auto parent = trimmed(path.substr(0, slash + 1));
        chain.push_back({.folder = parent == "/" ? std::string(parent) : std::string(parent) + "/",
                         .below = std::string(path),
                         .on_path = std::string(path.substr(slash + 1))});
        path = parent;
    }
    return chain;
}

// The background loading of the enclosing folders' columns, one batch at a time: starting a batch
// cancels the previous one. A view that isn't in a window, like a tab in the background, loads
// nothing: its batch is suspended, and Resume() tells, once it is shown again, whether to load the
// columns still missing.
class AncestorBatches
{
public:
    // Starts a batch and returns its number, or nothing while the view is hidden.
    [[nodiscard]] std::optional<std::uint64_t> Start(bool _shown) noexcept
    {
        const auto batch = ++*m_Generation;
        m_Running = _shown;
        m_Suspended = !_shown;
        return _shown ? std::optional{batch} : std::nullopt;
    }

    // Tells a batch running on another thread whether it was cancelled meanwhile.
    [[nodiscard]] std::function<bool()> CancelChecker(std::uint64_t _batch) const
    {
        return [generation = m_Generation, _batch] { return generation->load() != _batch; };
    }

    [[nodiscard]] bool IsCurrent(std::uint64_t _batch) const noexcept { return m_Generation->load() == _batch; }

    // The batch loaded everything it was asked for, or stopped on an error.
    void Finish(std::uint64_t _batch) noexcept
    {
        if( IsCurrent(_batch) )
            m_Running = false;
    }

    // The columns have moved on: nothing to load, now or later.
    void Cancel() noexcept
    {
        ++*m_Generation;
        m_Running = false;
        m_Suspended = false;
    }

    // The view left its window: stops a running batch, to be resumed when it is shown again.
    void Suspend() noexcept
    {
        if( !m_Running )
            return;
        ++*m_Generation;
        m_Running = false;
        m_Suspended = true;
    }

    // The view is shown again: returns whether a batch was cut short or never started.
    [[nodiscard]] bool Resume() noexcept { return std::exchange(m_Suspended, false); }

private:
    std::shared_ptr<std::atomic_uint64_t> m_Generation = std::make_shared<std::atomic_uint64_t>(0);
    bool m_Running = false;
    bool m_Suspended = false;
};

// The column after the current one keeps the rows of the previous folder under the cursor for a
// moment while the next one loads, instead of blinking empty. A click on one of those rows would open
// a folder that is no longer under the cursor, so rows are only opened when the column shows the
// folder requested last. Either path may end with a slash.
[[nodiscard]] inline bool ShowsRequestedFolder(std::string_view _shown, std::string_view _requested) noexcept
{
    const auto trimmed = [](std::string_view _path) {
        while( _path.size() > 1 && _path.back() == '/' )
            _path.remove_suffix(1);
        return _path;
    };
    return !_requested.empty() && trimmed(_shown) == trimmed(_requested);
}

// The listing of the folder under the cursor, for the column after the current one. A view that isn't
// in a window, like a tab in the background, starts none: it remembers that one is needed and, once
// shown, requests the folder under the cursor then, once.
class ChildListingGate
{
public:
    // Whether to start a listing now; while hidden, remembers to request one when shown.
    [[nodiscard]] bool MayStart(bool _shown) noexcept
    {
        m_Needed = !_shown;
        return _shown;
    }

    // The view left its window; _loading tells whether a listing was still on its way (and is
    // cancelled by the caller).
    void Suspend(bool _loading) noexcept { m_Needed = m_Needed || _loading; }

    // No listing needed any more, e.g. the cursor is on a file now.
    void Drop() noexcept { m_Needed = false; }

    // The view is shown again: returns whether to request the folder under the cursor.
    [[nodiscard]] bool Resume() noexcept { return std::exchange(m_Needed, false); }

private:
    bool m_Needed = false;
};

} // namespace nc::panel::columns
