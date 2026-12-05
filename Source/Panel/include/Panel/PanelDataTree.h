// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#pragma once

#include <VFS/VFS.h>
#include <Base/Error.h>
#include <expected>
#include <span>
#include <string>
#include <string_view>
#include <vector>

// Expandable folders ("tree view") in the List presentation.
//
// A panel with expandable folders keeps showing its directory as a plain listing while nothing is
// expanded. Expanding a folder makes the panel show one composed listing: the entries of the root
// directory followed by the entries of every expanded folder. The listing has a single host and
// per-entry directories, and the model arranges its sorted order depth-first, so that every
// expanded folder is followed by its own contents, sorted with the panel's sort mode.
// While the listing is composed the panel keeps acting as its root directory.

namespace nc::panel::data {

class Model;

struct TreeState {
    // The user's choice for this panel: whether the folders can be expanded.
    bool enabled = false;

    // The directory the panel shows, with a trailing slash. Empty when the panel shows no
    // directory, e.g. a temporary panel.
    std::string root;

    // The expanded folders as absolute paths with a trailing slash, sorted and unique.
    // Non-empty only while the panel shows a composed listing.
    std::vector<std::string> expanded;

    [[nodiscard]] bool IsExpanded(std::string_view _directory_path) const noexcept;

    bool operator==(const TreeState &) const = default;
};

// Returns the expanded set with '_directory' added (sorted, unique).
[[nodiscard]] std::vector<std::string> TreeExpandedWith(std::span<const std::string> _expanded,
                                                        std::string_view _directory);

// Returns the expanded set without '_directory' and without every folder inside it.
[[nodiscard]] std::vector<std::string> TreeExpandedWithout(std::span<const std::string> _expanded,
                                                           std::string_view _directory);

// Returns the expanded set without the folders that are not reachable from '_root': a folder is
// kept only when its parent is '_root' or another kept folder.
[[nodiscard]] std::vector<std::string> TreeExpandedReachable(std::span<const std::string> _expanded,
                                                             std::string_view _root);

// The path, with a trailing slash, under which the contents of the directory entry '_index' are
// listed in a composed listing.
[[nodiscard]] std::string TreeChildrenDirectory(const VFSListing &_listing, unsigned _index);

// The number of levels '_directory' is below '_root', i.e. 0 for the root's own entries.
[[nodiscard]] unsigned TreeDepth(std::string_view _root, std::string_view _directory) noexcept;

// Rearranges '_sorted' (raw indices of '_listing', already sorted with the panel's sort mode) into
// the depth-first tree order: the entries of '_root' in their sorted order, each folder followed
// by its own entries. Entries whose parent folder is not part of the result (e.g. because it is
// filtered out) are left out. Returns the raw indices that were left out, in ascending order.
std::vector<unsigned> ArrangeAsTree(const VFSListing &_listing, std::string_view _root, std::vector<unsigned> &_sorted);

// Composes the listing shown while folders are expanded: all entries of '_root_listing' followed
// by the entries of '_children' without their ".." entries. All the listings must come from the
// same host. The result always has per-entry directories and a single common host.
// Throws on invalid input.
[[nodiscard]] VFSListingPtr ComposeTreeListing(const VFSListingPtr &_root_listing,
                                               std::span<const VFSListingPtr> _children);

// The sorted position of the entry '_filename' in '_directory' (with a trailing slash), or -1.
// Unlike Model::SortedIndexForName() this tells apart the entries with the same name that a
// composed listing has in different folders.
[[nodiscard]] int TreeSortPositionForPath(const Model &_data, std::string_view _directory, std::string_view _filename);

// Same as TreeSortPositionForPath(), but when the entry is not shown falls back to the closest
// shown folder that contains it, e.g. to the folder that was collapsed. Returns -1 if neither is
// shown.
[[nodiscard]] int TreeSortPositionNearPath(const Model &_data, std::string_view _directory, std::string_view _filename);

// The name of the root's own entry that is or contains the entry '_filename' of '_directory', e.g.
// "a" for "/r/", "/r/a/b/" and "x". Returns '_filename' for the root's own entries.
[[nodiscard]] std::string
TreeTopLevelName(std::string_view _root, std::string_view _directory, std::string_view _filename);

// Leaves out the entries that are inside a folder that is itself in '_items', keeping the order.
// An operation on a selected folder covers its contents already; acting on both would e.g. copy
// a nested file twice or fail to delete it after its folder is gone.
void TreeDropCoveredEntries(std::vector<VFSListingItem> &_items);

// "/a/b/" -> "/a/", "/" -> "".
[[nodiscard]] std::string_view TreeParentDirectory(std::string_view _directory) noexcept;

// What a key press does in a panel with expandable folders, decided from the model alone.
enum class TreeKey : unsigned char {
    Right,      // expand a folder, or step into an expanded one
    Left,       // collapse a folder, or step out to the folder that contains the entry
    ExpandAll,  // expand a folder and everything inside it
    CollapseAll // collapse a folder with everything inside it, or the folder that contains the entry
};

struct TreeCommand {
    enum class Kind : unsigned char {
        None,
        Expand,
        ExpandAll,
        Collapse, // the cursor then lands on the entry itself or on the collapsed folder
        Focus
    };
    Kind kind = Kind::None;
    std::string directory; // the folder to expand or collapse, with a trailing slash
    int position = -1;     // the sorted position to move the cursor to
    bool operator==(const TreeCommand &) const = default;
};

[[nodiscard]] TreeCommand TreeCommandForKey(const Model &_data, int _cursor_position, TreeKey _key);

// The same for a click on the disclosure triangle of the entry at '_position'.
[[nodiscard]] TreeCommand TreeCommandForDisclosureClick(const Model &_data, int _position, bool _all);

// Limits that keep a recursive expansion of a huge directory tree bounded.
struct TreeBuildLimits {
    size_t max_expanded = 1'000;  // folders expanded by ExpandAll
    size_t max_entries = 100'000; // entries in the composed listing before ExpandAll stops
};

struct TreeBuildResult {
    VFSListingPtr listing;             // composed, or the plain root listing when nothing is expanded
    std::vector<std::string> expanded; // the folders that were actually listed, sorted
    bool truncated = false;            // ExpandAll stopped at a limit
};

// Both '_expanded' and '_expand_all' have to be sorted.
// Fetches '_root' and every folder of '_expanded' that is still reachable from it (its parent is
// expanded and still lists it as a directory), plus, for each folder in '_expand_all', every
// directory inside it that isn't a symbolic link, within '_limits'. Folders that can't be listed
// any more are dropped. Fails only when '_root' itself can't be listed or on cancellation.
[[nodiscard]] std::expected<TreeBuildResult, Error> BuildTreeListing(VFSHost &_host,
                                                                     std::string_view _root,
                                                                     std::span<const std::string> _expanded,
                                                                     std::span<const std::string> _expand_all,
                                                                     unsigned long _fetch_flags,
                                                                     const VFSCancelChecker &_cancel_checker,
                                                                     const TreeBuildLimits &_limits = {});

// Drops the contents of the folders that are no longer expanded from a composed listing, without
// touching the filesystem. Returns a plain listing of '_root' when '_remaining_expanded' is empty.
[[nodiscard]] VFSListingPtr TreeListingWithout(const VFSListingPtr &_listing,
                                               std::string_view _root,
                                               std::span<const std::string> _remaining_expanded);

} // namespace nc::panel::data
