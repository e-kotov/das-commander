// Copyright (C) 2026 Marian Vid. Subject to GNU General Public License version 3.
#include "S3Host.h"
#include "Cache.h"
#include "Client.h"
#include "CurlHttpClient.h"
#include "File.h"
#include "PathMapper.h"
#include "../ListingInput.h"
#include <VFS/VFSListing.h>
#include <strings.h>
#include <sys/dirent.h>
#include <sys/stat.h>

namespace nc::vfs {

const char *S3Host::UniqueTag = "net_s3";

static constexpr uint16_t g_S3DirectoryMode = S_IRUSR | S_IWUSR | S_IXUSR | S_IFDIR;
static constexpr uint16_t g_S3RegularFileMode = S_IRUSR | S_IWUSR | S_IFREG;
static constexpr uint64_t g_S3SingleCopyLimit = 5ull * 1024 * 1024 * 1024; // CopyObject's hard limit
static constexpr uint64_t g_S3CopyPartSize = 512ull * 1024 * 1024;

struct S3Host::State {
    State(const s3::HostConfiguration &_config, std::shared_ptr<s3::HttpClientPool> _pool)
        : mapper(_config.bucket), client(MakeClientConfig(_config), std::move(_pool))
    {
    }

    static s3::ClientConfig MakeClientConfig(const s3::HostConfiguration &_config)
    {
        s3::ClientConfig c;
        c.credentials = s3::Credentials{
            .access_key = _config.access_key, .secret_key = _config.secret_key, .session_token = _config.session_token};
        c.region = _config.region.empty() ? "us-east-1" : _config.region;
        c.endpoint = s3::ParseEndpoint(_config.endpoint);
        if( !_config.endpoint.empty() && !c.endpoint )
            throw ErrorException(Error{Error::POSIX, EINVAL});
        c.path_style = _config.path_style;
        return c;
    }

    s3::PathMapper mapper;
    s3::Client client;
    s3::Cache cache;
};

static VFSConfiguration S3ComposeConfiguration(s3::HostConfiguration _config)
{
    _config.ComposeVerbose();
    return VFSConfiguration{std::move(_config)};
}

static VFSStat S3MakeStat(bool _is_directory, int64_t _size, std::time_t _mtime)
{
    VFSStat st;
    st.mode = _is_directory ? g_S3DirectoryMode : g_S3RegularFileMode;
    st.meaning.mode = true;
    if( !_is_directory && _size >= 0 ) {
        st.size = static_cast<uint64_t>(_size);
        st.meaning.size = true;
    }
    if( _mtime >= 0 ) {
        st.mtime.tv_sec = st.ctime.tv_sec = st.btime.tv_sec = _mtime;
        st.meaning.mtime = st.meaning.ctime = st.meaning.btime = true;
    }
    return st;
}

static Error S3PosixError(int _code)
{
    return Error{Error::POSIX, _code};
}

S3Host::S3Host(const s3::HostConfiguration &_config, std::shared_ptr<s3::HttpClientPool> _pool)
    : S3Host(S3ComposeConfiguration(_config), std::move(_pool))
{
}

S3Host::S3Host(const VFSConfiguration &_config, std::shared_ptr<s3::HttpClientPool> _pool)
    : Host(_config.Get<s3::HostConfiguration>().Junction(), nullptr, UniqueTag), m_Configuration(_config)
{
    Init(std::move(_pool));
}

S3Host::~S3Host() = default;

void S3Host::Init(std::shared_ptr<s3::HttpClientPool> _pool)
{
    if( !_pool )
        _pool = std::make_shared<s3::HttpClientPool>([] { return std::make_unique<s3::CurlHttpClient>(); });
    I = std::make_unique<State>(Config(), std::move(_pool));

    // Fail early with a meaningful error if the credentials or the endpoint are wrong.
    std::expected<void, Error> probe;
    if( I->mapper.HasFixedBucket() ) {
        const auto page = I->client.ListObjects(Config().bucket, "", "/", "", 1);
        if( !page )
            probe = std::unexpected(page.error());
    }
    else {
        const auto buckets = I->client.ListBuckets();
        if( !buckets )
            probe = std::unexpected(buckets.error());
        else {
            std::vector<s3::Entry> entries;
            for( const auto &b : *buckets )
                entries.push_back(s3::Entry{.name = b.name, .is_directory = true, .mtime = b.creation_date});
            I->cache.CommitListing("/", std::move(entries));
        }
    }
    if( !probe )
        throw ErrorException(probe.error());
}

VFSMeta S3Host::Meta()
{
    VFSMeta m;
    m.Tag = UniqueTag;
    m.SpawnWithConfig = []([[maybe_unused]] const VFSHostPtr &_parent,
                           const VFSConfiguration &_config,
                           [[maybe_unused]] VFSCancelChecker _cancel_checker) {
        return std::make_shared<S3Host>(_config);
    };
    return m;
}

VFSConfiguration S3Host::Configuration() const
{
    return m_Configuration;
}

const s3::HostConfiguration &S3Host::Config() const noexcept
{
    return m_Configuration.GetUnchecked<s3::HostConfiguration>();
}

s3::Client &S3Host::Client() noexcept
{
    return I->client;
}

s3::Cache &S3Host::Cache() noexcept
{
    return I->cache;
}

std::optional<s3::Location> S3Host::Map(std::string_view _path) const
{
    return I->mapper.Map(_path);
}

const std::string &S3Host::ConnectionID() const noexcept
{
    return Config().connection_id;
}

bool S3Host::IsSameLocation(std::string_view _path, const S3Host &_other, std::string_view _other_path) const
{
    const auto location = Map(_path);
    if( !location || location->IsServiceRoot() || location != _other.Map(_other_path) )
        return false;

    const auto &config = Config();
    const auto &other = _other.Config();
    if( config.endpoint.empty() && other.endpoint.empty() ) {
        // AWS bucket names are unique within a partition, including across regional endpoints.
        const auto partition = [](std::string_view _region) {
            if( _region.starts_with("cn-") )
                return "aws-cn";
            if( _region.starts_with("us-gov-") )
                return "aws-us-gov";
            return "aws";
        };
        return std::string_view{partition(config.region)} == partition(other.region);
    }

    const auto endpoint = I->client.EndpointForBucket(location->bucket);
    const auto other_endpoint = _other.I->client.EndpointForBucket(location->bucket);

    const auto port = [](const s3::Endpoint &_endpoint) {
        if( _endpoint.port > 0 )
            return _endpoint.port;
        return _endpoint.https ? 443 : 80;
    };
    return endpoint.https == other_endpoint.https && port(endpoint) == port(other_endpoint) &&
           strcasecmp(endpoint.host.c_str(), other_endpoint.host.c_str()) == 0;
}

bool S3Host::IsWritable() const
{
    return true;
}

bool S3Host::IsCaseSensitiveAtPath([[maybe_unused]] std::string_view _dir) const
{
    return true;
}

std::expected<std::vector<s3::Entry>, Error>
S3Host::ListDirectory(const std::string &_dir_path, bool _force_refresh, const VFSCancelChecker &_cancel_checker)
{
    if( _force_refresh )
        I->cache.Discard(_dir_path);
    else if( auto cached = I->cache.Listing(_dir_path) )
        return std::move(*cached);

    const auto location = Map(_dir_path);
    if( !location )
        return std::unexpected(S3PosixError(EINVAL));

    std::vector<s3::Entry> entries;
    if( location->IsServiceRoot() ) {
        const auto buckets = I->client.ListBuckets(_cancel_checker);
        if( !buckets )
            return std::unexpected(buckets.error());
        for( const auto &b : *buckets )
            entries.push_back(s3::Entry{.name = b.name, .is_directory = true, .mtime = b.creation_date});
    }
    else {
        const std::string prefix = location->DirectoryPrefix();
        const auto rc = I->client.ListAllObjects(
            location->bucket,
            prefix,
            "/",
            [&](const s3::Client::Page &_page) {
                for( const auto &object : _page.objects ) {
                    if( object.key.size() <= prefix.size() )
                        continue; // the "directory marker" object itself
                    std::string name = object.key.substr(prefix.size());
                    if( name.contains('/') )
                        continue;
                    entries.push_back(
                        s3::Entry{.name = std::move(name), .size = object.size, .mtime = object.last_modified});
                }
                for( const auto &common : _page.common_prefixes ) {
                    if( common.size() <= prefix.size() + 1 )
                        continue; // an empty path component, e.g. "a//b"
                    std::string name = common.substr(prefix.size(), common.size() - prefix.size() - 1);
                    if( name.contains('/') )
                        continue;
                    entries.push_back(s3::Entry{.name = std::move(name), .is_directory = true});
                }
                return true;
            },
            _cancel_checker);
        if( !rc )
            return std::unexpected(rc.error());
    }

    I->cache.CommitListing(_dir_path, entries);
    if( auto cached = I->cache.Listing(_dir_path) ) // the cache sorts and de-duplicates the entries
        return std::move(*cached);
    return entries;
}

std::expected<VFSListingPtr, Error>
S3Host::FetchDirectoryListing(std::string_view _path, unsigned long _flags, const VFSCancelChecker &_cancel_checker)
{
    const std::string path = s3::EnsureTrailingSlash(_path);
    auto entries = ListDirectory(path, (_flags & VFSFlags::F_ForceRefresh) != 0, _cancel_checker);
    if( !entries )
        return std::unexpected(entries.error());

    using nc::base::variable_container;
    ListingInput listing;
    listing.hosts[0] = shared_from_this();
    listing.directories[0] = path;
    listing.sizes.reset(variable_container<>::type::dense);
    listing.mtimes.reset(variable_container<>::type::sparse);
    listing.ctimes.reset(variable_container<>::type::sparse);
    listing.btimes.reset(variable_container<>::type::sparse);

    int index = 0;
    const auto add = [&](const std::string &_name, bool _is_dir, int64_t _size, std::time_t _mtime) {
        listing.filenames.emplace_back(_name);
        listing.unix_modes.emplace_back(_is_dir ? g_S3DirectoryMode : g_S3RegularFileMode);
        listing.unix_types.emplace_back(_is_dir ? DT_DIR : DT_REG);
        listing.sizes.insert(index, (_is_dir || _size < 0) ? ListingInput::unknown_size : static_cast<uint64_t>(_size));
        if( _mtime >= 0 ) {
            listing.mtimes.insert(index, _mtime);
            listing.ctimes.insert(index, _mtime);
            listing.btimes.insert(index, _mtime);
        }
        ++index;
    };

    if( !(_flags & VFSFlags::F_NoDotDot) && path != "/" )
        add("..", true, -1, -1);
    for( const auto &e : *entries )
        add(e.name, e.is_directory, e.size, e.mtime);

    return VFSListing::Build(std::move(listing));
}

std::expected<void, Error>
S3Host::IterateDirectoryListing(std::string_view _path, const std::function<bool(const VFSDirEnt &_dirent)> &_handler)
{
    const auto entries = ListDirectory(s3::EnsureTrailingSlash(_path), false, nullptr);
    if( !entries )
        return std::unexpected(entries.error());
    for( const auto &e : *entries ) {
        VFSDirEnt dirent;
        dirent.name = e.name;
        dirent.type = e.is_directory ? VFSDirEnt::Dir : VFSDirEnt::Reg;
        if( !_handler(dirent) )
            return std::unexpected(S3PosixError(ECANCELED));
    }
    return {};
}

std::expected<VFSStat, Error>
S3Host::Stat(std::string_view _path, unsigned long _flags, const VFSCancelChecker &_cancel_checker)
{
    const auto location = Map(_path);
    if( !location )
        return std::unexpected(S3PosixError(EINVAL));
    if( location->IsServiceRoot() || location->IsBucketRoot() )
        return S3MakeStat(true, -1, -1);

    const std::string path(_path);
    if( const auto lookup = I->cache.Item(path); lookup.parent_cached && !(_flags & VFSFlags::F_ForceRefresh) ) {
        if( !lookup.entry )
            return std::unexpected(S3PosixError(ENOENT));
        return S3MakeStat(lookup.entry->is_directory, lookup.entry->size, lookup.entry->mtime);
    }

    // Directory prefixes take precedence over a same-named object, as in listings.
    const auto page = I->client.ListObjects(location->bucket, location->DirectoryPrefix(), "/", "", 1, _cancel_checker);
    if( !page && page.error() != S3PosixError(EACCES) )
        return std::unexpected(page.error());
    if( page && (!page->objects.empty() || !page->common_prefixes.empty()) )
        return S3MakeStat(true, -1, -1);
    if( path.ends_with('/') )
        return std::unexpected(page ? S3PosixError(ENOENT) : page.error());

    const auto info = I->client.HeadObject(location->bucket, location->key, _cancel_checker);
    if( !info )
        return std::unexpected(info.error());
    return S3MakeStat(false, info->size, info->last_modified);
}

std::expected<VFSStatFS, Error> S3Host::StatFS([[maybe_unused]] std::string_view _path,
                                               [[maybe_unused]] const VFSCancelChecker &_cancel_checker)
{
    VFSStatFS stat;
    stat.volume_name = Config().verbose;
    return stat;
}

std::expected<void, Error>
S3Host::CreateDirectory(std::string_view _path, [[maybe_unused]] int _mode, const VFSCancelChecker &_cancel_checker)
{
    const auto location = Map(_path);
    if( !location )
        return std::unexpected(S3PosixError(EINVAL));
    if( location->IsServiceRoot() || (location->IsBucketRoot() && I->mapper.HasFixedBucket()) )
        return std::unexpected(S3PosixError(EEXIST));

    if( location->IsBucketRoot() ) {
        if( const auto rc = I->client.CreateBucket(location->bucket, _cancel_checker); !rc )
            return rc;
    }
    else {
        const std::string marker = location->DirectoryPrefix();
        if( const auto rc = I->client.PutObject(location->bucket, marker, {}, _cancel_checker); !rc )
            return rc;
    }

    const auto split = s3::SplitParent(_path);
    if( split ) {
        I->cache.CommitUpsert(std::string(_path),
                              s3::Entry{.name = split->second, .is_directory = true, .mtime = std::time(nullptr)});
        I->cache.Discard(s3::EnsureTrailingSlash(_path));
    }
    return {};
}

std::expected<void, Error> S3Host::RemoveDirectory(std::string_view _path, const VFSCancelChecker &_cancel_checker)
{
    const auto location = Map(_path);
    if( !location )
        return std::unexpected(S3PosixError(EINVAL));
    if( location->IsServiceRoot() || (location->IsBucketRoot() && I->mapper.HasFixedBucket()) )
        return std::unexpected(S3PosixError(EPERM));

    if( location->IsBucketRoot() ) {
        if( const auto rc = I->client.DeleteBucket(location->bucket, _cancel_checker); !rc )
            return rc;
    }
    else {
        // POSIX semantics: refuse to remove a directory that still has contents.
        const auto page =
            I->client.ListObjects(location->bucket, location->DirectoryPrefix(), "/", "", 2, _cancel_checker);
        if( !page )
            return std::unexpected(page.error());
        for( const auto &object : page->objects )
            if( object.key != location->DirectoryPrefix() )
                return std::unexpected(S3PosixError(ENOTEMPTY));
        if( page->is_truncated || !page->common_prefixes.empty() )
            return std::unexpected(S3PosixError(ENOTEMPTY));

        if( const auto rc = I->client.DeleteObject(location->bucket, location->DirectoryPrefix(), _cancel_checker);
            !rc )
            return rc;
    }

    I->cache.DiscardSubtree(s3::EnsureTrailingSlash(_path));
    I->cache.CommitRemove(std::string(_path));
    return {};
}

std::expected<void, Error> S3Host::Unlink(std::string_view _path, const VFSCancelChecker &_cancel_checker)
{
    const auto location = Map(_path);
    if( !location || location->key.empty() )
        return std::unexpected(S3PosixError(EINVAL));
    if( const auto rc = I->client.DeleteObject(location->bucket, location->key, _cancel_checker); !rc )
        return rc;
    I->cache.CommitRemove(std::string(_path));
    return {};
}

std::expected<s3::ObjectInfo, Error> S3Host::ReadFileVersion(std::string_view _path,
                                                             const VFSCancelChecker &_cancel_checker)
{
    const auto location = Map(_path);
    if( !location || location->key.empty() )
        return std::unexpected(S3PosixError(EINVAL));
    return I->client.HeadObject(location->bucket, location->key, _cancel_checker);
}

std::expected<void, Error> S3Host::DeleteObjectVersion(const s3::Location &_location,
                                                       const s3::ObjectInfo &_version,
                                                       const VFSCancelChecker &_cancel_checker)
{
    if( _version.etag.empty() )
        return std::unexpected(S3PosixError(ENOTSUP));
    const auto current = I->client.HeadObject(_location.bucket, _location.key, _cancel_checker);
    if( !current ) {
        // A previous attempt can delete the source even if its response was lost.
        if( current.error() == S3PosixError(ENOENT) )
            return {};
        return std::unexpected(current.error());
    }
    if( *current != _version )
        return std::unexpected(S3PosixError(EBUSY));
    // HEAD also checks size and timestamp. If-Match covers writes between HEAD and DELETE on supporting servers.
    const auto deleted = I->client.DeleteObject(_location.bucket, _location.key, _cancel_checker, _version.etag);
    if( !deleted && deleted.error() == S3PosixError(EEXIST) )
        return std::unexpected(S3PosixError(EBUSY));
    return deleted;
}

std::expected<void, Error> S3Host::DeleteFileVersion(std::string_view _path,
                                                     const s3::ObjectInfo &_version,
                                                     const VFSCancelChecker &_cancel_checker)
{
    const auto location = Map(_path);
    if( !location || location->key.empty() )
        return std::unexpected(S3PosixError(EINVAL));
    const auto deleted = DeleteObjectVersion(*location, _version, _cancel_checker);
    if( deleted )
        I->cache.CommitRemove(std::string(_path));
    return deleted;
}

std::expected<std::shared_ptr<VFSFile>, Error> S3Host::CreateFile(std::string_view _path,
                                                                  [[maybe_unused]] const VFSCancelChecker &_cancel)
{
    const auto location = Map(_path);
    if( !location || location->key.empty() )
        return std::unexpected(S3PosixError(EINVAL));
    return std::make_shared<s3::File>(_path, std::static_pointer_cast<S3Host>(shared_from_this()));
}

std::expected<std::shared_ptr<VFSFile>, Error> S3Host::CreateFileForVersion(std::string_view _path,
                                                                            const s3::ObjectInfo &_version)
{
    const auto location = Map(_path);
    if( !location || location->key.empty() || _version.size < 0 )
        return std::unexpected(S3PosixError(EINVAL));
    if( _version.etag.empty() )
        return std::unexpected(S3PosixError(ENOTSUP));
    return std::make_shared<s3::File>(_path, std::static_pointer_cast<S3Host>(shared_from_this()), _version);
}

std::expected<std::string, Error> S3Host::CopyObject(const s3::Location &_from,
                                                     const s3::Location &_to,
                                                     const s3::ObjectInfo &_source,
                                                     const VFSCancelChecker &_cancel_checker)
{
    if( _source.etag.empty() || _source.size < 0 )
        return std::unexpected(S3PosixError(ENOTSUP));
    const auto size = static_cast<uint64_t>(_source.size);
    if( size <= g_S3SingleCopyLimit )
        return I->client.CopyObject(_from.bucket, _from.key, _to.bucket, _to.key, _cancel_checker, _source.etag);

    const auto upload_id = I->client.CreateMultipartUpload(_to.bucket, _to.key, _cancel_checker);
    if( !upload_id )
        return std::unexpected(upload_id.error());

    std::vector<s3::CompletedPart> parts;
    int number = 1;
    for( uint64_t offset = 0; offset < size; offset += g_S3CopyPartSize, ++number ) {
        const uint64_t last = std::min(offset + g_S3CopyPartSize, size) - 1;
        auto etag = I->client.UploadPartCopy(_from.bucket,
                                             _from.key,
                                             offset,
                                             last,
                                             _to.bucket,
                                             _to.key,
                                             *upload_id,
                                             number,
                                             _cancel_checker,
                                             _source.etag);
        if( !etag ) {
            std::ignore = I->client.AbortMultipartUpload(_to.bucket, _to.key, *upload_id);
            return std::unexpected(etag.error());
        }
        parts.push_back(s3::CompletedPart{.number = number, .etag = std::move(*etag)});
    }
    const auto rc = I->client.CompleteMultipartUpload(_to.bucket, _to.key, *upload_id, parts, _cancel_checker, true);
    if( !rc )
        std::ignore = I->client.AbortMultipartUpload(_to.bucket, _to.key, *upload_id);
    return rc;
}

bool S3Host::RenameState::HasInstalledCopy() const noexcept
{
    if( const auto file = std::get_if<FileRenameState>(&m_Progress) )
        return !file->installed_etag.empty();
    if( const auto directory = std::get_if<DirectoryProgress>(&m_Progress) )
        return directory->next_copy != 0;
    return false;
}

std::expected<void, Error> S3Host::VerifyInstalledCopy(const s3::Location &_to,
                                                       int64_t _size,
                                                       std::string_view _etag,
                                                       const VFSCancelChecker &_cancel_checker)
{
    const auto installed = I->client.HeadObject(_to.bucket, _to.key, _cancel_checker);
    if( !installed )
        return std::unexpected(installed.error());
    if( _etag.empty() || installed->etag != _etag || installed->size != _size )
        return std::unexpected(S3PosixError(EBUSY));
    return {};
}

std::expected<void, Error> S3Host::RenameDirectory(const s3::Location &_from,
                                                   const s3::Location &_to,
                                                   RenameState::DirectoryProgress &_progress,
                                                   const VFSCancelChecker &_cancel_checker)
{
    const std::string from_prefix = _from.DirectoryPrefix();
    const std::string to_prefix = _to.DirectoryPrefix();
    if( to_prefix.starts_with(from_prefix) && _from.bucket == _to.bucket )
        return std::unexpected(S3PosixError(EINVAL)); // moving a directory into itself

    if( _progress.objects.empty() ) {
        // Snapshot the keys before writing anything. Retain the snapshot through retries.
        std::vector<RenameState::DirectoryObject> objects;
        const auto listed = I->client.ListAllObjects(
            _from.bucket,
            from_prefix,
            "",
            [&](const s3::Client::Page &_page) {
                for( const auto &entry : _page.objects )
                    objects.push_back({.source = entry, .installed_etag = {}});
                return true;
            },
            _cancel_checker);
        if( !listed )
            return listed;
        if( objects.empty() )
            return std::unexpected(S3PosixError(ENOENT));
        _progress.objects = std::move(objects);
    }

    const auto destination_for = [&](const s3::ObjectEntry &_source) {
        return s3::Location{.bucket = _to.bucket, .key = to_prefix + _source.key.substr(from_prefix.size())};
    };
    for( ; _progress.next_copy < _progress.objects.size(); ++_progress.next_copy ) {
        if( _cancel_checker && _cancel_checker() )
            return std::unexpected(S3PosixError(ECANCELED));
        auto &object = _progress.objects[_progress.next_copy];
        const auto &source = object.source;
        const auto dst = destination_for(source);
        if( source.size == 0 && source.key.ends_with('/') ) {
            // Some endpoints expose empty markers as directories and only accept PUT for them.
            const auto copied =
                I->client.PutObject(dst.bucket, dst.key, {}, _cancel_checker, true, &object.installed_etag);
            if( !copied )
                return copied;
            // An endpoint can omit the PUT ETag. Require the known empty marker tag before deleting its source.
            if( object.installed_etag.empty() )
                object.installed_etag = source.etag;
        }
        else {
            const auto copied =
                CopyObject({.bucket = _from.bucket, .key = source.key},
                           dst,
                           {.size = source.size, .last_modified = source.last_modified, .etag = source.etag},
                           _cancel_checker);
            if( !copied )
                return std::unexpected(copied.error());
            object.installed_etag = *copied;
        }
    }

    if( !_progress.cleaning ) {
        // Keep every source until the copy phase succeeds, then remove children before their markers.
        std::ranges::sort(_progress.objects, std::greater{}, [](const RenameState::DirectoryObject &_object) {
            return _object.source.key.size();
        });
        _progress.cleaning = true;
    }
    for( ; _progress.next_delete < _progress.objects.size(); ++_progress.next_delete ) {
        const auto &object = _progress.objects[_progress.next_delete];
        const auto &source = object.source;
        if( const auto installed =
                VerifyInstalledCopy(destination_for(source), source.size, object.installed_etag, _cancel_checker);
            !installed )
            return installed;
        if( const auto removed =
                DeleteObjectVersion({.bucket = _from.bucket, .key = source.key},
                                    {.size = source.size, .last_modified = source.last_modified, .etag = source.etag},
                                    _cancel_checker);
            !removed )
            return removed;
    }
    return {};
}

std::expected<void, Error> S3Host::RenameFile(std::string_view _old_path,
                                              std::string_view _new_path,
                                              FileRenameState &_state,
                                              const VFSCancelChecker &_cancel_checker)
{
    const auto from = Map(_old_path);
    const auto to = Map(_new_path);
    if( !from || !to || from->key.empty() || to->key.empty() )
        return std::unexpected(S3PosixError(EINVAL));
    if( from == to )
        return {};

    if( _state.installed_etag.empty() ) {
        const auto destination = Stat(_new_path, VFSFlags::F_ForceRefresh, _cancel_checker);
        if( destination )
            return std::unexpected(S3PosixError(EEXIST));
        if( destination.error() != S3PosixError(ENOENT) )
            return std::unexpected(destination.error());

        const auto version = ReadFileVersion(_old_path, _cancel_checker);
        if( !version )
            return std::unexpected(version.error());
        if( _state.source && *_state.source != *version )
            return std::unexpected(S3PosixError(EBUSY));
        _state.source = *version;

        const auto copied = CopyObject(*from, *to, *version, _cancel_checker);
        InvalidateRenameCache(_old_path, _new_path);
        if( !copied )
            return std::unexpected(copied.error());
        _state.installed_etag = *copied;
    }

    if( const auto installed = VerifyInstalledCopy(*to, _state.source->size, _state.installed_etag, _cancel_checker);
        !installed )
        return installed;

    const auto deleted = DeleteFileVersion(_old_path, *_state.source, _cancel_checker);
    InvalidateRenameCache(_old_path, _new_path);
    return deleted;
}

std::expected<void, Error>
S3Host::Rename(std::string_view _old_path, std::string_view _new_path, const VFSCancelChecker &_cancel_checker)
{
    RenameState state;
    return Rename(_old_path, _new_path, state, _cancel_checker);
}

std::expected<void, Error> S3Host::Rename(std::string_view _old_path,
                                          std::string_view _new_path,
                                          RenameState &_state,
                                          const VFSCancelChecker &_cancel_checker)
{
    const auto from = Map(_old_path);
    const auto to = Map(_new_path);
    if( !from || !to || from->key.empty() || to->key.empty() )
        return std::unexpected(S3PosixError(from && from->IsBucketRoot() ? ENOTSUP : EINVAL));

    if( from == to )
        return {};
    if( from->bucket == to->bucket && from->DirectoryPrefix().starts_with(to->DirectoryPrefix()) )
        return std::unexpected(S3PosixError(EINVAL)); // destination is an ancestor of the source

    if( std::holds_alternative<std::monostate>(_state.m_Progress) ) {
        const auto st = Stat(_old_path, VFSFlags::F_ForceRefresh, _cancel_checker);
        if( !st )
            return std::unexpected(st.error());
        if( st->mode_bits.dir )
            _state.m_Progress.emplace<RenameState::DirectoryProgress>();
        else
            _state.m_Progress.emplace<FileRenameState>();
    }
    if( auto *const file = std::get_if<FileRenameState>(&_state.m_Progress) )
        return RenameFile(_old_path, _new_path, *file, _cancel_checker);

    if( !_state.HasInstalledCopy() ) {
        const auto destination = Stat(_new_path, VFSFlags::F_ForceRefresh, _cancel_checker);
        if( destination )
            return std::unexpected(S3PosixError(EEXIST));
        if( destination.error() != S3PosixError(ENOENT) )
            return std::unexpected(destination.error());
    }

    auto &directory = std::get<RenameState::DirectoryProgress>(_state.m_Progress);
    const auto rc = RenameDirectory(*from, *to, directory, _cancel_checker);
    InvalidateRenameCache(_old_path, _new_path);
    return rc;
}

void S3Host::InvalidateRenameCache(std::string_view _old_path, std::string_view _new_path)
{
    // Renames can touch many keys; simply invalidate everything around both locations.
    I->cache.DiscardSubtree(s3::EnsureTrailingSlash(_old_path));
    I->cache.DiscardSubtree(s3::EnsureTrailingSlash(_new_path));
    for( const auto path : {_old_path, _new_path} )
        if( const auto split = s3::SplitParent(path) ) {
            I->cache.Discard(split->first);
            I->cache.Notify(split->first);
        }
}

bool S3Host::IsDirectoryChangeObservationAvailable([[maybe_unused]] std::string_view _path)
{
    return true;
}

HostDirObservationTicket S3Host::ObserveDirectoryChanges(std::string_view _path, std::function<void()> _handler)
{
    if( !Map(_path) )
        return {};
    const auto ticket = I->cache.Observe(s3::EnsureTrailingSlash(_path), std::move(_handler));
    return HostDirObservationTicket{static_cast<unsigned long>(ticket), shared_from_this()};
}

void S3Host::StopDirChangeObserving(unsigned long _ticket)
{
    I->cache.StopObserving(_ticket);
}

} // namespace nc::vfs
