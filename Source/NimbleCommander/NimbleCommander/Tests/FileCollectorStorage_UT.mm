// Copyright (C) 2026 NC Fork contributors. Subject to GNU General Public License version 3.
#include "Tests.h"
#include <NimbleCommander/States/FilePanels/Helpers/FileCollectorStorage.h>
#include <atomic>
#include <fstream>
#include <unistd.h>

#define PREFIX "FileCollectorStorage "

using namespace nc::panel;

namespace {
std::filesystem::path TouchFile(const std::filesystem::path &_path, const std::string &_content = "hello")
{
    std::filesystem::create_directories(_path.parent_path());
    std::ofstream ofs(_path, std::ios::binary);
    ofs << _content;
    return _path;
}

std::vector<CollectedItemInput> MakeProbedInputs(const std::vector<std::string> &_paths)
{
    std::vector<CollectedItemInput> inputs;
    inputs.reserve(_paths.size());
    for( const auto &raw : _paths ) {
        const auto probe = FileCollectorStorage::ProbePathStatus(raw);
        inputs.push_back(CollectedItemInput{
            .path = probe.path.empty() ? raw : probe.path,
            .is_dir = probe.is_dir,
            .size = probe.size,
            .status = probe.path.empty() ? CollectedItemStatus::Unknown : probe.status,
        });
    }
    return inputs;
}

} // namespace

TEST_CASE(PREFIX "FileCollectorStorage path normalization and splitting")
{
    CHECK(FileCollectorStorage::NormalizePath("").empty());
    CHECK(FileCollectorStorage::NormalizePath("relative/path").empty());
    CHECK(FileCollectorStorage::NormalizePath("/") == "/");
    CHECK(FileCollectorStorage::NormalizePath("///") == "/");
    CHECK(FileCollectorStorage::NormalizePath("/a//b///c/") == "/a/b/c");

    const auto [d1, f1] = FileCollectorStorage::SplitDirectoryAndFilename("/Users/test/report.pdf");
    CHECK(d1 == "/Users/test/");
    CHECK(f1 == "report.pdf");

    const auto [d2, f2] = FileCollectorStorage::SplitDirectoryAndFilename("/top");
    CHECK(d2 == "/");
    CHECK(f2 == "top");
}

TEST_CASE(PREFIX "FileCollectorStorage multi-tab lifecycle, deduplication, and undo/redo")
{
    const TempTestDir tmp;
    const auto f1 = TouchFile(tmp.directory / "alpha.txt", "12345");
    const auto f2 = TouchFile(tmp.directory / "beta.txt", "12");
    const auto dir1 = tmp.directory / "sub";
    std::filesystem::create_directories(dir1);

    FileCollectorStorage storage(tmp.directory / "collector.json", "Default", false);
    REQUIRE(storage.CollectionSummaries().size() == 1);
    const std::string default_id = storage.ActiveCollectionId();
    CHECK(storage.CollectionSummaries().front().title == "Default");

    // Add paths with duplicates and invalid entries
    const std::vector<std::string> batch{f1.string(), f1.string() + "/", dir1.string(), "relative.txt", f2.string()};
    const auto res = storage.AddItems(default_id, MakeProbedInputs(batch));
    CHECK(res.added_count == 3);
    CHECK(res.duplicate_count == 1);
    CHECK(res.rejected_count == 1);
    CHECK(storage.TotalItemsCount() == 3);

    // Re-adding existing item reports duplicate index
    const std::vector<std::string> dup_batch{f2.string()};
    const auto dup_res = storage.AddItems(default_id, MakeProbedInputs(dup_batch));
    CHECK(dup_res.added_count == 0);
    CHECK(dup_res.duplicate_count == 1);
    REQUIRE(dup_res.duplicate_indices.size() == 1);
    CHECK(dup_res.duplicate_indices.front() == 2);

    // Reorder item 2 -> index 0
    const std::vector<size_t> move_src{2};
    CHECK(storage.ReorderItems(default_id, move_src, 0));
    auto col = storage.CollectionSnapshotById(default_id);
    REQUIRE(col != nullptr);
    CHECK(col->items[0].filename == "beta.txt");
    CHECK(col->items[1].filename == "alpha.txt");

    // Undo reorder
    CHECK(storage.CanUndo());
    CHECK(storage.Undo());
    col = storage.CollectionSnapshotById(default_id);
    REQUIRE(col != nullptr);
    CHECK(col->items[0].filename == "alpha.txt");
    CHECK(storage.CanRedo());
    CHECK(storage.Redo());
    col = storage.CollectionSnapshotById(default_id);
    REQUIRE(col != nullptr);
    CHECK(col->items[0].filename == "beta.txt");

    // Create, rename, and delete collection
    const std::string proj_id = storage.CreateCollection("Project A");
    CHECK(storage.ActiveCollectionId() == proj_id);
    CHECK(storage.CollectionSummaries().size() == 2);
    CHECK(storage.RenameCollection(proj_id, "Renamed A"));
    CHECK(storage.CollectionSnapshotById(proj_id)->title == "Renamed A");
    CHECK(storage.DeleteCollection(proj_id));
    CHECK(storage.CollectionSummaries().size() == 1);
    CHECK(storage.ActiveCollectionId() == default_id);

    // Clear + undo restores items
    CHECK(storage.ClearCollection(default_id) == 3);
    CHECK(storage.TotalItemsCount() == 0);
    CHECK(storage.Undo());
    CHECK(storage.TotalItemsCount() == 3);

    // Deleting the last remaining tab resets to a fresh empty default tab (never 0 tabs)
    CHECK(storage.DeleteCollection(default_id));
    CHECK(storage.CollectionSummaries().size() == 1);
    REQUIRE(storage.ActiveCollectionSnapshot() != nullptr);
    CHECK(storage.ActiveCollectionSnapshot()->items.empty());
    CHECK(storage.Undo());
    CHECK(storage.TotalItemsCount() == 3);
}

TEST_CASE(PREFIX "FileCollectorStorage ProbePathStatus handles valid, symlink, missing, and unmounted paths")
{
    const TempTestDir tmp;
    const auto real_file = TouchFile(tmp.directory / "doc.txt", "abcdef");
    const auto good_link = tmp.directory / "link_ok";
    const auto broken_link = tmp.directory / "link_broken";
    std::filesystem::create_symlink(real_file, good_link);
    std::filesystem::create_symlink(tmp.directory / "nonexistent_target", broken_link);

    const auto p_file = FileCollectorStorage::ProbePathStatus(real_file.string());
    CHECK(p_file.status == CollectedItemStatus::Valid);
    CHECK_FALSE(p_file.is_dir);
    CHECK(p_file.size == 6);

    const auto p_dir = FileCollectorStorage::ProbePathStatus(tmp.directory.string());
    CHECK(p_dir.status == CollectedItemStatus::Valid);
    CHECK(p_dir.is_dir);

    // lstat treats symlink itself as valid (never blocks/follows dead target)
    const auto p_good_link = FileCollectorStorage::ProbePathStatus(good_link.string());
    CHECK(p_good_link.status == CollectedItemStatus::Valid);
    const auto p_broken_link = FileCollectorStorage::ProbePathStatus(broken_link.string());
    CHECK(p_broken_link.status == CollectedItemStatus::Valid);

    const auto p_missing = FileCollectorStorage::ProbePathStatus((tmp.directory / "gone.txt").string());
    CHECK(p_missing.status == CollectedItemStatus::Missing);

    const auto p_unmounted =
        FileCollectorStorage::ProbePathStatus("/Volumes/NCForkNonExistentVolume_XYZ987/folder/file.dat");
    CHECK(p_unmounted.status == CollectedItemStatus::Unmounted);
}

TEST_CASE(PREFIX "FileCollectorStorage JSON persistence roundtrip and observer invocation outside lock")
{
    const TempTestDir tmp;
    const auto json_path = tmp.directory / "sub" / "file_collector.json";
    const auto f1 = TouchFile(tmp.directory / "one.txt", "1");
    const auto f2 = TouchFile(tmp.directory / "two.txt", "22");

    std::string second_id;
    {
        FileCollectorStorage s1(json_path, "Default", false);
        bool observer_reentered = false;
        const auto ticket = s1.ObserveChanges(FileCollectorStorage::CollectionsChanged, [&] {
            // Re-entering storage query inside observer proves m_Lock is NOT held during FireObservers.
            observer_reentered = (s1.TotalItemsCount() >= 1);
        });
        const std::vector<std::string> p1{f1.string()};
        s1.AddItems(s1.ActiveCollectionId(), MakeProbedInputs(p1));
        CHECK(observer_reentered);

        second_id = s1.CreateCollection("Work");
        const std::vector<std::string> p2{f2.string()};
        s1.AddItems(second_id, MakeProbedInputs(p2));
        s1.FlushPersistence();
        (void)ticket;
    }

    // Remove f1 externally and reload from disk
    std::filesystem::remove(f1);
    FileCollectorStorage s2(json_path, "Default", false);
    const auto summaries = s2.CollectionSummaries();
    REQUIRE(summaries.size() == 2);
    CHECK(s2.ActiveCollectionId() == second_id);
    CHECK(s2.TotalItemsCount() == 2);

    const auto &default_col = summaries.front();
    const auto probe = FileCollectorStorage::ProbePathStatus(f1.string());
    CHECK(probe.status == CollectedItemStatus::Missing);
    const std::vector<PathProbeResult> updates{probe};
    CHECK(s2.ApplyStatusUpdates(default_col.id, updates));
    CHECK(s2.TotalMissingCount() == 1);
    CHECK(s2.RemoveMissingItems(default_col.id) == 1);
    CHECK(s2.TotalItemsCount() == 1);
}

TEST_CASE(PREFIX "FileCollectorStorage preserves unreadable collection data")
{
    const TempTestDir tmp;
    const std::vector<std::string> invalid_contents{
        "{unfinished JSON",
        R"({"version":1,"active_id":"tab","collections":[{"id":"tab","title":"Work","items":[{"path":17}]}]})",
    };
    for( const auto &original : invalid_contents ) {
        const auto path = TouchFile(tmp.directory / "collector.json", original);
        {
            FileCollectorStorage collector(path, "Default", true);
            REQUIRE(collector.PersistenceIsBlocked());
            collector.CreateCollection("Temporary");
            collector.FlushPersistence();
        }
        std::ifstream persisted(path);
        const std::string bytes((std::istreambuf_iterator<char>(persisted)), std::istreambuf_iterator<char>());
        CHECK(bytes == original);
    }
}

TEST_CASE(PREFIX "FileCollectorStorage async persistence flushes safely on destruction")
{
    const TempTestDir tmp;
    const auto json_path = tmp.directory / "async_collector.json";
    const auto f1 = TouchFile(tmp.directory / "f1.txt", "1");
    const auto f2 = TouchFile(tmp.directory / "f2.txt", "22");
    const auto f3 = TouchFile(tmp.directory / "f3.txt", "333");

    std::string work_id;
    {
        FileCollectorStorage s(json_path, "Default", true);
        const std::string def_id = s.ActiveCollectionId();
        const std::vector<std::string> batch1{f1.string(), f2.string()};
        s.AddItems(def_id, MakeProbedInputs(batch1));
        work_id = s.CreateCollection("Work");
        const std::vector<std::string> batch2{f3.string()};
        s.AddItems(work_id, MakeProbedInputs(batch2));
        // Immediate destruction triggers FlushPersistence() via condition_variable (no UAF/sleep).
    }

    FileCollectorStorage reloaded(json_path, "Default", false);
    REQUIRE(reloaded.CollectionSummaries().size() == 2);
    CHECK(reloaded.ActiveCollectionId() == work_id);
    CHECK(reloaded.TotalItemsCount() == 3);
}

TEST_CASE(PREFIX "FileCollectorStorage reports unsaved changes until a retry succeeds")
{
    const TempTestDir tmp;
    const auto blocked = tmp.directory / "blocked";
    const auto path = blocked / "collector.json";
    std::atomic<int> failures{0};
    std::atomic<int> recoveries{0};
    FileCollectorStorage *current = nullptr;
    FileCollectorStorage collector(path, "Default", true, [&](bool _failed) {
        if( _failed )
            failures.fetch_add(1, std::memory_order_relaxed);
        else if( !current->HasPersistenceFailure() )
            recoveries.fetch_add(1, std::memory_order_relaxed);
    });
    current = &collector;
    REQUIRE_FALSE(collector.PersistenceIsBlocked());
    TouchFile(blocked, "prevent creating a directory");
    const auto added_id = collector.CreateCollection("Work");
    CHECK_FALSE(collector.FlushPersistence());
    CHECK(collector.HasPersistenceFailure());
    CHECK(failures.load(std::memory_order_relaxed) == 1);
    CHECK(collector.ActiveCollectionId() == added_id);

    REQUIRE(std::filesystem::remove(blocked));
    REQUIRE(collector.FlushPersistence());
    CHECK_FALSE(collector.HasPersistenceFailure());
    CHECK(recoveries.load(std::memory_order_relaxed) == 1);
    FileCollectorStorage reloaded(path, "Default", false);
    CHECK(reloaded.ActiveCollectionId() == added_id);
}
