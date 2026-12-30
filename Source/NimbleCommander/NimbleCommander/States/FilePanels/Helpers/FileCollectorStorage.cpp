// Copyright (C) 2026 NC Fork contributors. Subject to GNU General Public License version 3.
#include "FileCollectorStorage.h"
#include <Base/UUID.h>
#include <Base/UnorderedUtil.h>
#include <Config/RapidJSON.h>
#include <rapidjson/prettywriter.h>
#include <rapidjson/stringbuffer.h>
#include <rapidjson/writer.h>
#include <algorithm>
#include <ankerl/unordered_dense.h>
#include <atomic>
#include <cerrno>
#include <chrono>
#include <fcntl.h>
#include <fstream>
#include <limits>
#include <os/log.h>
#include <sstream>
#include <sys/stat.h>
#include <thread>
#include <unistd.h>

namespace nc::panel {

namespace {

constexpr int64_t kCurrentSchemaVersion = 1;
constexpr size_t kPrettyPrintMaxItems = 1000;
constexpr const char *kKeyVersion = "version";
constexpr const char *kKeyActiveId = "active_id";
constexpr const char *kKeyCollections = "collections";
constexpr const char *kKeyId = "id";
constexpr const char *kKeyTitle = "title";
constexpr const char *kKeyItems = "items";
constexpr const char *kKeyPath = "path";
constexpr const char *kKeyIsDir = "is_dir";
constexpr const char *kKeySize = "size";
constexpr const char *kKeyAddedAt = "added_at";

using StringSet = ankerl::unordered_dense::set<std::string, nc::UnorderedStringHashEqual, nc::UnorderedStringHashEqual>;
using StringViewSet =
    ankerl::unordered_dense::set<std::string_view, nc::UnorderedStringHashEqual, nc::UnorderedStringHashEqual>;
template <class Value>
using StringViewMap =
    ankerl::unordered_dense::map<std::string_view, Value, nc::UnorderedStringHashEqual, nc::UnorderedStringHashEqual>;

constexpr size_t kInvalidIndex = std::numeric_limits<size_t>::max();

int64_t NowUnixSeconds() noexcept
{
    return std::chrono::duration_cast<std::chrono::seconds>(std::chrono::system_clock::now().time_since_epoch())
        .count();
}

std::string MakeUniqueId()
{
    return nc::base::UUID::Generate().ToString();
}

std::string TrimTitle(std::string _title)
{
    const auto first = _title.find_first_not_of(" \t\r\n");
    if( first == std::string::npos )
        return {};
    const auto last = _title.find_last_not_of(" \t\r\n");
    return _title.substr(first, last - first + 1);
}

bool IsMissingStatus(const CollectedItemStatus _status) noexcept
{
    return _status == CollectedItemStatus::Missing || _status == CollectedItemStatus::Unmounted;
}

size_t CountMissingItems(const std::vector<CollectedItem> &_items) noexcept
{
    return static_cast<size_t>(
        std::ranges::count_if(_items, [](const CollectedItem &_item) { return IsMissingStatus(_item.status); }));
}

void RecomputeMissingCount(CollectionTab &_tab) noexcept
{
    _tab.missing_count = CountMissingItems(_tab.items);
}

bool IsMountPointMissingForVolumesPath(std::string_view _path)
{
    constexpr std::string_view kVolumesPrefix = "/Volumes/";
    if( !_path.starts_with(kVolumesPrefix) )
        return false;
    const std::string_view rest = _path.substr(kVolumesPrefix.size());
    const size_t slash = rest.find('/');
    const std::string_view vol_name = (slash == std::string_view::npos) ? rest : rest.substr(0, slash);
    if( vol_name.empty() )
        return false;
    std::string mount_root;
    mount_root.reserve(kVolumesPrefix.size() + vol_name.size());
    mount_root.append(kVolumesPrefix);
    mount_root.append(vol_name);
    struct stat st{};
    if( ::lstat(mount_root.c_str(), &st) != 0 )
        return errno == ENOENT || errno == ENOTDIR;
    return false;
}

bool WriteAll(int _fd, std::string_view _data) noexcept
{
    const char *ptr = _data.data();
    size_t remaining = _data.size();
    while( remaining > 0 ) {
        const ssize_t written = ::write(_fd, ptr, remaining);
        if( written < 0 ) {
            if( errno == EINTR )
                continue;
            return false;
        }
        ptr += written;
        remaining -= static_cast<size_t>(written);
    }
    return true;
}

bool WriteAtomicallyToPath(const std::filesystem::path &_storage_path, const std::string &_json)
{
    if( _storage_path.empty() )
        return true;

    std::error_code ec;
    if( const auto parent = _storage_path.parent_path(); !parent.empty() )
        std::filesystem::create_directories(parent, ec);

    static std::atomic_uint64_t g_TmpSeq{0};
    const std::string tmp_name =
        _storage_path.filename().string() + ".tmp." + std::to_string(::getpid()) + "." + std::to_string(++g_TmpSeq);
    const std::filesystem::path tmp_path = _storage_path.parent_path() / tmp_name;

    const int fd = ::open(tmp_path.c_str(), O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0600);
    if( fd < 0 )
        return false;

    const bool ok = WriteAll(fd, _json) && (::fsync(fd) == 0);
    const int close_rc = ::close(fd);
    if( !ok || close_rc != 0 ) {
        ::unlink(tmp_path.c_str());
        return false;
    }

    if( ::rename(tmp_path.c_str(), _storage_path.c_str()) != 0 ) {
        ::unlink(tmp_path.c_str());
        return false;
    }
    return true;
}

std::string SerializeSnapshot(const std::vector<std::shared_ptr<const CollectionTab>> &_collections,
                              const std::string &_active_id)
{
    size_t total_items = 0;
    for( const auto &tab : _collections )
        total_items += tab->items.size();

    using namespace nc::config;
    Value root(rapidjson::kObjectType);
    root.AddMember(rapidjson::StringRef(kKeyVersion), Value(kCurrentSchemaVersion), g_CrtAllocator);
    root.AddMember(rapidjson::StringRef(kKeyActiveId), MakeStandaloneString(_active_id), g_CrtAllocator);

    Value collections(rapidjson::kArrayType);
    for( const auto &tab : _collections ) {
        Value collection(rapidjson::kObjectType);
        collection.AddMember(rapidjson::StringRef(kKeyId), MakeStandaloneString(tab->id), g_CrtAllocator);
        collection.AddMember(rapidjson::StringRef(kKeyTitle), MakeStandaloneString(tab->title), g_CrtAllocator);

        Value items(rapidjson::kArrayType);
        for( const auto &item : tab->items ) {
            Value encoded(rapidjson::kObjectType);
            encoded.AddMember(rapidjson::StringRef(kKeyPath), MakeStandaloneString(item.path), g_CrtAllocator);
            encoded.AddMember(rapidjson::StringRef(kKeyIsDir), Value(item.is_dir), g_CrtAllocator);
            encoded.AddMember(rapidjson::StringRef(kKeySize), Value(item.size), g_CrtAllocator);
            encoded.AddMember(rapidjson::StringRef(kKeyAddedAt), Value(item.added_at), g_CrtAllocator);
            items.PushBack(std::move(encoded), g_CrtAllocator);
        }
        collection.AddMember(rapidjson::StringRef(kKeyItems), std::move(items), g_CrtAllocator);
        collections.PushBack(std::move(collection), g_CrtAllocator);
    }
    root.AddMember(rapidjson::StringRef(kKeyCollections), std::move(collections), g_CrtAllocator);
    rapidjson::StringBuffer buffer;
    if( total_items <= kPrettyPrintMaxItems ) {
        rapidjson::PrettyWriter writer(buffer);
        root.Accept(writer);
    }
    else {
        rapidjson::Writer writer(buffer);
        root.Accept(writer);
    }
    return {buffer.GetString(), buffer.GetSize()};
}

} // namespace

FileCollectorStorage::FileCollectorStorage(std::filesystem::path _storage_path,
                                           std::string _default_title,
                                           bool _async_persistence,
                                           std::function<void(bool)> _on_async_save_status_change)
    : m_StoragePath(std::move(_storage_path)),
      m_DefaultTitle(_default_title.empty() ? std::string{"Default"} : std::move(_default_title)),
      m_AsyncPersistence(_async_persistence), m_PersistState(std::make_shared<PersistState>())
{
    m_PersistState->storage_path = m_StoragePath;
    m_PersistState->on_async_save_status_change = std::move(_on_async_save_status_change);
    m_LoadFailed = !LoadFromDisk();
    if( m_LoadFailed )
        os_log_error(OS_LOG_DEFAULT,
                     "File Collector could not read its saved collections. The saved file was preserved.");
    std::lock_guard lock{m_Lock};
    EnsureValidStateLocked();
}

FileCollectorStorage::~FileCollectorStorage()
{
    FlushPersistence();
}

std::string FileCollectorStorage::NormalizePath(std::string_view _path)
{
    if( _path.empty() || _path.front() != '/' || _path.contains('\0') )
        return {};

    std::string out;
    out.reserve(_path.size());
    bool prev_slash = false;
    for( const char ch : _path ) {
        if( ch == '/' ) {
            if( !prev_slash ) {
                out.push_back('/');
                prev_slash = true;
            }
        }
        else {
            out.push_back(ch);
            prev_slash = false;
        }
    }
    while( out.size() > 1 && out.back() == '/' )
        out.pop_back();
    return out;
}

std::pair<std::string, std::string> FileCollectorStorage::SplitDirectoryAndFilename(std::string_view _normalized)
{
    if( _normalized.empty() )
        return {{}, {}};
    if( _normalized == "/" )
        return {"/", "/"};
    const size_t slash = _normalized.rfind('/');
    if( slash == std::string_view::npos )
        return {{}, std::string{_normalized}};
    std::string dir{_normalized.substr(0, slash + 1)};
    std::string name{_normalized.substr(slash + 1)};
    return {std::move(dir), std::move(name)};
}

PathProbeResult FileCollectorStorage::ProbePathStatus(std::string_view _path)
{
    PathProbeResult res;
    res.path = NormalizePath(_path);
    if( res.path.empty() ) {
        res.status = CollectedItemStatus::Missing;
        return res;
    }

    struct stat st{};
    if( ::lstat(res.path.c_str(), &st) == 0 ) {
        res.status = CollectedItemStatus::Valid;
        res.is_dir = S_ISDIR(st.st_mode);
        res.size = S_ISREG(st.st_mode) ? static_cast<uint64_t>(st.st_size) : 0;
        return res;
    }

    const int err = errno;
    if( err == EACCES || err == EPERM ) {
        res.status = CollectedItemStatus::Valid;
        return res;
    }
    if( err == ENOENT || err == ENOTDIR ) {
        res.status =
            IsMountPointMissingForVolumesPath(res.path) ? CollectedItemStatus::Unmounted : CollectedItemStatus::Missing;
        return res;
    }
    res.status = CollectedItemStatus::Missing;
    return res;
}

void FileCollectorStorage::EnsureValidStateLocked()
{
    if( m_Collections.empty() ) {
        auto tab = std::make_shared<CollectionTab>();
        tab->id = MakeUniqueId();
        tab->title = m_DefaultTitle;
        m_ActiveId = tab->id;
        m_Collections.push_back(std::move(tab));
        return;
    }
    if( FindCollectionIndexLocked(m_ActiveId) == kInvalidIndex )
        m_ActiveId = m_Collections.front()->id;
}

size_t FileCollectorStorage::FindCollectionIndexLocked(std::string_view _id) const noexcept
{
    for( size_t i = 0; i < m_Collections.size(); ++i ) {
        if( m_Collections[i]->id == _id )
            return i;
    }
    return kInvalidIndex;
}

void FileCollectorStorage::TrimUndoLocked()
{
    while( m_UndoStack.size() > kMaxUndoDepth )
        m_UndoStack.erase(m_UndoStack.begin());

    // Bound memory by counting unique tab snapshots across retained undo entries.
    while( m_UndoStack.size() > 1 ) {
        ankerl::unordered_dense::set<const CollectionTab *> seen;
        size_t total_items = 0;
        for( const auto &snap : m_UndoStack ) {
            for( const auto &tab : snap.collections ) {
                if( seen.insert(tab.get()).second )
                    total_items += tab->items.size();
            }
        }
        if( total_items <= kMaxRetainedUndoItems )
            break;
        m_UndoStack.erase(m_UndoStack.begin());
    }
}

void FileCollectorStorage::PushUndoLocked()
{
    Snapshot snap{.collections = m_Collections, .active_id = m_ActiveId};
    m_UndoStack.push_back(std::move(snap));
    TrimUndoLocked();
    m_RedoStack.clear();
}

std::vector<CollectionTabSummary> FileCollectorStorage::CollectionSummaries() const
{
    std::lock_guard lock{m_Lock};
    std::vector<CollectionTabSummary> out;
    out.reserve(m_Collections.size());
    for( const auto &tab : m_Collections ) {
        out.push_back(CollectionTabSummary{
            .id = tab->id,
            .title = tab->title,
            .item_count = tab->items.size(),
            .missing_count = tab->missing_count,
        });
    }
    return out;
}

std::string FileCollectorStorage::ActiveCollectionId() const
{
    std::lock_guard lock{m_Lock};
    return m_ActiveId;
}

std::shared_ptr<const CollectionTab> FileCollectorStorage::ActiveCollectionSnapshot() const
{
    std::lock_guard lock{m_Lock};
    const size_t idx = FindCollectionIndexLocked(m_ActiveId);
    return idx != kInvalidIndex ? m_Collections[idx] : nullptr;
}

std::shared_ptr<const CollectionTab> FileCollectorStorage::CollectionSnapshotById(std::string_view _id) const
{
    std::lock_guard lock{m_Lock};
    const size_t idx = FindCollectionIndexLocked(_id);
    return idx != kInvalidIndex ? m_Collections[idx] : nullptr;
}

size_t FileCollectorStorage::TotalItemsCount() const
{
    std::lock_guard lock{m_Lock};
    size_t total = 0;
    for( const auto &tab : m_Collections )
        total += tab->items.size();
    return total;
}

size_t FileCollectorStorage::TotalMissingCount() const
{
    std::lock_guard lock{m_Lock};
    size_t total = 0;
    for( const auto &tab : m_Collections )
        total += tab->missing_count;
    return total;
}

std::vector<std::string> FileCollectorStorage::UniqueParentDirectories(std::string_view _collection_id) const
{
    const auto tab = CollectionSnapshotById(_collection_id);
    if( !tab || tab->items.empty() )
        return {};

    StringViewMap<size_t> counts;
    for( const auto &item : tab->items ) {
        if( !item.directory.empty() )
            ++counts[item.directory];
    }

    std::vector<std::pair<std::string_view, size_t>> ordered;
    ordered.reserve(counts.size());
    for( const auto &[dir, cnt] : counts )
        ordered.emplace_back(dir, cnt);

    std::ranges::sort(ordered, [](const auto &_a, const auto &_b) {
        if( _a.second != _b.second )
            return _a.second > _b.second;
        return _a.first < _b.first;
    });

    std::vector<std::string> dirs;
    dirs.reserve(ordered.size());
    for( const auto &[dir, cnt] : ordered )
        dirs.emplace_back(dir);
    return dirs;
}

std::string FileCollectorStorage::CreateCollection(std::string _title)
{
    std::string new_id;
    {
        std::lock_guard lock{m_Lock};
        PushUndoLocked();
        auto tab = std::make_shared<CollectionTab>();
        tab->id = MakeUniqueId();
        tab->title = TrimTitle(std::move(_title));
        if( tab->title.empty() )
            tab->title = m_DefaultTitle;
        new_id = tab->id;
        m_Collections.push_back(std::move(tab));
        m_ActiveId = new_id;
        SchedulePersistLocked();
    }
    FireObservers(CollectionsChanged | ActiveCollectionChanged);
    return new_id;
}

bool FileCollectorStorage::RenameCollection(std::string_view _id, std::string _new_title)
{
    const std::string trimmed = TrimTitle(std::move(_new_title));
    if( trimmed.empty() )
        return false;
    {
        std::lock_guard lock{m_Lock};
        const size_t idx = FindCollectionIndexLocked(_id);
        if( idx == kInvalidIndex || m_Collections[idx]->title == trimmed )
            return false;
        PushUndoLocked();
        auto updated = std::make_shared<CollectionTab>(*m_Collections[idx]);
        updated->title = trimmed;
        m_Collections[idx] = std::move(updated);
        SchedulePersistLocked();
    }
    FireObservers(CollectionsChanged);
    return true;
}

bool FileCollectorStorage::DeleteCollection(std::string_view _id)
{
    uint64_t notify = 0;
    {
        std::lock_guard lock{m_Lock};
        const size_t idx = FindCollectionIndexLocked(_id);
        if( idx == kInvalidIndex )
            return false;
        PushUndoLocked();
        const bool was_active = (m_Collections[idx]->id == m_ActiveId);
        m_Collections.erase(m_Collections.begin() + static_cast<ptrdiff_t>(idx));
        if( m_Collections.empty() ) {
            EnsureValidStateLocked();
            notify = CollectionsChanged | ActiveCollectionChanged;
        }
        else if( was_active ) {
            const size_t next_idx = std::min(idx, m_Collections.size() - 1);
            m_ActiveId = m_Collections[next_idx]->id;
            notify = CollectionsChanged | ActiveCollectionChanged;
        }
        else {
            notify = CollectionsChanged;
        }
        SchedulePersistLocked();
    }
    FireObservers(notify);
    return true;
}

bool FileCollectorStorage::SetActiveCollection(std::string_view _id)
{
    {
        std::lock_guard lock{m_Lock};
        if( m_ActiveId == _id || FindCollectionIndexLocked(_id) == kInvalidIndex )
            return false;
        m_ActiveId = std::string{_id};
        SchedulePersistLocked();
    }
    FireObservers(ActiveCollectionChanged);
    return true;
}

AddItemsResult FileCollectorStorage::AddItems(std::string_view _collection_id,
                                              std::span<const CollectedItemInput> _items)
{
    AddItemsResult result;
    if( _items.empty() )
        return result;

    struct Candidate {
        std::string path;
        std::string filename;
        std::string directory;
        bool is_dir = false;
        uint64_t size = 0;
        CollectedItemStatus status = CollectedItemStatus::Unknown;
    };

    std::vector<Candidate> candidates;
    candidates.reserve(_items.size());
    StringSet seen_in_batch;
    seen_in_batch.reserve(_items.size());

    for( const auto &raw : _items ) {
        std::string normalized = NormalizePath(raw.path);
        if( normalized.empty() ) {
            ++result.rejected_count;
            continue;
        }
        if( !seen_in_batch.insert(normalized).second ) {
            ++result.duplicate_count;
            continue;
        }
        auto [dir, name] = SplitDirectoryAndFilename(normalized);
        candidates.push_back(Candidate{
            .path = std::move(normalized),
            .filename = std::move(name),
            .directory = std::move(dir),
            .is_dir = raw.is_dir,
            .size = raw.size,
            .status = raw.status,
        });
    }

    bool changed = false;
    const int64_t now = NowUnixSeconds();
    {
        std::lock_guard lock{m_Lock};
        const size_t tab_idx = FindCollectionIndexLocked(_collection_id);
        if( tab_idx == kInvalidIndex ) {
            result.rejected_count += candidates.size();
            return result;
        }

        const auto &cur_tab = m_Collections[tab_idx];
        StringViewMap<size_t> existing_indices;
        existing_indices.reserve(cur_tab->items.size());
        for( size_t i = 0; i < cur_tab->items.size(); ++i )
            existing_indices.emplace(cur_tab->items[i].path, i);

        std::vector<Candidate> to_add;
        to_add.reserve(candidates.size());
        for( auto &cand : candidates ) {
            if( const auto it = existing_indices.find(cand.path); it != existing_indices.end() ) {
                ++result.duplicate_count;
                if( result.duplicate_indices.size() < kMaxDuplicateIndices )
                    result.duplicate_indices.push_back(it->second);
                continue;
            }
            to_add.push_back(std::move(cand));
        }

        if( !to_add.empty() ) {
            PushUndoLocked();
            auto updated = std::make_shared<CollectionTab>(*cur_tab);
            updated->items.reserve(updated->items.size() + to_add.size());
            for( auto &cand : to_add ) {
                if( IsMissingStatus(cand.status) )
                    ++updated->missing_count;
                updated->items.push_back(CollectedItem{
                    .path = std::move(cand.path),
                    .filename = std::move(cand.filename),
                    .directory = std::move(cand.directory),
                    .is_dir = cand.is_dir,
                    .size = cand.size,
                    .added_at = now,
                    .status = cand.status,
                });
            }
            m_Collections[tab_idx] = std::move(updated);
            result.added_count = to_add.size();
            changed = true;
            SchedulePersistLocked();
        }
    }

    if( changed )
        FireObservers(CollectionsChanged);
    return result;
}

size_t FileCollectorStorage::RemoveIndices(std::string_view _collection_id, std::span<const size_t> _indices)
{
    if( _indices.empty() )
        return 0;

    size_t removed = 0;
    {
        std::lock_guard lock{m_Lock};
        const size_t tab_idx = FindCollectionIndexLocked(_collection_id);
        if( tab_idx == kInvalidIndex || m_Collections[tab_idx]->items.empty() )
            return 0;

        const auto &cur_tab = m_Collections[tab_idx];
        std::vector<bool> drop(cur_tab->items.size(), false);
        for( const size_t idx : _indices ) {
            if( idx < drop.size() && !drop[idx] ) {
                drop[idx] = true;
                ++removed;
            }
        }
        if( removed == 0 )
            return 0;

        PushUndoLocked();
        auto updated = std::make_shared<CollectionTab>();
        updated->id = cur_tab->id;
        updated->title = cur_tab->title;
        updated->items.reserve(cur_tab->items.size() - removed);
        for( size_t i = 0; i < cur_tab->items.size(); ++i ) {
            if( !drop[i] ) {
                if( IsMissingStatus(cur_tab->items[i].status) )
                    ++updated->missing_count;
                updated->items.push_back(cur_tab->items[i]);
            }
        }
        m_Collections[tab_idx] = std::move(updated);
        SchedulePersistLocked();
    }
    FireObservers(CollectionsChanged);
    return removed;
}

size_t FileCollectorStorage::RemovePaths(std::string_view _collection_id, std::span<const std::string> _paths)
{
    if( _paths.empty() )
        return 0;

    StringSet targets;
    targets.reserve(_paths.size());
    for( const auto &p : _paths ) {
        if( std::string norm = NormalizePath(p); !norm.empty() )
            targets.insert(std::move(norm));
    }
    if( targets.empty() )
        return 0;

    size_t removed = 0;
    {
        std::lock_guard lock{m_Lock};
        const size_t tab_idx = FindCollectionIndexLocked(_collection_id);
        if( tab_idx == kInvalidIndex || m_Collections[tab_idx]->items.empty() )
            return 0;

        const auto &cur_tab = m_Collections[tab_idx];
        for( const auto &item : cur_tab->items ) {
            if( targets.contains(item.path) )
                ++removed;
        }
        if( removed == 0 )
            return 0;

        PushUndoLocked();
        auto updated = std::make_shared<CollectionTab>();
        updated->id = cur_tab->id;
        updated->title = cur_tab->title;
        updated->items.reserve(cur_tab->items.size() - removed);
        for( const auto &item : cur_tab->items ) {
            if( !targets.contains(item.path) ) {
                if( IsMissingStatus(item.status) )
                    ++updated->missing_count;
                updated->items.push_back(item);
            }
        }
        m_Collections[tab_idx] = std::move(updated);
        SchedulePersistLocked();
    }
    FireObservers(CollectionsChanged);
    return removed;
}

size_t FileCollectorStorage::RemoveMissingItems(std::string_view _collection_id)
{
    size_t removed = 0;
    {
        std::lock_guard lock{m_Lock};
        const size_t tab_idx = FindCollectionIndexLocked(_collection_id);
        if( tab_idx == kInvalidIndex )
            return 0;
        const auto &cur_tab = m_Collections[tab_idx];
        removed = cur_tab->missing_count;
        if( removed == 0 )
            return 0;

        PushUndoLocked();
        auto updated = std::make_shared<CollectionTab>();
        updated->id = cur_tab->id;
        updated->title = cur_tab->title;
        updated->items.reserve(cur_tab->items.size() - removed);
        for( const auto &item : cur_tab->items ) {
            if( !IsMissingStatus(item.status) )
                updated->items.push_back(item);
        }
        updated->missing_count = 0;
        m_Collections[tab_idx] = std::move(updated);
        SchedulePersistLocked();
    }
    FireObservers(CollectionsChanged);
    return removed;
}

size_t FileCollectorStorage::ClearCollection(std::string_view _collection_id)
{
    size_t removed = 0;
    {
        std::lock_guard lock{m_Lock};
        const size_t tab_idx = FindCollectionIndexLocked(_collection_id);
        if( tab_idx == kInvalidIndex || m_Collections[tab_idx]->items.empty() )
            return 0;
        const auto &cur_tab = m_Collections[tab_idx];
        PushUndoLocked();
        removed = cur_tab->items.size();
        auto updated = std::make_shared<CollectionTab>();
        updated->id = cur_tab->id;
        updated->title = cur_tab->title;
        m_Collections[tab_idx] = std::move(updated);
        SchedulePersistLocked();
    }
    FireObservers(CollectionsChanged);
    return removed;
}

bool FileCollectorStorage::ReorderItems(std::string_view _collection_id,
                                        std::span<const size_t> _source_indices,
                                        size_t _target_index)
{
    if( _source_indices.empty() )
        return false;

    {
        std::lock_guard lock{m_Lock};
        const size_t tab_idx = FindCollectionIndexLocked(_collection_id);
        if( tab_idx == kInvalidIndex || m_Collections[tab_idx]->items.size() < 2 )
            return false;

        const auto &cur_tab = m_Collections[tab_idx];
        std::vector<bool> moving(cur_tab->items.size(), false);
        size_t moving_count = 0;
        for( const size_t idx : _source_indices ) {
            if( idx < moving.size() && !moving[idx] ) {
                moving[idx] = true;
                ++moving_count;
            }
        }
        if( moving_count == 0 || moving_count == cur_tab->items.size() )
            return false;

        const size_t clamped_target = std::min(_target_index, cur_tab->items.size());
        size_t insert_pos = 0;
        for( size_t i = 0; i < clamped_target; ++i ) {
            if( !moving[i] )
                ++insert_pos;
        }

        std::vector<CollectedItem> moved_items;
        std::vector<CollectedItem> remaining_items;
        moved_items.reserve(moving_count);
        remaining_items.reserve(cur_tab->items.size() - moving_count);
        for( size_t i = 0; i < cur_tab->items.size(); ++i ) {
            if( moving[i] )
                moved_items.push_back(cur_tab->items[i]);
            else
                remaining_items.push_back(cur_tab->items[i]);
        }

        std::vector<CollectedItem> reordered;
        reordered.reserve(cur_tab->items.size());
        reordered.insert(
            reordered.end(), remaining_items.begin(), remaining_items.begin() + static_cast<ptrdiff_t>(insert_pos));
        reordered.insert(reordered.end(), moved_items.begin(), moved_items.end());
        reordered.insert(
            reordered.end(), remaining_items.begin() + static_cast<ptrdiff_t>(insert_pos), remaining_items.end());

        if( reordered == cur_tab->items )
            return false;

        PushUndoLocked();
        auto updated = std::make_shared<CollectionTab>();
        updated->id = cur_tab->id;
        updated->title = cur_tab->title;
        updated->missing_count = cur_tab->missing_count;
        updated->items = std::move(reordered);
        m_Collections[tab_idx] = std::move(updated);
        SchedulePersistLocked();
    }
    FireObservers(CollectionsChanged);
    return true;
}

bool FileCollectorStorage::CanUndo() const
{
    std::lock_guard lock{m_Lock};
    return !m_UndoStack.empty();
}

bool FileCollectorStorage::CanRedo() const
{
    std::lock_guard lock{m_Lock};
    return !m_RedoStack.empty();
}

bool FileCollectorStorage::Undo()
{
    {
        std::lock_guard lock{m_Lock};
        if( m_UndoStack.empty() )
            return false;
        Snapshot current{.collections = m_Collections, .active_id = m_ActiveId};
        m_RedoStack.push_back(std::move(current));
        Snapshot prev = std::move(m_UndoStack.back());
        m_UndoStack.pop_back();
        m_Collections = std::move(prev.collections);
        m_ActiveId = std::move(prev.active_id);
        EnsureValidStateLocked();
        SchedulePersistLocked();
    }
    FireObservers(CollectionsChanged | ActiveCollectionChanged);
    return true;
}

bool FileCollectorStorage::Redo()
{
    {
        std::lock_guard lock{m_Lock};
        if( m_RedoStack.empty() )
            return false;
        Snapshot current{.collections = m_Collections, .active_id = m_ActiveId};
        m_UndoStack.push_back(std::move(current));
        Snapshot next = std::move(m_RedoStack.back());
        m_RedoStack.pop_back();
        m_Collections = std::move(next.collections);
        m_ActiveId = std::move(next.active_id);
        EnsureValidStateLocked();
        SchedulePersistLocked();
    }
    FireObservers(CollectionsChanged | ActiveCollectionChanged);
    return true;
}

bool FileCollectorStorage::ApplyStatusUpdates(std::string_view _collection_id,
                                              std::span<const PathProbeResult> _updates)
{
    if( _updates.empty() )
        return false;

    // Build hash index BEFORE locking so m_Lock is held only for a fast linear scan.
    StringViewMap<const PathProbeResult *> update_by_path;
    update_by_path.reserve(_updates.size());
    for( const auto &upd : _updates ) {
        if( !upd.path.empty() )
            update_by_path[upd.path] = &upd;
    }
    if( update_by_path.empty() )
        return false;

    bool status_changed = false;
    bool metadata_changed = false;
    {
        std::lock_guard lock{m_Lock};
        const size_t tab_idx = FindCollectionIndexLocked(_collection_id);
        if( tab_idx == kInvalidIndex )
            return false;

        const auto &cur_tab = m_Collections[tab_idx];
        for( const auto &item : cur_tab->items ) {
            const auto it = update_by_path.find(item.path);
            if( it == update_by_path.end() )
                continue;
            const PathProbeResult &upd = *it->second;
            if( item.status != upd.status )
                status_changed = true;
            if( upd.status == CollectedItemStatus::Valid && (item.is_dir != upd.is_dir || item.size != upd.size) )
                metadata_changed = true;
            if( status_changed && metadata_changed )
                break;
        }

        if( !status_changed && !metadata_changed )
            return false;

        auto updated = std::make_shared<CollectionTab>(*cur_tab);
        size_t missing = 0;
        for( auto &item : updated->items ) {
            if( const auto it = update_by_path.find(item.path); it != update_by_path.end() ) {
                const PathProbeResult &upd = *it->second;
                item.status = upd.status;
                if( upd.status == CollectedItemStatus::Valid ) {
                    item.is_dir = upd.is_dir;
                    item.size = upd.size;
                }
            }
            if( IsMissingStatus(item.status) )
                ++missing;
        }
        updated->missing_count = missing;
        m_Collections[tab_idx] = std::move(updated);
        if( metadata_changed )
            SchedulePersistLocked();
    }

    FireObservers(ItemsStatusChanged);
    return true;
}

void FileCollectorStorage::SchedulePersistLocked()
{
    if( m_StoragePath.empty() || m_LoadFailed )
        return;

    if( !m_AsyncPersistence ) {
        std::lock_guard persist_lock{m_PersistState->lock};
        m_PersistState->write_failed =
            !WriteAtomicallyToPath(m_StoragePath, SerializeSnapshot(m_Collections, m_ActiveId));
        if( m_PersistState->write_failed )
            os_log_error(OS_LOG_DEFAULT, "File Collector could not save its collections.");
        return;
    }

    auto state = m_PersistState;
    {
        std::lock_guard persist_lock{state->lock};
        state->pending_collections = m_Collections;
        state->pending_active_id = m_ActiveId;
        state->dirty = true;
        if( state->in_flight )
            return;
        state->in_flight = true;
    }

    std::thread([state = std::move(state)] {
        while( true ) {
            CollectionsVec cols;
            std::string active_id;
            {
                std::lock_guard persist_lock{state->lock};
                if( !state->dirty ) {
                    state->in_flight = false;
                    state->cv.notify_all();
                    return;
                }
                cols = std::move(state->pending_collections);
                active_id = std::move(state->pending_active_id);
                state->dirty = false;
            }
            const bool saved = WriteAtomicallyToPath(state->storage_path, SerializeSnapshot(cols, active_id));
            if( !saved )
                os_log_error(OS_LOG_DEFAULT, "File Collector could not save its collections.");
            bool status_changed = false;
            {
                std::lock_guard persist_lock{state->lock};
                status_changed = state->write_failed != !saved;
                state->write_failed = !saved;
            }
            if( status_changed && state->on_async_save_status_change )
                state->on_async_save_status_change(!saved);
        }
    }).detach();
}

bool FileCollectorStorage::HasPersistenceFailure() const
{
    const std::lock_guard lock{m_PersistState->lock};
    return m_PersistState->write_failed;
}

bool FileCollectorStorage::FlushPersistence()
{
    if( m_StoragePath.empty() || m_LoadFailed )
        return true;

    const auto state = m_PersistState;
    bool saved = false;
    while( true ) {
        {
            std::unique_lock persist_lock{state->lock};
            state->cv.wait(persist_lock, [&] { return !state->in_flight; });
        }
        std::lock_guard lock{m_Lock};
        std::lock_guard persist_lock{state->lock};
        if( state->in_flight )
            continue;
        if( !state->write_failed )
            return true;
        saved = WriteAtomicallyToPath(m_StoragePath, SerializeSnapshot(m_Collections, m_ActiveId));
        state->write_failed = !saved;
        break;
    }
    if( !saved )
        os_log_error(OS_LOG_DEFAULT, "File Collector could not save its collections on flush.");
    else if( state->on_async_save_status_change )
        state->on_async_save_status_change(false);
    return saved;
}

bool FileCollectorStorage::LoadFromDisk()
{
    if( m_StoragePath.empty() )
        return true;

    struct stat status{};
    if( ::lstat(m_StoragePath.c_str(), &status) != 0 )
        return errno == ENOENT;
    if( !S_ISREG(status.st_mode) )
        return false;

    std::ifstream ifs(m_StoragePath, std::ios::binary);
    if( !ifs.is_open() )
        return false;

    std::ostringstream oss;
    oss << ifs.rdbuf();
    if( ifs.bad() || !oss )
        return false;
    const auto json = oss.str();
    nc::config::Document root;
    root.Parse(json.data(), json.size());
    if( root.HasParseError() || !root.IsObject() )
        return false;
    const auto version = root.FindMember(kKeyVersion);
    const auto cols_it = root.FindMember(kKeyCollections);
    if( version == root.MemberEnd() || !version->value.IsInt64() ||
        version->value.GetInt64() != kCurrentSchemaVersion || cols_it == root.MemberEnd() || !cols_it->value.IsArray() )
        return false;
    const auto active = root.FindMember(kKeyActiveId);
    if( active == root.MemberEnd() || !active->value.IsString() )
        return false;
    std::string active_id{active->value.GetString(), active->value.GetStringLength()};

    CollectionsVec loaded;
    StringSet ids;
    for( const auto &col_val : cols_it->value.GetArray() ) {
        if( !col_val.IsObject() )
            return false;
        const auto id = col_val.FindMember(kKeyId);
        const auto title = col_val.FindMember(kKeyTitle);
        const auto items = col_val.FindMember(kKeyItems);
        if( id == col_val.MemberEnd() || !id->value.IsString() || title == col_val.MemberEnd() ||
            !title->value.IsString() || items == col_val.MemberEnd() || !items->value.IsArray() )
            return false;

        auto tab = std::make_shared<CollectionTab>();
        tab->id.assign(id->value.GetString(), id->value.GetStringLength());
        tab->title = TrimTitle({title->value.GetString(), title->value.GetStringLength()});
        if( tab->id.empty() || !ids.insert(tab->id).second || tab->title.empty() )
            return false;

        StringSet seen;
        tab->items.reserve(items->value.Size());
        seen.reserve(items->value.Size());
        for( const auto &item_val : items->value.GetArray() ) {
            if( !item_val.IsObject() )
                return false;
            const auto path = item_val.FindMember(kKeyPath);
            const auto is_dir = item_val.FindMember(kKeyIsDir);
            const auto size = item_val.FindMember(kKeySize);
            const auto added_at = item_val.FindMember(kKeyAddedAt);
            if( path == item_val.MemberEnd() || !path->value.IsString() || is_dir == item_val.MemberEnd() ||
                !is_dir->value.IsBool() || size == item_val.MemberEnd() || !size->value.IsUint64() ||
                added_at == item_val.MemberEnd() || !added_at->value.IsInt64() )
                return false;

            std::string norm = NormalizePath({path->value.GetString(), path->value.GetStringLength()});
            if( norm.empty() || !seen.insert(norm).second )
                return false;

            auto [dir, name] = SplitDirectoryAndFilename(norm);
            CollectedItem item;
            item.path = std::move(norm);
            item.filename = std::move(name);
            item.directory = std::move(dir);
            item.is_dir = is_dir->value.GetBool();
            item.size = size->value.GetUint64();
            item.added_at = added_at->value.GetInt64();
            item.status = CollectedItemStatus::Unknown;
            tab->items.push_back(std::move(item));
        }
        RecomputeMissingCount(*tab);
        loaded.push_back(std::move(tab));
    }
    if( !ids.contains(active_id) )
        return false;

    std::lock_guard lock{m_Lock};
    m_Collections = std::move(loaded);
    m_ActiveId = std::move(active_id);
    return true;
}

FileCollectorStorage::ObservationTicket FileCollectorStorage::ObserveChanges(uint64_t _mask,
                                                                             std::function<void()> _callback)
{
    return AddObserver(std::move(_callback), _mask);
}

} // namespace nc::panel
