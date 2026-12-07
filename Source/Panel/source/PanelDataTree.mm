// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include <Panel/PanelDataTree.h>
#include <Panel/PanelData.h>
#include <VFS/VFSListingInput.h>
#include <ankerl/unordered_dense.h>
#include <algorithm>
#include <limits>
#include <map>
#include <stdexcept>

namespace nc::panel::data {

bool TreeState::IsExpanded(std::string_view _directory_path) const noexcept
{
    return std::ranges::binary_search(expanded, _directory_path, std::less<>{});
}

static bool IsInside(std::string_view _path, std::string_view _directory) noexcept
{
    // both end with a slash, so a plain prefix check doesn't confuse "/a/b/" with "/a/bc/"
    return _path.size() > _directory.size() && _path.starts_with(_directory);
}

std::vector<std::string> TreeExpandedWith(std::span<const std::string> _expanded, std::string_view _directory)
{
    std::vector<std::string> result(_expanded.begin(), _expanded.end());
    const auto it = std::ranges::lower_bound(result, _directory, std::less<>{});
    if( it == result.end() || *it != _directory )
        result.emplace(it, _directory);
    return result;
}

std::vector<std::string> TreeExpandedWithout(std::span<const std::string> _expanded, std::string_view _directory)
{
    std::vector<std::string> result;
    result.reserve(_expanded.size());
    for( const auto &path : _expanded )
        if( path != _directory && !IsInside(path, _directory) )
            result.emplace_back(path);
    return result;
}

std::string_view TreeParentDirectory(std::string_view _directory) noexcept
{
    // "/a/b/" -> "/a/"
    if( _directory.size() < 2 )
        return {};
    const auto slash = _directory.rfind('/', _directory.size() - 2);
    if( slash == std::string_view::npos )
        return {};
    return _directory.substr(0, slash + 1);
}

std::vector<std::string> TreeExpandedReachable(std::span<const std::string> _expanded, std::string_view _root)
{
    // the sorted order puts every parent before its children
    std::vector<std::string> result;
    result.reserve(_expanded.size());
    for( const auto &path : _expanded ) {
        if( !IsInside(path, _root) )
            continue;
        const auto parent = TreeParentDirectory(path);
        if( parent == _root || std::ranges::binary_search(result, parent, std::less<>{}) )
            result.emplace_back(path);
    }
    return result;
}

std::string TreeChildrenDirectory(const VFSListing &_listing, unsigned _index)
{
    const auto &directory = _listing.Directory(_index);
    const auto filename = _listing.Filename(_index);
    std::string path;
    path.reserve(directory.size() + filename.size() + 1);
    path += directory;
    path += filename;
    path += '/';
    return path;
}

void TreeDropCoveredEntries(std::vector<VFSListingItem> &_items)
{
    ankerl::unordered_dense::set<std::string> folders;
    for( const auto &item : _items )
        if( item && item.IsDir() && !item.IsDotDot() )
            folders.insert(TreeChildrenDirectory(*item.Listing(), item.Index()));
    if( folders.empty() )
        return;
    std::erase_if(_items, [&](const VFSListingItem &_item) {
        if( !_item )
            return false;
        for( std::string_view directory = _item.Directory(); !directory.empty();
             directory = TreeParentDirectory(directory) )
            if( folders.contains(std::string{directory}) )
                return true;
        return false;
    });
}

std::string TreeTopLevelName(std::string_view _root, std::string_view _directory, std::string_view _filename)
{
    if( _directory.size() <= _root.size() || !_directory.starts_with(_root) )
        return std::string{_filename};
    const auto rest = _directory.substr(_root.size());
    return std::string{rest.substr(0, rest.find('/'))};
}

unsigned TreeDepth(std::string_view _root, std::string_view _directory) noexcept
{
    if( _directory.size() <= _root.size() || !_directory.starts_with(_root) )
        return 0;
    return static_cast<unsigned>(std::ranges::count(_directory.substr(_root.size()), '/'));
}

std::vector<unsigned> ArrangeAsTree(const VFSListing &_listing, std::string_view _root, std::vector<unsigned> &_sorted)
{
    // Group the sorted entries by their directory, keeping the sorted order inside each group.
    // The views point into the listing's own strings, which outlive this function.
    ankerl::unordered_dense::map<std::string_view, std::vector<unsigned>> children;
    for( const unsigned index : _sorted )
        children[std::string_view{_listing.Directory(index)}].push_back(index);

    std::vector<unsigned> arranged;
    arranged.reserve(_sorted.size());

    struct Frame {
        const std::vector<unsigned> *entries;
        size_t next;
    };
    std::vector<Frame> stack;
    std::string children_path;
    // Every group is emitted at most once, which also keeps a malformed listing from looping.
    ankerl::unordered_dense::set<std::string_view> visited;

    if( const auto root = children.find(_root); root != children.end() ) {
        stack.push_back(Frame{.entries = &root->second, .next = 0});
        visited.insert(root->first);
    }

    while( !stack.empty() ) {
        Frame &frame = stack.back();
        if( frame.next == frame.entries->size() ) {
            stack.pop_back();
            continue;
        }
        const unsigned index = (*frame.entries)[frame.next++];
        arranged.push_back(index);
        if( !_listing.IsDir(index) || _listing.IsDotDot(index) )
            continue;
        children_path = TreeChildrenDirectory(_listing, index);
        const auto nested = children.find(std::string_view{children_path});
        if( nested == children.end() || visited.contains(nested->first) )
            continue;
        visited.insert(nested->first);
        stack.push_back(Frame{.entries = &nested->second, .next = 0}); // invalidates 'frame'
    }

    std::vector<unsigned> left_out;
    if( arranged.size() != _sorted.size() ) {
        std::vector<bool> emitted(_listing.Count(), false);
        for( const unsigned index : arranged )
            emitted[index] = true;
        for( const unsigned index : _sorted )
            if( !emitted[index] )
                left_out.push_back(index);
        std::ranges::sort(left_out);
    }

    _sorted = std::move(arranged);
    return left_out;
}

// VFSListing::Compose() with the indices doesn't carry the Finder tags over, so they are added here.
static vfs::ListingInput ComposeKeepingTags(const std::vector<VFSListingPtr> &_listings,
                                            const std::vector<std::vector<unsigned>> &_indices)
{
    auto input = VFSListing::Compose(_listings, _indices);
    size_t position = 0;
    for( size_t l = 0; l != _listings.size(); ++l ) {
        const auto &listing = *_listings[l];
        for( const unsigned index : _indices[l] ) {
            if( listing.HasTags(index) ) {
                const auto tags = listing.Tags(index);
                input.tags.emplace(position, std::vector<utility::Tags::Tag>(tags.begin(), tags.end()));
            }
            ++position;
        }
    }
    return input;
}

VFSListingPtr ComposeTreeListing(const VFSListingPtr &_root_listing, std::span<const VFSListingPtr> _children)
{
    if( !_root_listing )
        throw std::invalid_argument("ComposeTreeListing: no root listing");

    std::vector<VFSListingPtr> listings;
    std::vector<std::vector<unsigned>> indices;
    listings.reserve(_children.size() + 1);
    indices.reserve(_children.size() + 1);

    const auto add = [&](const VFSListingPtr &_listing, bool _with_dot_dot) {
        std::vector<unsigned> taken;
        taken.reserve(_listing->Count());
        for( unsigned i = 0, e = _listing->Count(); i != e; ++i )
            if( _with_dot_dot || !_listing->IsDotDot(i) )
                taken.push_back(i);
        listings.push_back(_listing);
        indices.push_back(std::move(taken));
    };

    add(_root_listing, true);
    for( const auto &child : _children ) {
        if( !child )
            throw std::invalid_argument("ComposeTreeListing: no child listing");
        if( child->Count() != 0 && _root_listing->Count() != 0 && child->Host(0) != _root_listing->Host(0) )
            throw std::invalid_argument("ComposeTreeListing: the listings come from different hosts");
        add(child, false);
    }

    auto input = ComposeKeepingTags(listings, indices);
    return VFSListing::Build(std::move(input));
}

// The model's part of the expandable folders. It lives here rather than in PanelData.mm to keep the
// inherited file close to the upstream one.

const TreeState &Model::Tree() const noexcept
{
    return m_Tree;
}

void Model::SetTreeEnabled(bool _enabled)
{
    if( !_enabled && IsTreeComposed() ) // turning the mode off collapses everything
        ReLoadTree(TreeListingWithout(m_Listing, m_Tree.root, std::vector<std::string>{}), {});
    m_Tree.enabled = _enabled;
}

bool Model::IsTreeComposed() const noexcept
{
    return m_Tree.enabled && !m_Tree.root.empty() && !m_Tree.expanded.empty() && m_Type == PanelType::Directory &&
           m_Listing && !m_Listing->HasCommonDirectory() && m_Listing->HasCommonHost();
}

void Model::ReLoadTree(const VFSListingPtr &_listing, std::vector<std::string> _expanded)
{
    if( !_listing )
        throw std::logic_error("Model::ReLoadTree: listing can't be nullptr");
    if( !m_Tree.enabled || m_Tree.root.empty() || m_Type != PanelType::Directory )
        throw std::logic_error("Model::ReLoadTree: the panel doesn't show an expandable directory");
    auto snapshot = SnapshotForReload();
    snapshot.tree.expanded = std::move(_expanded);
    snapshot.allow_mixed_uniformity = true; // expanding the first folder or collapsing the last one
    InstallLoad(PrepareReload(_listing, std::move(snapshot)));
}

void Model::InstallTree(TreeState &&_tree)
{
    const bool enabled = m_Tree.enabled; // the user's choice is not a part of a listing
    m_Tree = std::move(_tree);
    m_Tree.enabled = enabled;
    const bool directory = m_Type == PanelType::Directory && m_Listing && m_Listing->HasCommonHost();
    if( directory && m_Listing->HasCommonDirectory() ) {
        // a plain listing of a directory, whatever was expanded before
        m_Tree.root = m_Listing->Directory();
        m_Tree.expanded.clear();
    }
    else if( !directory || !IsTreeComposed() ) {
        // a temporary panel shows no directory, and a composed listing needs its expanded folders
        m_Tree.root.clear();
        m_Tree.expanded.clear();
    }
}

void Model::KeepTreeAncestorsOfFilteredEntries()
{
    // A text filter (the quick search) keeps the matching entries of the expanded folders together
    // with the folders they are in, even when the names of these folders don't match. The other
    // filtering, e.g. of hidden files, still hides a folder with all its contents.
    if( !IsTreeComposed() || !m_HardFiltering.text.IsFiltering() )
        return;

    // the views point into the listing's own strings
    ankerl::unordered_dense::set<std::string_view> needed;
    for( const unsigned index : m_EntriesByCustomSort )
        for( std::string_view directory = m_Listing->Directory(index); directory.size() > m_Tree.root.size();
             directory = TreeParentDirectory(directory) )
            if( !needed.emplace(directory).second )
                break; // its parents are already there
    if( needed.empty() )
        return;

    bool added = false;
    HardFilter without_text = m_HardFiltering;
    without_text.text = TextualFilter::NoFilter();
    QuickSearchHighlight unused;
    for( unsigned i = 0, e = m_Listing->Count(); i != e; ++i ) {
        if( m_VolatileData[i].is_shown() || !m_Listing->IsDir(i) || m_Listing->IsDotDot(i) )
            continue;
        if( !needed.contains(TreeChildrenDirectory(*m_Listing, i)) )
            continue;
        if( !without_text.IsValidItem(m_Listing->Item(i), unused) )
            continue;
        m_VolatileData[i].toggle_shown(true);
        m_EntriesByCustomSort.push_back(i);
        added = true;
    }
    if( added ) // back to the raw order, which is what the sort starts from (and keeps without a sort mode)
        std::ranges::sort(m_EntriesByCustomSort);
}

bool Model::ArrangeSortedAsTree()
{
    if( !IsTreeComposed() )
        return false;

    const auto left_out = ArrangeAsTree(*m_Listing, m_Tree.root, m_EntriesByCustomSort);
    for( const unsigned index : left_out ) {
        // the parent folder is filtered out - so are its contents, and nothing hidden stays selected
        m_VolatileData[index].toggle_shown(false);
        m_VolatileData[index].toggle_selected(false);
    }

    const size_t size = m_Listing->Count();
    m_ReverseToCustomSort.resize(size);
    std::ranges::fill(m_ReverseToCustomSort, std::numeric_limits<unsigned>::max());
    for( unsigned i = 0, e = static_cast<unsigned>(m_EntriesByCustomSort.size()); i != e; ++i )
        m_ReverseToCustomSort[m_EntriesByCustomSort[i]] = i;
    return true;
}

int TreeSortPositionForPath(const Model &_data, std::string_view _directory, std::string_view _filename)
{
    const auto &listing = _data.Listing();
    for( const unsigned raw : _data.RawIndicesForName(_filename) )
        if( listing.Directory(raw) == _directory )
            return _data.SortedIndexForRawIndex(static_cast<int>(raw));
    return -1;
}

int TreeSortPositionNearPath(const Model &_data, std::string_view _directory, std::string_view _filename)
{
    while( true ) {
        if( const int position = TreeSortPositionForPath(_data, _directory, _filename); position >= 0 )
            return position;
        // "/a/b/" and "x" -> "/a/" and "b"
        const auto parent = TreeParentDirectory(_directory);
        if( parent.empty() )
            return -1;
        _filename = _directory.substr(parent.size(), _directory.size() - parent.size() - 1);
        _directory = parent;
    }
}

static std::string ChildrenDirectoryOf(const VFSListingItem &_item)
{
    return TreeChildrenDirectory(*_item.Listing(), _item.Index());
}

static bool IsExpandableFolder(const VFSListingItem &_item) noexcept
{
    return _item && _item.IsDir() && !_item.IsDotDot();
}

// The position of the folder that lists the entry, -1 for the root's own entries.
static int EnclosingFolderPosition(const Model &_data, const VFSListingItem &_item)
{
    const std::string_view directory = _item.Directory();
    if( directory == _data.Tree().root )
        return -1;
    const auto parent = TreeParentDirectory(directory);
    if( parent.empty() )
        return -1;
    const auto name = directory.substr(parent.size(), directory.size() - parent.size() - 1);
    return TreeSortPositionForPath(_data, parent, name);
}

TreeCommand TreeCommandForKey(const Model &_data, int _cursor_position, TreeKey _key)
{
    const auto item = _data.EntryAtSortPosition(_cursor_position);
    if( !item || item.IsDotDot() )
        return {};

    const auto &tree = _data.Tree();
    const bool folder = IsExpandableFolder(item);
    const std::string children = folder ? ChildrenDirectoryOf(item) : std::string{};
    const bool expanded = folder && tree.IsExpanded(children);

    switch( _key ) {
        case TreeKey::Right:
            if( !folder )
                return {};
            if( !expanded )
                return {.kind = TreeCommand::Kind::Expand, .directory = children};
            if( const auto next = _data.EntryAtSortPosition(_cursor_position + 1);
                next && next.Directory() == children )
                return {.kind = TreeCommand::Kind::Focus, .position = _cursor_position + 1};
            return {}; // an expanded empty folder
        case TreeKey::ExpandAll:
            if( !folder )
                return {};
            return {.kind = TreeCommand::Kind::ExpandAll, .directory = children};
        case TreeKey::Left:
            if( expanded )
                return {.kind = TreeCommand::Kind::Collapse, .directory = children};
            if( const int enclosing = EnclosingFolderPosition(_data, item); enclosing >= 0 )
                return {.kind = TreeCommand::Kind::Focus, .position = enclosing};
            return {};
        case TreeKey::CollapseAll:
            if( expanded )
                return {.kind = TreeCommand::Kind::Collapse, .directory = children};
            if( item.Directory() != tree.root && tree.IsExpanded(item.Directory()) )
                return {.kind = TreeCommand::Kind::Collapse, .directory = item.Directory()};
            return {};
    }
    return {};
}

TreeCommand TreeCommandForDisclosureClick(const Model &_data, int _position, bool _all)
{
    const auto item = _data.EntryAtSortPosition(_position);
    if( !IsExpandableFolder(item) )
        return {};
    auto children = ChildrenDirectoryOf(item);
    if( _data.Tree().IsExpanded(children) )
        return {.kind = TreeCommand::Kind::Collapse, .directory = std::move(children)};
    return {.kind = _all ? TreeCommand::Kind::ExpandAll : TreeCommand::Kind::Expand, .directory = std::move(children)};
}

static bool ListsDirectory(const VFSListing &_listing, std::string_view _filename)
{
    for( unsigned i = 0, e = _listing.Count(); i != e; ++i )
        if( _listing.Filename(i) == _filename )
            return _listing.IsDir(i) && !_listing.IsDotDot(i);
    return false;
}

std::expected<TreeBuildResult, Error> BuildTreeListing(VFSHost &_host,
                                                       std::string_view _root,
                                                       std::span<const std::string> _expanded,
                                                       std::span<const std::string> _expand_all,
                                                       unsigned long _fetch_flags,
                                                       const VFSCancelChecker &_cancel_checker,
                                                       const TreeBuildLimits &_limits)
{
    const auto cancelled = [&] { return _cancel_checker && _cancel_checker(); };

    const std::string root{_root};
    auto root_listing = _host.FetchDirectoryListing(root, _fetch_flags, _cancel_checker);
    if( !root_listing )
        return std::unexpected(root_listing.error());
    if( cancelled() )
        return std::unexpected(Error{Error::POSIX, ECANCELED});

    // The folders that were listed, by path. A parent is always listed before its children: the
    // requested folders are processed in their sorted order, where a parent precedes its
    // children, and ExpandAll appends the children of a folder only after listing it.
    std::map<std::string, VFSListingPtr, std::less<>> listed;
    size_t entries = (*root_listing)->Count();
    size_t expanded_all = 0;
    bool truncated = false;

    std::vector<std::string> todo = TreeExpandedReachable(_expanded, root);
    for( const auto &directory : _expand_all )
        todo = TreeExpandedWith(todo, directory);

    const auto inside_expand_all = [&](std::string_view _directory) {
        return std::ranges::any_of(_expand_all, [&](const std::string &_top) { return _directory.starts_with(_top); });
    };

    for( size_t i = 0; i < todo.size(); ++i ) {
        if( cancelled() )
            return std::unexpected(Error{Error::POSIX, ECANCELED});
        const std::string directory = todo[i]; // 'todo' can grow below
        if( listed.contains(directory) )
            continue;
        const auto parent = TreeParentDirectory(directory);
        const VFSListing *parent_listing = nullptr;
        if( parent == root )
            parent_listing = root_listing->get();
        else if( const auto it = listed.find(parent); it != listed.end() )
            parent_listing = it->second.get();
        if( parent_listing == nullptr )
            continue; // its parent is collapsed, gone, or was not reached
        const auto name = std::string_view{directory}.substr(parent.size(), directory.size() - parent.size() - 1);
        if( !ListsDirectory(*parent_listing, name) )
            continue; // the folder was removed or renamed
        const bool automatic = inside_expand_all(directory) && !std::ranges::binary_search(_expanded, directory) &&
                               !std::ranges::binary_search(_expand_all, directory);
        if( automatic && (expanded_all >= _limits.max_expanded || entries >= _limits.max_entries) ) {
            truncated = true;
            continue;
        }
        auto listing = _host.FetchDirectoryListing(directory, _fetch_flags, _cancel_checker);
        if( cancelled() )
            return std::unexpected(Error{Error::POSIX, ECANCELED});
        if( !listing )
            continue; // e.g. no permission - the folder just stays collapsed
        if( automatic )
            ++expanded_all;
        entries += (*listing)->Count();
        if( inside_expand_all(directory) ) {
            const auto &l = **listing;
            for( unsigned j = 0, e = l.Count(); j != e; ++j )
                if( l.IsDir(j) && !l.IsDotDot(j) && !l.IsSymlink(j) )
                    todo.emplace_back(TreeChildrenDirectory(l, j));
        }
        listed.emplace(directory, std::move(*listing));
    }

    TreeBuildResult result;
    result.truncated = truncated;
    if( listed.empty() ) {
        result.listing = std::move(*root_listing);
        return result;
    }
    std::vector<VFSListingPtr> children;
    children.reserve(listed.size());
    for( auto &[directory, listing] : listed ) {
        result.expanded.push_back(directory);
        children.push_back(std::move(listing));
    }
    result.listing = ComposeTreeListing(*root_listing, children);
    return result;
}

VFSListingPtr TreeListingWithout(const VFSListingPtr &_listing,
                                 std::string_view _root,
                                 std::span<const std::string> _remaining_expanded)
{
    if( !_listing )
        throw std::invalid_argument("TreeListingWithout: no listing");
    std::vector<unsigned> kept;
    kept.reserve(_listing->Count());
    for( unsigned i = 0, e = _listing->Count(); i != e; ++i ) {
        const std::string_view directory = _listing->Directory(i);
        if( directory == _root || std::ranges::binary_search(_remaining_expanded, directory, std::less<>{}) )
            kept.push_back(i);
    }
    auto input = ComposeKeepingTags({_listing}, {std::move(kept)});
    if( _remaining_expanded.empty() ) {
        // back to a plain listing of the root
        input.directories.reset(base::variable_container<>::type::common);
        input.directories.insert(0, std::string{_root});
    }
    return VFSListing::Build(std::move(input));
}

} // namespace nc::panel::data
