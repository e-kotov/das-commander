// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include <sys/dirent.h>
#include <VFS/VFS.h>
#include <VFS/VFSListingInput.h>
#include "PanelData.h"
#include "PanelDataTree.h"
#include "PanelDataItemVolatileData.h"
#include "CursorBackup.h"
#include "PanelDataSelection.h"
#include "Tests.h"
#include <filesystem>
#include <fstream>

#define PREFIX "PanelDataTree "

namespace PanelDataTreeTests {

using namespace nc;
using namespace nc::base;
using namespace nc::panel;
using namespace nc::panel::data;

struct Entry {
    Entry(std::string _name, bool _is_directory = false, uint64_t _size = 0)
        : name(std::move(_name)), is_directory(_is_directory), size(_size)
    {
    }
    std::string name;
    bool is_directory = false;
    uint64_t size = 0;
};

static VFSListingPtr MakeListing(const std::string &_directory,
                                 const std::vector<Entry> &_entries,
                                 const VFSHostPtr &_host = VFSHost::DummyHost())
{
    vfs::ListingInput l;
    l.directories.reset(variable_container<>::type::common);
    l.directories[0] = _directory;
    l.hosts.reset(variable_container<>::type::common);
    l.hosts[0] = _host;
    l.sizes.reset(variable_container<>::type::dense);
    for( size_t i = 0; i != _entries.size(); ++i ) {
        const auto &e = _entries[i];
        l.filenames.emplace_back(e.name);
        l.unix_modes.emplace_back(e.is_directory ? (S_IRUSR | S_IWUSR | S_IFDIR) : (S_IRUSR | S_IWUSR | S_IFREG));
        l.unix_types.emplace_back(e.is_directory ? DT_DIR : DT_REG);
        l.sizes.insert(i, e.size);
    }
    return VFSListing::Build(std::move(l));
}

// "/r/" with "..", two folders and a file; "/r/a/" with two files; "/r/b/" with a folder and a
// file named like a file in "/r/a/"; "/r/b/c/" with a single file.
struct Fixture {
    VFSListingPtr root = MakeListing("/r/", {{"..", true}, {"b", true}, {"z.txt", false, 5}, {"a", true}});
    VFSListingPtr a = MakeListing("/r/a/", {{"..", true}, {"a2.txt", false, 2}, {"same.txt", false, 1}});
    VFSListingPtr b = MakeListing("/r/b/", {{"..", true}, {"same.txt", false, 3}, {"c", true}});
    VFSListingPtr c = MakeListing("/r/b/c/", {{"..", true}, {"deep.txt", false, 4}});

    Model data;

    Fixture()
    {
        data.SetTreeEnabled(true);
        data.Load(root, Model::PanelType::Directory);
    }

    [[nodiscard]] VFSListingPtr Compose(std::vector<VFSListingPtr> _children) const
    {
        return ComposeTreeListing(root, _children);
    }

    // "directory/filename" of every shown entry, in the shown order
    [[nodiscard]] std::vector<std::string> Shown() const
    {
        std::vector<std::string> result;
        for( int i = 0, e = data.SortedEntriesCount(); i != e; ++i ) {
            const auto item = data.EntryAtSortPosition(i);
            result.emplace_back(item.Directory() + std::string{item.Filename()});
        }
        return result;
    }

    void ExpandAll() { data.ReLoadTree(Compose({a, b, c}), {"/r/a/", "/r/b/", "/r/b/c/"}); }
};

TEST_CASE(PREFIX "a plain directory is not composed and keeps its root")
{
    Fixture f;
    CHECK(!f.data.IsTreeComposed());
    CHECK(f.data.Tree().enabled);
    CHECK(f.data.Tree().root == "/r/");
    CHECK(f.data.Tree().expanded.empty());
    CHECK(f.Shown() == std::vector<std::string>{"/r/..", "/r/a", "/r/b", "/r/z.txt"});
}

TEST_CASE(PREFIX "expanded folders are followed by their own sorted contents")
{
    Fixture f;
    f.ExpandAll();
    REQUIRE(f.data.IsTreeComposed());
    CHECK(f.Shown() == std::vector<std::string>{"/r/..",
                                                "/r/a",
                                                "/r/a/a2.txt",
                                                "/r/a/same.txt",
                                                "/r/b",
                                                "/r/b/c",
                                                "/r/b/c/deep.txt",
                                                "/r/b/same.txt",
                                                "/r/z.txt"});
    CHECK(f.data.Tree().expanded == std::vector<std::string>{"/r/a/", "/r/b/", "/r/b/c/"});
}

TEST_CASE(PREFIX "a composed panel still answers as its root directory")
{
    Fixture f;
    f.ExpandAll();
    CHECK(f.data.DirectoryPathWithTrailingSlash() == "/r/");
    CHECK(f.data.DirectoryPathWithoutTrailingSlash() == "/r");
    CHECK(f.data.DirectoryPathShort() == "r");
    CHECK(f.data.VerboseDirectoryFullPath().ends_with("/r/"));
    CHECK(f.data.Host() == VFSHost::DummyHost());
    CHECK(f.data.Type() == Model::PanelType::Directory);
    // the listing itself is not uniform - the per-entry paths are the real ones
    CHECK(!f.data.Listing().IsUniform());
    CHECK(f.data.Listing().HasCommonHost());
}

TEST_CASE(PREFIX "changing the sort mode keeps the tree order")
{
    Fixture f;
    f.ExpandAll();
    auto mode = f.data.SortMode();
    mode.sort = SortMode::SortByNameRev;
    f.data.SetSortMode(mode);
    CHECK(f.Shown() == std::vector<std::string>{"/r/..",
                                                "/r/b",
                                                "/r/b/c",
                                                "/r/b/c/deep.txt",
                                                "/r/b/same.txt",
                                                "/r/a",
                                                "/r/a/same.txt",
                                                "/r/a/a2.txt",
                                                "/r/z.txt"});

    mode.sort = SortMode::SortBySize; // larger first
    f.data.SetSortMode(mode);
    CHECK(f.Shown() == std::vector<std::string>{"/r/..",
                                                "/r/a",
                                                "/r/a/a2.txt",
                                                "/r/a/same.txt",
                                                "/r/b",
                                                "/r/b/c",
                                                "/r/b/c/deep.txt",
                                                "/r/b/same.txt",
                                                "/r/z.txt"});

    mode.sort = SortMode::SortNoSort;
    f.data.SetSortMode(mode);
    CHECK(f.Shown() == std::vector<std::string>{"/r/..",
                                                "/r/b",
                                                "/r/b/same.txt",
                                                "/r/b/c",
                                                "/r/b/c/deep.txt",
                                                "/r/z.txt",
                                                "/r/a",
                                                "/r/a/a2.txt",
                                                "/r/a/same.txt"});
    // the reverse index matches the tree order
    for( int i = 0, e = f.data.SortedEntriesCount(); i != e; ++i )
        CHECK(f.data.SortedIndexForRawIndex(f.data.RawIndexForSortIndex(i)) == i);
}

TEST_CASE(PREFIX "selection survives expanding and collapsing")
{
    Fixture f;
    f.data.CustomFlagsSelectSorted(f.data.SortedIndexForName("z.txt"), true);
    f.data.ReLoadTree(f.Compose({f.a}), {"/r/a/"});
    REQUIRE(f.data.IsTreeComposed());
    CHECK(f.data.Stats().selected_entries_amount == 1);
    CHECK(f.data.VolatileDataAtSortPosition(TreeSortPositionForPath(f.data, "/r/", "z.txt")).is_selected());

    f.data.CustomFlagsSelectSorted(TreeSortPositionForPath(f.data, "/r/a/", "same.txt"), true);
    CHECK(f.data.Stats().selected_entries_amount == 2);

    // expanding another folder keeps both
    f.data.ReLoadTree(f.Compose({f.a, f.b}), {"/r/a/", "/r/b/"});
    CHECK(f.data.Stats().selected_entries_amount == 2);
    CHECK(f.data.VolatileDataAtSortPosition(TreeSortPositionForPath(f.data, "/r/a/", "same.txt")).is_selected());
    CHECK(!f.data.VolatileDataAtSortPosition(TreeSortPositionForPath(f.data, "/r/b/", "same.txt")).is_selected());

    // collapsing everything goes back to the plain listing and keeps the root's selection
    f.data.ReLoadTree(f.root, {});
    CHECK(!f.data.IsTreeComposed());
    CHECK(f.data.Listing().IsUniform());
    CHECK(f.data.Tree().expanded.empty());
    CHECK(f.data.Stats().selected_entries_amount == 1);
    CHECK(f.data.VolatileDataAtSortPosition(f.data.SortedIndexForName("z.txt")).is_selected());
}

TEST_CASE(PREFIX "contents of a hidden folder are hidden and deselected")
{
    Fixture f;
    const auto root = MakeListing("/r/", {{"..", true}, {".h", true}, {"v", false}});
    const auto hidden = MakeListing("/r/.h/", {{"..", true}, {"inner", false}});
    f.data.Load(root, Model::PanelType::Directory);
    f.data.ReLoadTree(ComposeTreeListing(root, std::vector<VFSListingPtr>{hidden}), {"/r/.h/"});
    REQUIRE(f.data.SortedEntriesCount() == 4);
    const int inner = TreeSortPositionForPath(f.data, "/r/.h/", "inner");
    REQUIRE(inner == 2);
    f.data.CustomFlagsSelectSorted(inner, true);
    REQUIRE(f.data.Stats().selected_entries_amount == 1);

    auto filter = f.data.HardFiltering();
    filter.show_hidden = false;
    f.data.SetHardFiltering(filter);
    CHECK(f.Shown() == std::vector<std::string>{"/r/..", "/r/v"});
    CHECK(f.data.Stats().selected_entries_amount == 0);
    CHECK(f.data.SelectedEntriesUnsorted().empty());
}

TEST_CASE(PREFIX "a new directory or a temporary listing ends the composed state")
{
    Fixture f;
    f.ExpandAll();
    f.data.Load(f.a, Model::PanelType::Directory);
    CHECK(!f.data.IsTreeComposed());
    CHECK(f.data.Tree().root == "/r/a/");
    CHECK(f.data.Tree().expanded.empty());
    CHECK(f.data.Tree().enabled);

    f.data.Load(f.root, Model::PanelType::Directory);
    f.ExpandAll();
    REQUIRE(f.data.IsTreeComposed());
    f.data.Load(f.Compose({f.a}), Model::PanelType::Temporary);
    CHECK(!f.data.IsTreeComposed());
    CHECK(f.data.Tree().root.empty());
    CHECK(f.data.DirectoryPathWithTrailingSlash().empty());
}

TEST_CASE(PREFIX "turning the mode off collapses everything")
{
    Fixture f;
    f.ExpandAll();
    f.data.CustomFlagsSelectSorted(TreeSortPositionForPath(f.data, "/r/", "z.txt"), true);
    f.data.SetTreeEnabled(false);
    CHECK(!f.data.IsTreeComposed());
    CHECK(f.data.Listing().IsUniform());
    CHECK(f.data.DirectoryPathWithTrailingSlash() == "/r/");
    CHECK(f.Shown() == std::vector<std::string>{"/r/..", "/r/a", "/r/b", "/r/z.txt"});
    CHECK(f.data.Stats().selected_entries_amount == 1);
}

TEST_CASE(PREFIX "with the mode off a composed reload is rejected")
{
    Fixture f;
    f.data.SetTreeEnabled(false);
    CHECK_THROWS(f.data.ReLoadTree(f.Compose({f.a}), {"/r/a/"}));
}

TEST_CASE(PREFIX "a plain reload still rejects mixing uniform and non-uniform listings")
{
    for( const bool enabled : {false, true} ) {
        Model data;
        data.SetTreeEnabled(enabled);
        const auto root = MakeListing("/r/", {{"..", true}, {"a", true}});
        const auto a = MakeListing("/r/a/", {{"..", true}, {"x", false}});
        data.Load(root, Model::PanelType::Directory);
        CHECK_THROWS(data.ReLoad(ComposeTreeListing(root, std::vector<VFSListingPtr>{a})));
    }
}

TEST_CASE(PREFIX "the cursor stays on the same entry when names repeat in several folders")
{
    Fixture f;
    f.ExpandAll();
    const int cursor = TreeSortPositionForPath(f.data, "/r/b/", "same.txt");
    REQUIRE(cursor >= 0);
    REQUIRE(f.data.SortedIndexForName("same.txt") != cursor); // a name lookup would pick the other one
    const CursorBackup backup{cursor, f.data};
    auto mode = f.data.SortMode();
    mode.sort = SortMode::SortByNameRev;
    f.data.SetSortMode(mode);
    const int restored = backup.RestoredCursorPosition();
    CHECK(f.data.EntryAtSortPosition(restored).Directory() == "/r/b/");
    CHECK(f.data.EntryAtSortPosition(restored).Filename() == "same.txt");
}

TEST_CASE(PREFIX "the cursor moves to the collapsed folder")
{
    Fixture f;
    f.ExpandAll();
    const CursorBackup backup{TreeSortPositionForPath(f.data, "/r/b/c/", "deep.txt"), f.data};
    f.data.ReLoadTree(f.Compose({f.a}), {"/r/a/"});
    const int restored = backup.RestoredCursorPosition();
    CHECK(f.data.EntryAtSortPosition(restored).Directory() == "/r/");
    CHECK(f.data.EntryAtSortPosition(restored).Filename() == "b");
}

TEST_CASE(PREFIX "ComposeTreeListing")
{
    Fixture f;
    const auto composed = f.Compose({f.a, f.c});
    REQUIRE(composed->Count() == 4 + 2 + 1);
    CHECK(composed->HasCommonHost());
    CHECK(!composed->HasCommonDirectory());
    unsigned dot_dots = 0;
    for( unsigned i = 0; i != composed->Count(); ++i )
        dot_dots += composed->IsDotDot(i) ? 1 : 0;
    CHECK(dot_dots == 1);
    CHECK(composed->Directory(0) == "/r/");
    CHECK(composed->Directory(4) == "/r/a/");

    const auto other_host = std::make_shared<VFSHost>("other", nullptr, "other");
    const auto foreign = MakeListing("/r/a/", {{"..", true}, {"x", false}}, other_host);
    CHECK_THROWS(f.Compose({foreign}));
}

TEST_CASE(PREFIX "ArrangeAsTree reports the entries whose folder is not shown")
{
    Fixture f;
    const auto composed = f.Compose({f.a, f.b, f.c});
    // leave the "/r/b" folder out, its contents and the nested folder's contents go too
    std::vector<unsigned> sorted;
    for( unsigned i = 0; i != composed->Count(); ++i )
        if( !(composed->Directory(i) == "/r/" && composed->Filename(i) == "b") )
            sorted.push_back(i);
    const auto left_out = ArrangeAsTree(*composed, "/r/", sorted);
    CHECK(left_out.size() == 3);
    for( const unsigned i : left_out )
        CHECK(composed->Directory(i).starts_with("/r/b/"));
    CHECK(sorted.size() == 5); // the root without "b", and the contents of "a"
}

TEST_CASE(PREFIX "expanded set helpers")
{
    const std::vector<std::string> expanded{"/r/a/", "/r/a/x/", "/r/ab/", "/r/b/"};
    CHECK(TreeExpandedWith(expanded, "/r/a/") == expanded);
    CHECK(TreeExpandedWith(expanded, "/r/0/") ==
          std::vector<std::string>{"/r/0/", "/r/a/", "/r/a/x/", "/r/ab/", "/r/b/"});
    CHECK(TreeExpandedWithout(expanded, "/r/a/") == std::vector<std::string>{"/r/ab/", "/r/b/"});
    CHECK(TreeExpandedReachable(std::vector<std::string>{"/r/a/", "/r/a/x/", "/r/b/y/", "/q/"}, "/r/") ==
          std::vector<std::string>{"/r/a/", "/r/a/x/"});
    TreeState state;
    state.expanded = expanded;
    CHECK(state.IsExpanded("/r/ab/"));
    CHECK(!state.IsExpanded("/r/c/"));
    CHECK(TreeDepth("/r/", "/r/") == 0);
    CHECK(TreeDepth("/r/", "/r/a/") == 1);
    CHECK(TreeDepth("/r/", "/r/a/b/") == 2);
    CHECK(TreeDepth("/", "/a/") == 1);
    CHECK(TreeTopLevelName("/r/", "/r/", "x") == "x");
    CHECK(TreeTopLevelName("/r/", "/r/a/b/", "x") == "a");
    CHECK(TreeTopLevelName("/r/", "/q/", "x") == "x");
}

TEST_CASE(PREFIX "keys: Right expands, then steps into the folder")
{
    Fixture f;
    const int a = f.data.SortedIndexForName("a");
    CHECK(TreeCommandForKey(f.data, a, TreeKey::Right) ==
          TreeCommand{.kind = TreeCommand::Kind::Expand, .directory = "/r/a/"});
    CHECK(TreeCommandForKey(f.data, a, TreeKey::ExpandAll) ==
          TreeCommand{.kind = TreeCommand::Kind::ExpandAll, .directory = "/r/a/"});
    CHECK(TreeCommandForKey(f.data, f.data.SortedIndexForName("z.txt"), TreeKey::Right) == TreeCommand{});
    CHECK(TreeCommandForKey(f.data, 0, TreeKey::Right) == TreeCommand{}); // ".."
    CHECK(TreeCommandForKey(f.data, a, TreeKey::Left) == TreeCommand{});  // nothing to collapse at the root

    f.ExpandAll();
    const int a_expanded = TreeSortPositionForPath(f.data, "/r/", "a");
    CHECK(TreeCommandForKey(f.data, a_expanded, TreeKey::Right) ==
          TreeCommand{.kind = TreeCommand::Kind::Focus, .position = a_expanded + 1});
    CHECK(TreeCommandForKey(f.data, a_expanded, TreeKey::Left) ==
          TreeCommand{.kind = TreeCommand::Kind::Collapse, .directory = "/r/a/"});
}

TEST_CASE(PREFIX "keys: Left steps out of a folder, Option-Left collapses it")
{
    Fixture f;
    f.ExpandAll();
    const int deep = TreeSortPositionForPath(f.data, "/r/b/c/", "deep.txt");
    const int c = TreeSortPositionForPath(f.data, "/r/b/", "c");
    CHECK(TreeCommandForKey(f.data, deep, TreeKey::Left) ==
          TreeCommand{.kind = TreeCommand::Kind::Focus, .position = c});
    CHECK(TreeCommandForKey(f.data, deep, TreeKey::CollapseAll) ==
          TreeCommand{.kind = TreeCommand::Kind::Collapse, .directory = "/r/b/c/"});
    CHECK(TreeCommandForKey(f.data, TreeSortPositionForPath(f.data, "/r/b/", "same.txt"), TreeKey::Left) ==
          TreeCommand{.kind = TreeCommand::Kind::Focus, .position = TreeSortPositionForPath(f.data, "/r/", "b")});
    CHECK(TreeCommandForKey(f.data, TreeSortPositionForPath(f.data, "/r/", "z.txt"), TreeKey::CollapseAll) ==
          TreeCommand{});
}

TEST_CASE(PREFIX "keys: an expanded empty folder has nothing to step into")
{
    Fixture f;
    const auto empty = MakeListing("/r/a/", {{"..", true}});
    f.data.ReLoadTree(f.Compose({empty}), {"/r/a/"});
    const int a = TreeSortPositionForPath(f.data, "/r/", "a");
    CHECK(TreeCommandForKey(f.data, a, TreeKey::Right) == TreeCommand{});
    CHECK(TreeCommandForDisclosureClick(f.data, a, false) ==
          TreeCommand{.kind = TreeCommand::Kind::Collapse, .directory = "/r/a/"});
    CHECK(TreeCommandForDisclosureClick(f.data, TreeSortPositionForPath(f.data, "/r/", "b"), true) ==
          TreeCommand{.kind = TreeCommand::Kind::ExpandAll, .directory = "/r/b/"});
    CHECK(TreeCommandForDisclosureClick(f.data, TreeSortPositionForPath(f.data, "/r/", "z.txt"), false) ==
          TreeCommand{});
}

TEST_CASE(PREFIX "TreeListingWithout collapses without fetching")
{
    Fixture f;
    f.ExpandAll();
    const auto without_b = TreeListingWithout(f.data.ListingPtr(), "/r/", std::vector<std::string>{"/r/a/"});
    f.data.ReLoadTree(without_b, {"/r/a/"});
    CHECK(f.Shown() == std::vector<std::string>{"/r/..", "/r/a", "/r/a/a2.txt", "/r/a/same.txt", "/r/b", "/r/z.txt"});

    const auto plain = TreeListingWithout(f.data.ListingPtr(), "/r/", std::vector<std::string>{});
    CHECK(plain->IsUniform());
    CHECK(plain->Directory() == "/r/");
    f.data.ReLoadTree(plain, {});
    CHECK(!f.data.IsTreeComposed());
    CHECK(f.Shown() == std::vector<std::string>{"/r/..", "/r/a", "/r/b", "/r/z.txt"});
}

static void Touch(const std::filesystem::path &_path)
{
    std::ofstream(_path) << "x";
}

TEST_CASE(PREFIX "BuildTreeListing lists the expanded folders that still exist")
{
    namespace fs = std::filesystem;
    const TempTestDir tmp;
    const fs::path root = tmp.directory / "root";
    fs::create_directories(root / "a" / "inner");
    fs::create_directories(root / "b");
    Touch(root / "a" / "f1");
    Touch(root / "a" / "inner" / "f2");
    Touch(root / "b" / "f3");
    Touch(root / "file");
    auto &host = *TestEnv().vfs_native;
    const std::string r = root.native() + "/";

    // "/gone/" doesn't exist, "a/inner" is expanded but its parent is not
    const std::vector<std::string> expanded{r + "a/inner/", r + "b/", r + "gone/"};
    const auto built = BuildTreeListing(host, r, expanded, {}, 0, {});
    REQUIRE(built);
    CHECK(built->expanded == std::vector<std::string>{r + "b/"});
    CHECK(!built->truncated);
    CHECK(built->listing->Count() == 5); // "..", a, b, file, and f3 - no ".." from b
    unsigned from_b = 0;
    for( unsigned i = 0; i != built->listing->Count(); ++i )
        from_b += built->listing->Directory(i) == r + "b/" ? 1 : 0;
    CHECK(from_b == 1);

    // nothing expanded - the plain listing
    const auto plain = BuildTreeListing(host, r, {}, {}, 0, {});
    REQUIRE(plain);
    CHECK(plain->listing->IsUniform());
    CHECK(plain->expanded.empty());

    // a removed root is an error
    CHECK(!BuildTreeListing(host, r + "nope/", {}, {}, 0, {}));

    // cancellation is an error too
    CHECK(!BuildTreeListing(host, r, expanded, {}, 0, [] { return true; }));
}

TEST_CASE(PREFIX "BuildTreeListing expands everything inside a folder, within the limits")
{
    namespace fs = std::filesystem;
    const TempTestDir tmp;
    const fs::path root = tmp.directory / "root";
    fs::create_directories(root / "a" / "b" / "c");
    fs::create_directories(root / "a" / "d");
    fs::create_directories(root / "outside");
    Touch(root / "a" / "b" / "c" / "deep");
    fs::create_directory_symlink(root, root / "a" / "loop"); // must not be followed
    auto &host = *TestEnv().vfs_native;
    const std::string r = root.native() + "/";

    const std::vector<std::string> all{r + "a/"};
    const auto built = BuildTreeListing(host, r, {}, all, 0, {});
    REQUIRE(built);
    CHECK(built->expanded == std::vector<std::string>{r + "a/", r + "a/b/", r + "a/b/c/", r + "a/d/"});
    CHECK(!built->truncated);

    Model data;
    data.SetTreeEnabled(true);
    data.Load(BuildTreeListing(host, r, {}, {}, 0, {})->listing, Model::PanelType::Directory);
    data.ReLoadTree(built->listing, built->expanded);
    CHECK(TreeSortPositionForPath(data, r + "a/b/c/", "deep") == TreeSortPositionForPath(data, r + "a/b/", "c") + 1);

    const auto limited = BuildTreeListing(host, r, {}, all, 0, {}, TreeBuildLimits{.max_expanded = 1});
    REQUIRE(limited);
    CHECK(limited->truncated);
    CHECK(limited->expanded.size() == 2); // the requested folder plus one automatic one
}

TEST_CASE(PREFIX "operations get a selected folder without its selected contents")
{
    Fixture f;
    f.ExpandAll();
    for( int i = 0, e = f.data.SortedEntriesCount(); i != e; ++i )
        if( !f.data.EntryAtSortPosition(i).IsDotDot() )
            f.data.CustomFlagsSelectSorted(i, true);
    REQUIRE(f.data.Stats().selected_entries_amount == 8);
    std::vector<std::string> sorted;
    for( const auto &item : f.data.SelectedEntriesSorted() )
        sorted.emplace_back(item.Path());
    CHECK(sorted == std::vector<std::string>{"/r/a", "/r/b", "/r/z.txt"});
    CHECK(f.data.SelectedEntriesUnsorted().size() == 3);

    // a nested file selected without its folder stays
    f.data.CustomFlagsSelectSorted(TreeSortPositionForPath(f.data, "/r/", "b"), false);
    f.data.CustomFlagsSelectSorted(TreeSortPositionForPath(f.data, "/r/b/", "c"), false);
    sorted.clear();
    for( const auto &item : f.data.SelectedEntriesSorted() )
        sorted.emplace_back(item.Path());
    CHECK(sorted == std::vector<std::string>{"/r/a", "/r/b/c/deep.txt", "/r/b/same.txt", "/r/z.txt"});
}

TEST_CASE(PREFIX "quick folder comparison looks at the panel's own entries only")
{
    Fixture left;
    left.ExpandAll();
    Model right;
    right.Load(
        MakeListing("/q/", {{"..", true}, {"a", true}, {"b", true}, {"z.txt", false, 5}, {"same.txt", false, 1}}),
        Model::PanelType::Directory);
    const auto comparison = CompareFolders(left.data, right);
    // only "same.txt" differs: it is in "/q/" but in the left panel just inside the expanded folders
    CHECK(comparison.differences == 1);
    CHECK(std::ranges::count(comparison.left, true) == 0);
    CHECK(comparison.right[right.SortedIndexForName("same.txt")]);
}

TEST_CASE(PREFIX "a quick search filter keeps the folders of the matches inside them")
{
    Fixture f;
    f.ExpandAll();
    auto filter = f.data.HardFiltering();
    filter.text.type = TextualFilter::Anywhere;
    filter.text.text = @"deep";
    f.data.SetHardFiltering(filter);
    // "b" and "c" don't match, but they hold the match
    CHECK(f.Shown() == std::vector<std::string>{"/r/..", "/r/b", "/r/b/c", "/r/b/c/deep.txt"});
    CHECK(f.data.HighlightForSortPosition(TreeSortPositionForPath(f.data, "/r/b/", "c")).empty());
    CHECK(!f.data.HighlightForSortPosition(TreeSortPositionForPath(f.data, "/r/b/c/", "deep.txt")).empty());

    // a hidden folder still hides its matches
    Fixture h;
    const auto root = MakeListing("/r/", {{"..", true}, {".h", true}});
    const auto hidden = MakeListing("/r/.h/", {{"..", true}, {"deep", false}});
    h.data.Load(root, Model::PanelType::Directory);
    h.data.ReLoadTree(ComposeTreeListing(root, std::vector<VFSListingPtr>{hidden}), {"/r/.h/"});
    auto hidden_filter = h.data.HardFiltering();
    hidden_filter.show_hidden = false;
    hidden_filter.text.type = TextualFilter::Anywhere;
    hidden_filter.text.text = @"deep";
    h.data.SetHardFiltering(hidden_filter);
    CHECK(h.Shown() == std::vector<std::string>{"/r/.."});
}

TEST_CASE(PREFIX "Finder tags survive expanding and collapsing")
{
    const std::string label = "Red";
    const auto tagged = [&](const std::string &_directory, const std::vector<Entry> &_entries) {
        vfs::ListingInput l;
        l.directories.reset(variable_container<>::type::common);
        l.directories[0] = _directory;
        l.hosts.reset(variable_container<>::type::common);
        l.hosts[0] = VFSHost::DummyHost();
        for( size_t i = 0; i != _entries.size(); ++i ) {
            l.filenames.emplace_back(_entries[i].name);
            l.unix_modes.emplace_back(_entries[i].is_directory ? (S_IRUSR | S_IFDIR) : (S_IRUSR | S_IFREG));
            l.unix_types.emplace_back(_entries[i].is_directory ? DT_DIR : DT_REG);
            if( !_entries[i].is_directory )
                l.tags.emplace(i,
                               std::vector<utility::Tags::Tag>{utility::Tags::Tag(&label, utility::Tags::Color::Red)});
        }
        return VFSListing::Build(std::move(l));
    };
    const auto root = tagged("/r/", {{"..", true}, {"a", true}, {"top", false}});
    const auto a = tagged("/r/a/", {{"..", true}, {"inner", false}});
    const auto composed = ComposeTreeListing(root, std::vector<VFSListingPtr>{a});
    unsigned with_tags = 0;
    for( unsigned i = 0; i != composed->Count(); ++i )
        with_tags += composed->HasTags(i) ? 1 : 0;
    CHECK(with_tags == 2);
    const auto collapsed = TreeListingWithout(composed, "/r/", std::vector<std::string>{});
    REQUIRE(collapsed->Count() == 3);
    with_tags = 0;
    for( unsigned i = 0; i != collapsed->Count(); ++i )
        with_tags += collapsed->HasTags(i) ? 1 : 0;
    CHECK(with_tags == 1);
}

} // namespace PanelDataTreeTests

#undef PREFIX
