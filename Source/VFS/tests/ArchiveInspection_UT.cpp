// Copyright (C) 2026 Nimble Commander-Fork contributors. Subject to GNU General Public License version 3.
#include "Tests.h"
#include "TestEnv.h"
#include <Base/algo.h>
#include <VFS/ArchiveInspection.h>
#include <VFS/Native.h>
#include <VFS/VFSGenericMemReadOnlyFile.h>
#include <VFS/VFSSeqToRandomWrapper.h>
#include <libarchive/archive.h>
#include <libarchive/archive_entry.h>
#include <array>
#include <bzlib.h>
#include <csignal>
#include <cstdint>
#include <cstring>
#include <ctime>
#include <filesystem>
#include <fstream>
#include <string>
#include <string_view>
#include <sys/stat.h>
#include <unistd.h>
#include <utility>
#include <vector>
#include <zlib.h>

#define PREFIX "ArchiveInspection "

namespace ArchiveInspectionTest {

using namespace nc::vfs;

struct ArchiveSpecEntry {
    std::string path;
    std::string content;
    bool is_dir = false;
    time_t mtime = 1700000000;
};

static std::vector<uint8_t> BuildArchiveBytes(const std::vector<ArchiveSpecEntry> &_entries,
                                              const bool _as_tar_gz = false,
                                              const bool _encrypt_zip = false,
                                              const int _format = ARCHIVE_FORMAT_ZIP)
{
    std::vector<uint8_t> output;
    struct archive *arc = archive_write_new();
    REQUIRE(arc != nullptr);

    if( _as_tar_gz ) {
        REQUIRE(archive_write_add_filter_gzip(arc) == ARCHIVE_OK);
        REQUIRE(archive_write_set_format_pax_restricted(arc) == ARCHIVE_OK);
        archive_write_set_bytes_in_last_block(arc, 1);
    }
    else {
        REQUIRE(archive_write_set_format(arc, _format) == ARCHIVE_OK);
        if( _encrypt_zip ) {
            REQUIRE(archive_write_set_options(arc, "zip:encryption=zipcrypt") == ARCHIVE_OK);
            REQUIRE(archive_write_set_passphrase(arc, "secret") == ARCHIVE_OK);
        }
    }

    const auto write_cb = [](struct archive *, void *_client, const void *_buf, size_t _len) -> la_ssize_t {
        auto *out = static_cast<std::vector<uint8_t> *>(_client);
        const auto *src = static_cast<const uint8_t *>(_buf);
        out->insert(out->end(), src, src + _len);
        return static_cast<la_ssize_t>(_len);
    };

    REQUIRE(archive_write_open(arc, &output, nullptr, write_cb, nullptr) == ARCHIVE_OK);

    for( const auto &item : _entries ) {
        struct archive_entry *e = archive_entry_new();
        REQUIRE(e != nullptr);
        archive_entry_set_pathname(e, item.path.c_str());
        archive_entry_set_mtime(e, item.mtime, 0);
        if( item.is_dir ) {
            archive_entry_set_filetype(e, AE_IFDIR);
            archive_entry_set_perm(e, 0755);
            archive_entry_set_size(e, 0);
            REQUIRE(archive_write_header(arc, e) == ARCHIVE_OK);
        }
        else {
            archive_entry_set_filetype(e, AE_IFREG);
            archive_entry_set_perm(e, 0644);
            archive_entry_set_size(e, static_cast<la_int64_t>(item.content.size()));
            REQUIRE(archive_write_header(arc, e) == ARCHIVE_OK);
            if( !item.content.empty() ) {
                const la_ssize_t written = archive_write_data(arc, item.content.data(), item.content.size());
                REQUIRE(written == static_cast<la_ssize_t>(item.content.size()));
            }
        }
        archive_entry_free(e);
    }

    REQUIRE(archive_write_close(arc) == ARCHIVE_OK);
    REQUIRE(archive_write_free(arc) == ARCHIVE_OK);
    return output;
}

static std::vector<uint8_t> BuildRawCompressedBytes(const std::string_view _payload, const int _filter)
{
    std::vector<uint8_t> output;
    struct archive *arc = archive_write_new();
    REQUIRE(arc != nullptr);
    REQUIRE(archive_write_add_filter(arc, _filter) == ARCHIVE_OK);
    REQUIRE(archive_write_set_format_raw(arc) == ARCHIVE_OK);
    archive_write_set_bytes_in_last_block(arc, 1);

    const auto write_cb = [](struct archive *, void *_client, const void *_buf, size_t _len) -> la_ssize_t {
        auto *out = static_cast<std::vector<uint8_t> *>(_client);
        const auto *src = static_cast<const uint8_t *>(_buf);
        out->insert(out->end(), src, src + _len);
        return static_cast<la_ssize_t>(_len);
    };

    REQUIRE(archive_write_open(arc, &output, nullptr, write_cb, nullptr) == ARCHIVE_OK);
    struct archive_entry *e = archive_entry_new();
    archive_entry_set_filetype(e, AE_IFREG);
    archive_entry_set_perm(e, 0644);
    archive_entry_set_size(e, static_cast<la_int64_t>(_payload.size()));
    REQUIRE(archive_write_header(arc, e) == ARCHIVE_OK);
    REQUIRE(archive_write_data(arc, _payload.data(), _payload.size()) == static_cast<la_ssize_t>(_payload.size()));
    archive_entry_free(e);
    REQUIRE(archive_write_close(arc) == ARCHIVE_OK);
    REQUIRE(archive_write_free(arc) == ARCHIVE_OK);
    return output;
}

static std::vector<uint8_t> BuildRawGzipBytes(const std::string_view _payload)
{
    return BuildRawCompressedBytes(_payload, ARCHIVE_FILTER_GZIP);
}

static std::shared_ptr<GenericMemReadOnlyFile> MakeMemFile(const char *_path, const std::vector<uint8_t> &_bytes)
{
    auto file = std::make_shared<GenericMemReadOnlyFile>(_path, VFSHost::DummyHost(), _bytes.data(), _bytes.size());
    REQUIRE(file->Open(VFSFlags::OF_Read));
    return file;
}

class CountingMetadataFile final : public GenericMemReadOnlyFile
{
public:
    CountingMetadataFile(const char *_path, const std::vector<uint8_t> &_bytes, const uint64_t _metadata_end)
        : GenericMemReadOnlyFile(_path, VFSHost::DummyHost(), _bytes.data(), _bytes.size()),
          m_MetadataEnd(_metadata_end)
    {
    }

    std::expected<size_t, nc::Error> Read(void *_buf, const size_t _size) override
    {
        const auto start = Pos();
        const auto got = GenericMemReadOnlyFile::Read(_buf, _size);
        if( start && *start < m_MetadataEnd && got )
            m_MetadataBytesRead += std::min<uint64_t>(*got, m_MetadataEnd - *start);
        return got;
    }

    [[nodiscard]] uint64_t MetadataBytesRead() const noexcept { return m_MetadataBytesRead; }

private:
    uint64_t m_MetadataEnd;
    uint64_t m_MetadataBytesRead = 0;
};

class MetadataFaultFile final : public GenericMemReadOnlyFile
{
public:
    enum class Fault : std::uint8_t {
        Rewind,
        Read,
        Eof
    };

    MetadataFaultFile(const char *_path, const std::vector<uint8_t> &_bytes, const Fault _fault)
        : GenericMemReadOnlyFile(_path, VFSHost::DummyHost(), _bytes.data(), _bytes.size()), m_Fault(_fault)
    {
    }

    std::expected<uint64_t, nc::Error> Seek(const off_t _offset, const int _basis) override
    {
        if( m_Fault == Fault::Rewind && _basis == Seek_Set && _offset == 0 )
            return std::unexpected(nc::Error{nc::Error::POSIX, EIO});
        return GenericMemReadOnlyFile::Seek(_offset, _basis);
    }

    std::expected<size_t, nc::Error> Read(void *_buf, const size_t _size) override
    {
        const auto start = Pos();
        if( m_Fault == Fault::Rewind || !start )
            return GenericMemReadOnlyFile::Read(_buf, _size);
        if( *start < kFaultOffset )
            return GenericMemReadOnlyFile::Read(_buf, std::min<size_t>(_size, kFaultOffset - *start));
        if( m_Fault == Fault::Eof )
            return size_t{0};
        return std::unexpected(nc::Error{nc::Error::POSIX, EIO});
    }

private:
    static constexpr size_t kFaultOffset = 64;
    Fault m_Fault;
};

class FakeRemoteHost final : public nc::vfs::Host
{
public:
    FakeRemoteHost() : nc::vfs::Host("", nullptr, "fake-remote") {}
    [[nodiscard]] bool IsNativeFS() const noexcept override { return false; }
};

class SequentialMemFile final : public VFSFile
{
public:
    SequentialMemFile(std::string_view _path, const VFSHostPtr &_host, std::vector<uint8_t> _data)
        : VFSFile(_path, _host), m_Data(std::move(_data))
    {
    }

    std::expected<void, nc::Error> Open(unsigned long /*_open_flags*/,
                                        const VFSCancelChecker & /*_cancel_checker*/) override
    {
        m_Opened = true;
        m_Pos = 0;
        return {};
    }

    [[nodiscard]] bool IsOpened() const override { return m_Opened; }

    [[nodiscard]] std::expected<void, nc::Error> Close() override
    {
        m_Opened = false;
        return {};
    }

    [[nodiscard]] ReadParadigm GetReadParadigm() const override { return ReadParadigm::Sequential; }

    [[nodiscard]] std::expected<uint64_t, nc::Error> Size() const override { return m_Data.size(); }

    [[nodiscard]] std::expected<uint64_t, nc::Error> Pos() const override { return m_Pos; }

    [[nodiscard]] bool Eof() const override { return m_Pos >= m_Data.size(); }

    std::expected<size_t, nc::Error> Read(void *_buf, size_t _size) override
    {
        if( !m_Opened )
            return std::unexpected(nc::Error{nc::Error::POSIX, EINVAL});
        const size_t avail = (m_Pos < m_Data.size()) ? (m_Data.size() - m_Pos) : 0;
        const size_t to_read = std::min(_size, avail);
        if( to_read > 0 ) {
            std::memcpy(_buf, m_Data.data() + m_Pos, to_read);
            m_Pos += to_read;
        }
        return to_read;
    }

private:
    std::vector<uint8_t> m_Data;
    size_t m_Pos = 0;
    bool m_Opened = false;
};

class ShortReadMemFile final : public VFSFile
{
public:
    ShortReadMemFile(std::string_view _path,
                     const VFSHostPtr &_host,
                     std::vector<uint8_t> _data,
                     const size_t _max_chunk)
        : VFSFile(_path, _host), m_Data(std::move(_data)), m_MaxChunk(std::max<size_t>(_max_chunk, 1))
    {
    }

    std::expected<void, nc::Error> Open(unsigned long /*_open_flags*/,
                                        const VFSCancelChecker & /*_cancel_checker*/) override
    {
        m_Opened = true;
        m_Pos = 0;
        return {};
    }

    [[nodiscard]] bool IsOpened() const override { return m_Opened; }

    [[nodiscard]] std::expected<void, nc::Error> Close() override
    {
        m_Opened = false;
        return {};
    }

    [[nodiscard]] ReadParadigm GetReadParadigm() const override { return ReadParadigm::Sequential; }

    [[nodiscard]] std::expected<uint64_t, nc::Error> Size() const override { return m_Data.size(); }

    [[nodiscard]] std::expected<uint64_t, nc::Error> Pos() const override { return m_Pos; }

    [[nodiscard]] bool Eof() const override { return m_Pos >= m_Data.size(); }

    std::expected<size_t, nc::Error> Read(void *_buf, size_t _size) override
    {
        if( !m_Opened )
            return std::unexpected(nc::Error{nc::Error::POSIX, EINVAL});
        const size_t avail = (m_Pos < m_Data.size()) ? (m_Data.size() - m_Pos) : 0;
        const size_t to_read = std::min({_size, avail, m_MaxChunk});
        if( to_read > 0 ) {
            std::memcpy(_buf, m_Data.data() + m_Pos, to_read);
            m_Pos += to_read;
        }
        return to_read;
    }

private:
    std::vector<uint8_t> m_Data;
    size_t m_MaxChunk = 1;
    size_t m_Pos = 0;
    bool m_Opened = false;
};

TEST_CASE(PREFIX "Inspects ZIP entries, Unicode names, sizes, and timestamps")
{
    const auto bytes = BuildArchiveBytes({
        {.path = "proj/", .is_dir = true},
        {.path = "proj/中文测试.txt", .content = "hello world!", .mtime = 1710000000},
        {.path = "proj/sub/data.bin", .content = std::string(1024, 'A'), .mtime = 1710000100},
    });
    const auto file = MakeMemFile("/test/sample.zip", bytes);
    const auto res = InspectArchiveFile(file, "/test/sample.zip");

    CHECK(res.status == ArchiveInspectionStatus::Ok);
    CHECK(res.format_name == "ZIP");
    CHECK(res.dir_count == 1);
    CHECK(res.file_count == 2);
    CHECK(res.uncompressed_size == 12 + 1024);
    CHECK_FALSE(res.has_encrypted_entries);
    CHECK_FALSE(res.truncated);
    REQUIRE(res.entries.size() == 3);
    CHECK(res.entries[0].path == "proj");
    CHECK(res.entries[0].is_dir);
    CHECK(res.entries[1].path == "proj/中文测试.txt");
    CHECK(res.entries[1].uncompressed_size == 12);
    CHECK(res.entries[1].mtime == 1710000000);
    CHECK(res.entries[2].path == "proj/sub/data.bin");
    CHECK(res.entries[2].uncompressed_size == 1024);
}

TEST_CASE(PREFIX "Recognizes valid empty ZIP")
{
    const auto bytes = BuildArchiveBytes({});
    const auto file = MakeMemFile("/test/empty.zip", bytes);
    const auto res = InspectArchiveFile(file, "/test/empty.zip");

    CHECK(res.status == ArchiveInspectionStatus::Ok);
    CHECK(res.format_name == "ZIP");
    CHECK(res.entries.empty());
    CHECK(res.file_count == 0);
    CHECK(res.dir_count == 0);
}

TEST_CASE(PREFIX "Inspects TAR.GZ container format badge and contents")
{
    const auto bytes = BuildArchiveBytes(
        {
            {.path = "pkg-1.0/README.md", .content = "# Title\n"},
            {.path = "pkg-1.0/src/main.cpp", .content = "int main() {}\n"},
        },
        true);
    const auto file = MakeMemFile("/test/pkg-1.0.tar.gz", bytes);
    const auto res = InspectArchiveFile(file, "/test/pkg-1.0.tar.gz");

    CHECK(res.status == ArchiveInspectionStatus::Ok);
    CHECK(res.format_name == "TAR · GZIP");
    CHECK(res.is_streaming_format);
    CHECK(res.file_count == 2);
    CHECK(res.uncompressed_size == 22);
    REQUIRE(res.entries.size() == 2);
    CHECK(res.entries[0].path == "pkg-1.0/README.md");
    CHECK(res.entries[1].path == "pkg-1.0/src/main.cpp");
}

TEST_CASE(PREFIX "Inspects single-file raw GZIP without decompressing payload")
{
    const std::string payload(8192, 'Z');
    const auto bytes = BuildRawGzipBytes(payload);
    const auto file = MakeMemFile("/test/report.txt.gz", bytes);
    const auto res = InspectArchiveFile(file, "/test/report.txt.gz");

    CHECK(res.status == ArchiveInspectionStatus::Ok);
    CHECK(res.format_name == "GZIP");
    CHECK(res.is_streaming_format);
    CHECK(res.uncompressed_size_unknown);
    CHECK(res.file_count == 1);
    REQUIRE(res.entries.size() == 1);
    CHECK(res.entries[0].path == "report.txt");
    CHECK_FALSE(res.entries[0].is_dir);
}

TEST_CASE(PREFIX "Defers large streaming archive unless force_scan is set")
{
    const auto bytes = BuildArchiveBytes({{.path = "a.txt", .content = std::string(4096, 'x')}}, true);
    const auto file = MakeMemFile("/test/huge.tar.gz", bytes);

    ArchiveInspectionOptions opts;
    opts.streaming_auto_scan_limit = 64;
    opts.force_scan = false;
    const auto deferred = InspectArchiveFile(file, "/test/huge.tar.gz", opts);
    CHECK(deferred.status == ArchiveInspectionStatus::DeferredLargeArchive);
    CHECK(deferred.is_streaming_format);
    CHECK(deferred.entries.empty());

    opts.force_scan = true;
    const auto forced = InspectArchiveFile(file, "/test/huge.tar.gz", opts);
    CHECK(forced.status == ArchiveInspectionStatus::Ok);
    CHECK(forced.file_count == 1);
}

TEST_CASE(PREFIX "Enforces max_entries truncation limit")
{
    std::vector<ArchiveSpecEntry> specs;
    specs.reserve(12);
    for( int i = 0; i < 12; ++i )
        specs.push_back({.path = "file_" + std::to_string(i) + ".txt", .content = "ok"});

    const auto bytes = BuildArchiveBytes(specs);
    const auto file = MakeMemFile("/test/many.zip", bytes);

    ArchiveInspectionOptions opts;
    opts.max_entries = 5;
    const auto res = InspectArchiveFile(file, "/test/many.zip", opts);
    CHECK(res.status == ArchiveInspectionStatus::Ok);
    CHECK(res.truncated);
    CHECK(res.entries.size() == 5);
}

TEST_CASE(PREFIX "Lists encrypted-data ZIP entries without prompting for password")
{
    const auto bytes = BuildArchiveBytes(
        {
            {.path = "secret/notes.txt", .content = "top secret"},
        },
        false,
        true);
    const auto file = MakeMemFile("/test/encrypted.zip", bytes);
    const auto res = InspectArchiveFile(file, "/test/encrypted.zip");

    CHECK(res.status == ArchiveInspectionStatus::Ok);
    CHECK(res.has_encrypted_entries);
    REQUIRE(res.entries.size() == 1);
    CHECK(res.entries[0].path == "secret/notes.txt");
    CHECK(res.entries[0].is_encrypted);
}

TEST_CASE(PREFIX "Respects cancellation checker and rejects invalid or empty files")
{
    const auto bytes = BuildArchiveBytes({{.path = "a.txt", .content = "abc"}});
    const auto file = MakeMemFile("/test/cancel.zip", bytes);
    const auto cancelled = InspectArchiveFile(file, "/test/cancel.zip", {}, [] { return true; });
    CHECK(cancelled.status == ArchiveInspectionStatus::Cancelled);

    const std::vector<uint8_t> garbage = {'N', 'O', 'T', 'A', 'Z', 'I', 'P', '!'};
    const auto bad_file = MakeMemFile("/test/fake.zip", garbage);
    CHECK(InspectArchiveFile(bad_file, "/test/fake.zip").status == ArchiveInspectionStatus::NotAnArchive);

    const std::string empty;
    auto zero_file = std::make_shared<GenericMemReadOnlyFile>("/test/zero.zip", VFSHost::DummyHost(), empty.c_str(), 0);
    REQUIRE(zero_file->Open(VFSFlags::OF_Read));
    CHECK(InspectArchiveFile(zero_file, "/test/zero.zip").status == ArchiveInspectionStatus::NotAnArchive);
}

TEST_CASE(PREFIX "InspectArchive works on native filesystem path")
{
    std::string tmpl = (std::filesystem::temp_directory_path() / "nc-arc-inspect-XXXXXX").native();
    std::vector<char> buf(tmpl.begin(), tmpl.end());
    buf.push_back('\0');
    REQUIRE(mkdtemp(buf.data()) != nullptr);
    const std::filesystem::path tmp_dir{buf.data()};
    const auto cleanup = at_scope_end([&] {
        std::error_code ec;
        std::filesystem::remove_all(tmp_dir, ec);
    });
    const auto zip_path = tmp_dir / "native.zip";
    const auto bytes = BuildArchiveBytes({{.path = "dir/hello.txt", .content = "native"}});
    {
        std::ofstream ofs(zip_path, std::ios::binary);
        ofs.write(reinterpret_cast<const char *>(bytes.data()), static_cast<std::streamsize>(bytes.size()));
    }
    const auto host = TestEnv().vfs_native;
    const auto res = InspectArchive(host, zip_path.native());
    CHECK(res.status == ArchiveInspectionStatus::Ok);
    CHECK(res.format_name == "ZIP");
    REQUIRE(res.entries.size() == 1);
    CHECK(res.entries[0].path == "dir/hello.txt");

    const auto dir_res = InspectArchive(host, tmp_dir.native());
    CHECK(dir_res.status == ArchiveInspectionStatus::NotAnArchive);
}

TEST_CASE(PREFIX "Helper predicates classify streaming paths and labels")
{
    CHECK(IsStreamingArchivePath("/a/b.tar.gz"));
    CHECK(IsStreamingArchivePath("/a/b.TGZ"));
    CHECK(IsStreamingArchivePath("/a/b.tar.xz"));
    CHECK(IsStreamingArchivePath("/a/b.zst"));
    CHECK_FALSE(IsStreamingArchivePath("/a/b.zip"));
    CHECK_FALSE(IsStreamingArchivePath("/a/b.7z"));
    CHECK_FALSE(IsStreamingArchivePath("/a/b.tar"));
    CHECK(GuessArchiveFormatLabel("/a/b.tar.gz") == "TAR · GZIP");
    CHECK(GuessArchiveFormatLabel("/a/b.7z") == "7-Zip");
    CHECK(GuessArchiveFormatLabel("/a/b.zip") == "ZIP");
}

TEST_CASE(PREFIX "Enforces path depth and path length limits during inspection")
{
    std::string deep_path;
    for( int i = 0; i < 16; ++i ) {
        if( !deep_path.empty() )
            deep_path.push_back('/');
        deep_path.push_back('d');
        deep_path.append(std::to_string(i));
    }
    deep_path += "/deep.txt";

    const auto bytes = BuildArchiveBytes({
        {.path = deep_path, .content = "too deep"},
        {.path = std::string(120, 'x') + ".txt", .content = "too long"},
        {.path = "ok.txt", .content = "valid"},
    });
    const auto file = MakeMemFile("/test/limits.zip", bytes);

    ArchiveInspectionOptions opts;
    opts.max_path_depth = 6;
    opts.max_path_bytes = 64;
    const auto res = InspectArchiveFile(file, "/test/limits.zip", opts);

    CHECK(res.status == ArchiveInspectionStatus::Ok);
    CHECK(res.truncated);
    REQUIRE(res.entries.size() == 1);
    CHECK(res.entries[0].path == "ok.txt");
}

TEST_CASE(PREFIX "Enforces remote auto-scan limit through VFSSeqToRandomROWrapperFile")
{
    const auto bytes = BuildArchiveBytes({
        {.path = "remote/readme.txt", .content = std::string(2048, 'R')},
    });
    REQUIRE(bytes.size() > 64);

    const auto remote_host = std::make_shared<FakeRemoteHost>();
    const auto seq_file = std::make_shared<SequentialMemFile>("/remote/archive.zip", remote_host, bytes);
    const auto wrapper = std::make_shared<VFSSeqToRandomROWrapperFile>(seq_file);
    REQUIRE(wrapper->Open(VFSFlags::OF_Read, nullptr));

    ArchiveInspectionOptions opts;
    opts.remote_auto_scan_limit = 64;
    opts.force_scan = false;

    const auto deferred = InspectArchiveFile(wrapper->Share(), "/remote/archive.zip", opts);
    CHECK(deferred.status == ArchiveInspectionStatus::DeferredLargeArchive);
    CHECK(deferred.entries.empty());

    opts.force_scan = true;
    const auto forced = InspectArchiveFile(wrapper->Share(), "/remote/archive.zip", opts);
    CHECK(forced.status == ArchiveInspectionStatus::Ok);
    CHECK(forced.file_count == 1);
    REQUIRE(forced.entries.size() == 1);
    CHECK(forced.entries[0].path == "remote/readme.txt");
}

TEST_CASE(PREFIX "Bounds decompression work on streaming archives even when compressed size is tiny")
{
    const auto bytes = BuildArchiveBytes(
        {
            {.path = "first.txt", .content = "hi"},
            {.path = "zeros.bin", .content = std::string(256ULL * 1024ULL, '\0')},
            {.path = "after_zeros.txt", .content = "later"},
        },
        true);
    // Compressed size is well below streaming_auto_scan_limit, proving compressed size alone does not bound work.
    REQUIRE(bytes.size() < 4096);

    const auto file = MakeMemFile("/test/bomb.tar.gz", bytes);

    ArchiveInspectionOptions tight_opts;
    tight_opts.streaming_auto_scan_limit = 50ULL * 1024ULL * 1024ULL;
    tight_opts.max_decompressed_bytes = 64ULL * 1024ULL;
    const auto bounded = InspectArchiveFile(file, "/test/bomb.tar.gz", tight_opts);

    CHECK(bounded.status == ArchiveInspectionStatus::Ok);
    CHECK(bounded.truncated);
    REQUIRE(bounded.entries.size() == 2);
    CHECK(bounded.entries[0].path == "first.txt");
    CHECK(bounded.entries[1].path == "zeros.bin");

    ArchiveInspectionOptions generous_opts;
    generous_opts.streaming_auto_scan_limit = 50ULL * 1024ULL * 1024ULL;
    generous_opts.max_decompressed_bytes = 1ULL * 1024ULL * 1024ULL;
    const auto full = InspectArchiveFile(file, "/test/bomb.tar.gz", generous_opts);

    CHECK(full.status == ArchiveInspectionStatus::Ok);
    CHECK_FALSE(full.truncated);
    REQUIRE(full.entries.size() == 3);
    CHECK(full.entries[2].path == "after_zeros.txt");
}

TEST_CASE(PREFIX "Bounds decompression occurring before the first entry is returned")
{
    std::vector<uint8_t> bytes;
    struct archive *arc = archive_write_new();
    REQUIRE(arc != nullptr);
    REQUIRE(archive_write_add_filter_gzip(arc) == ARCHIVE_OK);
    REQUIRE(archive_write_set_format_pax_restricted(arc) == ARCHIVE_OK);
    archive_write_set_bytes_in_last_block(arc, 1);

    const auto write_cb = [](struct archive *, void *_client, const void *_buf, size_t _len) -> la_ssize_t {
        auto *out = static_cast<std::vector<uint8_t> *>(_client);
        const auto *src = static_cast<const uint8_t *>(_buf);
        out->insert(out->end(), src, src + _len);
        return static_cast<la_ssize_t>(_len);
    };
    REQUIRE(archive_write_open(arc, &bytes, nullptr, write_cb, nullptr) == ARCHIVE_OK);

    // Attach a 192 KiB zero-filled PAX xattr so libarchive must decompress >192 KiB before returning entry 0.
    const std::string large_xattr(192ULL * 1024ULL, 'A');
    struct archive_entry *e = archive_entry_new();
    REQUIRE(e != nullptr);
    archive_entry_set_pathname(e, "first.txt");
    archive_entry_set_filetype(e, AE_IFREG);
    archive_entry_set_perm(e, 0644);
    archive_entry_set_size(e, 2);
    archive_entry_xattr_add_entry(e, "user.padding", large_xattr.data(), large_xattr.size());
    REQUIRE(archive_write_header(arc, e) == ARCHIVE_OK);
    REQUIRE(archive_write_data(arc, "ok", 2) == 2);
    archive_entry_free(e);
    REQUIRE(archive_write_close(arc) == ARCHIVE_OK);
    REQUIRE(archive_write_free(arc) == ARCHIVE_OK);

    REQUIRE(bytes.size() < 4096);
    const auto file = MakeMemFile("/test/pax_bomb.tar.gz", bytes);

    ArchiveInspectionOptions tight_opts;
    tight_opts.max_decompressed_bytes = 32ULL * 1024ULL;
    const auto rejected = InspectArchiveFile(file, "/test/pax_bomb.tar.gz", tight_opts);
    CHECK(rejected.status == ArchiveInspectionStatus::Error);
    CHECK(rejected.entries.empty());

    ArchiveInspectionOptions generous_opts;
    generous_opts.max_decompressed_bytes = 1ULL * 1024ULL * 1024ULL;
    const auto ok = InspectArchiveFile(file, "/test/pax_bomb.tar.gz", generous_opts);
    CHECK(ok.status == ArchiveInspectionStatus::Ok);
    REQUIRE(ok.entries.size() == 1);
    CHECK(ok.entries[0].path == "first.txt");
}

TEST_CASE(PREFIX "Rejects XAR and 7-Zip archives whose compressed headers exceed decompression budget")
{
    SECTION("XAR oversized and lying TOC length")
    {
        // Compress 256 KiB of zeros into a tiny zlib stream (<1 KiB).
        std::vector<uint8_t> raw_toc(256ULL * 1024ULL, 0);
        z_stream z{};
        REQUIRE(deflateInit_(&z, Z_BEST_COMPRESSION, ZLIB_VERSION, static_cast<int>(sizeof(z_stream))) == Z_OK);
        const auto end_z = at_scope_end([&] { deflateEnd(&z); });
        std::vector<uint8_t> comp_toc(4096);
        z.next_in = raw_toc.data();
        z.avail_in = static_cast<uInt>(raw_toc.size());
        z.next_out = comp_toc.data();
        z.avail_out = static_cast<uInt>(comp_toc.size());
        REQUIRE(deflate(&z, Z_FINISH) == Z_STREAM_END);
        comp_toc.resize(comp_toc.size() - z.avail_out);
        REQUIRE(comp_toc.size() < 1024);

        const auto make_xar = [&](const uint64_t _declared_uncomp) {
            std::vector<uint8_t> buf(28, 0);
            buf[0] = 'x';
            buf[1] = 'a';
            buf[2] = 'r';
            buf[3] = '!';
            buf[4] = 0;
            buf[5] = 28; // header_size = 28
            const uint64_t comp_len = comp_toc.size();
            for( size_t i = 0; i < 8; ++i ) {
                buf[8 + i] = static_cast<uint8_t>((comp_len >> (56U - (8U * i))) & 0xFFU);
                buf[16 + i] = static_cast<uint8_t>((_declared_uncomp >> (56U - (8U * i))) & 0xFFU);
            }
            buf.insert(buf.end(), comp_toc.begin(), comp_toc.end());
            return buf;
        };

        ArchiveInspectionOptions opts;
        opts.max_decompressed_bytes = 32ULL * 1024ULL;

        const auto honest_bytes = make_xar(raw_toc.size());
        const auto honest_res = InspectArchiveFile(MakeMemFile("/test/big.xar", honest_bytes), "/test/big.xar", opts);
        CHECK(honest_res.status == ArchiveInspectionStatus::Error);

        // Even if the XAR header lies and claims 64 bytes uncompressed, inflating the TOC catches it.
        const auto lying_bytes = make_xar(64);
        const auto lying_res = InspectArchiveFile(MakeMemFile("/test/lying.xar", lying_bytes), "/test/lying.xar", opts);
        CHECK(lying_res.status == ArchiveInspectionStatus::Error);
    }

    SECTION("7-Zip kEncodedHeader declaring oversized unpacked header")
    {
        // 7-Zip kEncodedHeader declaring a single folder unpacking to 128 MiB.
        const std::vector<uint8_t> encoded_hdr{
            0x17,                         // kEncodedHeader
            0x06,                         // kPackInfo
            0x00,                         // packPos = 0
            0x01,                         // numPackStreams = 1
            0x09,                         // kSize
            0x10,                         // packed size = 16
            0x00,                         // kEnd (PackInfo)
            0x07,                         // kUnpackInfo
            0x0B,                         // kFolder
            0x01,                         // numFolders = 1
            0x00,                         // external = 0
            0x01,                         // numCoders = 1
            0x01,                         // flags: id_size=1, simple, no attrs
            0x00,                         // coder id = Copy
            0x0C,                         // kCodersUnpackSize
            0xF0, 0x00, 0x00, 0x00, 0x08, // 7z varint for 0x08000000 (128 MiB)
            0x00,                         // kEnd (UnpackInfo)
            0x00,                         // kEnd (EncodedHeader)
        };

        std::vector<uint8_t> buf(32, 0);
        buf[0] = 0x37;
        buf[1] = 0x7A;
        buf[2] = 0xBC;
        buf[3] = 0xAF;
        buf[4] = 0x27;
        buf[5] = 0x1C;
        buf[6] = 0x00;
        buf[7] = 0x04;
        const uint64_t hdr_size = encoded_hdr.size();
        for( size_t i = 0; i < 8; ++i )
            buf[20 + i] = static_cast<uint8_t>((hdr_size >> (8U * i)) & 0xFFU);
        buf.insert(buf.end(), encoded_hdr.begin(), encoded_hdr.end());

        ArchiveInspectionOptions opts;
        opts.max_decompressed_bytes = 64ULL * 1024ULL;
        const auto res = InspectArchiveFile(MakeMemFile("/test/bomb.7z", buf), "/test/bomb.7z", opts);
        CHECK(res.status == ArchiveInspectionStatus::Error);
    }

    SECTION("Does not enter XAR decoder on outer-compressed streams")
    {
        // Build a valid XAR archive containing a real entry, then wrap it in GZIP.
        std::vector<uint8_t> valid_xar;
        {
            struct archive *arc = archive_write_new();
            REQUIRE(arc != nullptr);
            REQUIRE(archive_write_set_format_xar(arc) == ARCHIVE_OK);
            const auto write_cb = [](struct archive *, void *_client, const void *_buf, size_t _len) -> la_ssize_t {
                auto *out = static_cast<std::vector<uint8_t> *>(_client);
                const auto *src = static_cast<const uint8_t *>(_buf);
                out->insert(out->end(), src, src + _len);
                return static_cast<la_ssize_t>(_len);
            };
            REQUIRE(archive_write_open(arc, &valid_xar, nullptr, write_cb, nullptr) == ARCHIVE_OK);
            struct archive_entry *e = archive_entry_new();
            REQUIRE(e != nullptr);
            archive_entry_set_pathname(e, "inner/secret.txt");
            archive_entry_set_filetype(e, AE_IFREG);
            archive_entry_set_perm(e, 0644);
            archive_entry_set_size(e, 5);
            REQUIRE(archive_write_header(arc, e) == ARCHIVE_OK);
            REQUIRE(archive_write_data(arc, "hello", 5) == 5);
            archive_entry_free(e);
            REQUIRE(archive_write_close(arc) == ARCHIVE_OK);
            REQUIRE(archive_write_free(arc) == ARCHIVE_OK);
        }

        const auto gz_valid_xar =
            BuildRawGzipBytes(std::string_view{reinterpret_cast<const char *>(valid_xar.data()), valid_xar.size()});

        // With a non-raw container extension (.tgz), XAR must not be decoded at all.
        const auto tgz_res = InspectArchiveFile(MakeMemFile("/test/wrapped.tgz", gz_valid_xar), "/test/wrapped.tgz");
        CHECK(tgz_res.status == ArchiveInspectionStatus::NotAnArchive);
        CHECK(tgz_res.entries.empty());

        // With a raw .gz extension (.xar.gz), it falls back to single-file GZIP without listing inner XAR entries.
        const auto raw_res =
            InspectArchiveFile(MakeMemFile("/test/wrapped.xar.gz", gz_valid_xar), "/test/wrapped.xar.gz");
        CHECK(raw_res.status == ArchiveInspectionStatus::Ok);
        CHECK(raw_res.format_name == "GZIP");
        REQUIRE(raw_res.entries.size() == 1);
        CHECK(raw_res.entries[0].path == "wrapped.xar");

        // A 256 KiB-TOC XAR bomb wrapped in GZIP must also never enter the XAR decoder.
        std::vector<uint8_t> raw_toc(256ULL * 1024ULL, 0);
        z_stream z{};
        REQUIRE(deflateInit_(&z, Z_BEST_COMPRESSION, ZLIB_VERSION, static_cast<int>(sizeof(z_stream))) == Z_OK);
        const auto end_z = at_scope_end([&] { deflateEnd(&z); });
        std::vector<uint8_t> comp_toc(4096);
        z.next_in = raw_toc.data();
        z.avail_in = static_cast<uInt>(raw_toc.size());
        z.next_out = comp_toc.data();
        z.avail_out = static_cast<uInt>(comp_toc.size());
        REQUIRE(deflate(&z, Z_FINISH) == Z_STREAM_END);
        comp_toc.resize(comp_toc.size() - z.avail_out);

        std::vector<uint8_t> xar_bytes(28, 0);
        xar_bytes[0] = 'x';
        xar_bytes[1] = 'a';
        xar_bytes[2] = 'r';
        xar_bytes[3] = '!';
        xar_bytes[5] = 28;
        const uint64_t comp_len = comp_toc.size();
        const uint64_t uncomp_len = raw_toc.size();
        for( size_t i = 0; i < 8; ++i ) {
            xar_bytes[8 + i] = static_cast<uint8_t>((comp_len >> (56U - (8U * i))) & 0xFFU);
            xar_bytes[16 + i] = static_cast<uint8_t>((uncomp_len >> (56U - (8U * i))) & 0xFFU);
        }
        xar_bytes.insert(xar_bytes.end(), comp_toc.begin(), comp_toc.end());

        const auto gz_xar =
            BuildRawGzipBytes(std::string_view{reinterpret_cast<const char *>(xar_bytes.data()), xar_bytes.size()});

        ArchiveInspectionOptions opts;
        opts.max_decompressed_bytes = 32ULL * 1024ULL;
        const auto res = InspectArchiveFile(MakeMemFile("/test/bomb.tgz", gz_xar), "/test/bomb.tgz", opts);
        CHECK(res.status == ArchiveInspectionStatus::NotAnArchive);
        CHECK(res.format_name != "XAR");
    }

    SECTION("Rejects incomplete 7-Zip kEncodedHeader and oversized LZMA2 dictionary")
    {
        const auto make_7z = [](const std::vector<uint8_t> &_hdr) {
            std::vector<uint8_t> buf(32, 0);
            buf[0] = 0x37;
            buf[1] = 0x7A;
            buf[2] = 0xBC;
            buf[3] = 0xAF;
            buf[4] = 0x27;
            buf[5] = 0x1C;
            buf[6] = 0x00;
            buf[7] = 0x04;
            const uint64_t hdr_size = _hdr.size();
            for( size_t i = 0; i < 8; ++i )
                buf[20 + i] = static_cast<uint8_t>((hdr_size >> (8U * i)) & 0xFFU);
            buf.insert(buf.end(), _hdr.begin(), _hdr.end());
            return buf;
        };

        // Incomplete kEncodedHeader missing kCodersUnpackSize and kEnd must not fall through to libarchive.
        const auto incomplete = make_7z({0x17, 0x07, 0x0B, 0x01, 0x00, 0x01, 0x01, 0x00});
        const auto incomplete_res =
            InspectArchiveFile(MakeMemFile("/test/incomplete.7z", incomplete), "/test/incomplete.7z");
        CHECK(incomplete_res.status == ArchiveInspectionStatus::NotAnArchive);

        // LZMA2 dictionary prop = 36 => 512 MiB dictionary (> 64 MiB cap) even with small declared unpack size.
        const auto big_dict = make_7z({
            0x17,                               // kEncodedHeader
            0x06, 0x00, 0x01, 0x09, 0x10, 0x00, // kPackInfo
            0x07,                               // kUnpackInfo
            0x0B, 0x01, 0x00, 0x01,             // kFolder: 1 folder, 1 coder
            0x21, 0x21,                         // flags: id_size=1, has_attrs(0x20); id=0x21 (LZMA2)
            0x01, 36,                           // props_size=1, prop=36 (512 MiB dict)
            0x0C, 0x40,                         // kCodersUnpackSize = 64 bytes
            0x00,                               // kEnd (UnpackInfo)
            0x00,                               // kEnd (EncodedHeader)
        });
        const auto big_dict_res = InspectArchiveFile(MakeMemFile("/test/bigdict.7z", big_dict), "/test/bigdict.7z");
        CHECK(big_dict_res.status == ArchiveInspectionStatus::Error);
    }
}

TEST_CASE(PREFIX "Inspects large XAR metadata without rereading validated bytes")
{
    std::vector<uint8_t> xar_bytes;
    struct archive *arc = archive_write_new();
    REQUIRE(arc != nullptr);
    REQUIRE(archive_write_set_format_xar(arc) == ARCHIVE_OK);
    const auto write_cb = [](struct archive *, void *_client, const void *_buf, size_t _len) -> la_ssize_t {
        auto *out = static_cast<std::vector<uint8_t> *>(_client);
        const auto *src = static_cast<const uint8_t *>(_buf);
        out->insert(out->end(), src, src + _len);
        return static_cast<la_ssize_t>(_len);
    };
    REQUIRE(archive_write_open(arc, &xar_bytes, nullptr, write_cb, nullptr) == ARCHIVE_OK);

    // Generate enough entries with high-entropy hex names so the zlib-compressed XAR TOC exceeds 64 KiB.
    constexpr size_t kEntryCount = 2600;
    uint64_t rng = 0x9E3779B97F4A7C15ULL;
    const auto next_hex = [&] {
        static constexpr char kHex[] = "0123456789abcdef";
        std::string s;
        s.reserve(48);
        for( int j = 0; j < 3; ++j ) {
            rng ^= rng >> 12U;
            rng ^= rng << 25U;
            rng ^= rng >> 27U;
            const uint64_t v = rng * 0x2545F4914F6CDD1DULL;
            for( int k = 0; k < 16; ++k )
                s.push_back(kHex[(v >> (static_cast<unsigned>(k) * 4U)) & 0xFU]);
        }
        return s;
    };

    for( size_t i = 0; i < kEntryCount; ++i ) {
        std::string name = "d/";
        name.append(next_hex());
        name.append(".txt");
        struct archive_entry *e = archive_entry_new();
        REQUIRE(e != nullptr);
        archive_entry_set_pathname(e, name.c_str());
        archive_entry_set_filetype(e, AE_IFREG);
        archive_entry_set_perm(e, 0644);
        archive_entry_set_size(e, 1);
        REQUIRE(archive_write_header(arc, e) == ARCHIVE_OK);
        REQUIRE(archive_write_data(arc, "x", 1) == 1);
        archive_entry_free(e);
    }
    REQUIRE(archive_write_close(arc) == ARCHIVE_OK);
    REQUIRE(archive_write_free(arc) == ARCHIVE_OK);

    REQUIRE(xar_bytes.size() > 28);
    uint64_t toc_comp = 0;
    for( size_t i = 0; i < 8; ++i )
        toc_comp = (toc_comp << 8U) | static_cast<uint64_t>(xar_bytes[8 + i]);
    REQUIRE(toc_comp > 65536ULL);

    constexpr auto path = "/test/large_toc.xar";
    const auto check_listing = [&](const VFSFilePtr &_file) {
        REQUIRE(_file->Open(VFSFlags::OF_Read, nullptr));
        const auto res = InspectArchiveFile(_file, path);
        CHECK(res.status == ArchiveInspectionStatus::Ok);
        CHECK(res.format_name == "XAR");
        CHECK(res.entries.size() == kEntryCount);
    };
    SECTION("Sequential stream")
    {
        check_listing(std::make_shared<SequentialMemFile>(path, VFSHost::DummyHost(), xar_bytes));
    }
    SECTION("Seekable stream")
    {
        const uint64_t header_size = (static_cast<uint64_t>(xar_bytes[4]) << 8U) | xar_bytes[5];
        const uint64_t toc_end = header_size + toc_comp;
        const auto file = std::make_shared<CountingMetadataFile>(path, xar_bytes, toc_end);
        check_listing(file);
        CHECK(file->MetadataBytesRead() == toc_end);
    }
}

TEST_CASE(PREFIX "Distinguishes archive metadata I/O errors from an unexpected EOF")
{
    constexpr auto path = "/test/metadata.xar";
    const auto bytes =
        BuildArchiveBytes({{.path = "sample-file.txt", .content = "apple"}}, false, false, ARCHIVE_FORMAT_XAR);
    REQUIRE(InspectArchiveFile(MakeMemFile(path, bytes), path).status == ArchiveInspectionStatus::Ok);

    using Fault = MetadataFaultFile::Fault;
    for( const Fault fault : {Fault::Rewind, Fault::Read, Fault::Eof} ) {
        CAPTURE(static_cast<int>(fault));
        const auto file = std::make_shared<MetadataFaultFile>(path, bytes, fault);
        REQUIRE(file->Open(VFSFlags::OF_Read));
        const auto result = InspectArchiveFile(file, path);
        CHECK(result.status ==
              (fault == Fault::Eof ? ArchiveInspectionStatus::NotAnArchive : ArchiveInspectionStatus::Error));
        CHECK(result.entries.empty());
        CHECK_FALSE(result.error_detail.empty());
    }
}

TEST_CASE(PREFIX "Inspects valid 7-Zip with multiple files")
{
    constexpr auto path = "/test/valid.7z";
    const auto entries =
        std::vector<ArchiveSpecEntry>{{.path = "a.txt", .content = "apple"}, {.path = "b.txt", .content = "banana"}};
    const auto bytes = BuildArchiveBytes(entries, false, false, ARCHIVE_FORMAT_7ZIP);
    const auto result = InspectArchiveFile(MakeMemFile(path, bytes), path);
    INFO(result.error_detail);
    REQUIRE(result.status == ArchiveInspectionStatus::Ok);
    REQUIRE(result.entries.size() == entries.size());
    for( size_t i = 0; i < entries.size(); ++i )
        CHECK(result.entries[i].path == entries[i].path);
}

TEST_CASE(PREFIX "Lists standalone gzip and bzip2 aliases as single files")
{
    for( const auto &[path, filter] : {std::pair{"/test/report.txt.GZIP", ARCHIVE_FILTER_GZIP},
                                       std::pair{"/test/report.txt.bzip2", ARCHIVE_FILTER_BZIP2}} ) {
        CAPTURE(path);
        const auto bytes = BuildRawCompressedBytes("Hello, archive viewer!", filter);
        const auto result = InspectArchiveFile(MakeMemFile(path, bytes), path);
        REQUIRE(result.status == ArchiveInspectionStatus::Ok);
        REQUIRE(result.entries.size() == 1);
        CHECK(result.entries.front().path == "report.txt");
    }
}

TEST_CASE(PREFIX "Decodes concatenated GZIP and BZIP2 streams across 1-byte short reads")
{
    // Build an uncompressed PAX tar archive containing two entries, then split it across two members.
    std::vector<uint8_t> raw_tar;
    {
        struct archive *arc = archive_write_new();
        REQUIRE(arc != nullptr);
        REQUIRE(archive_write_set_format_pax_restricted(arc) == ARCHIVE_OK);
        archive_write_set_bytes_in_last_block(arc, 1);
        const auto write_cb = [](struct archive *, void *_client, const void *_buf, size_t _len) -> la_ssize_t {
            auto *out = static_cast<std::vector<uint8_t> *>(_client);
            const auto *src = static_cast<const uint8_t *>(_buf);
            out->insert(out->end(), src, src + _len);
            return static_cast<la_ssize_t>(_len);
        };
        REQUIRE(archive_write_open(arc, &raw_tar, nullptr, write_cb, nullptr) == ARCHIVE_OK);
        for( const char *name : {"part1.txt", "part2.txt"} ) {
            struct archive_entry *e = archive_entry_new();
            archive_entry_set_pathname(e, name);
            archive_entry_set_filetype(e, AE_IFREG);
            archive_entry_set_perm(e, 0644);
            archive_entry_set_size(e, 5);
            REQUIRE(archive_write_header(arc, e) == ARCHIVE_OK);
            REQUIRE(archive_write_data(arc, "hello", 5) == 5);
            archive_entry_free(e);
        }
        REQUIRE(archive_write_close(arc) == ARCHIVE_OK);
        REQUIRE(archive_write_free(arc) == ARCHIVE_OK);
    }

    const size_t mid = raw_tar.size() / 2;
    const std::string_view first_half{reinterpret_cast<const char *>(raw_tar.data()), mid};
    const std::string_view second_half{reinterpret_cast<const char *>(raw_tar.data() + mid), raw_tar.size() - mid};

    SECTION("Concatenated GZIP with 1-byte reads")
    {
        auto concat_gz = BuildRawGzipBytes(first_half);
        const auto part2_gz = BuildRawGzipBytes(second_half);
        concat_gz.insert(concat_gz.end(), part2_gz.begin(), part2_gz.end());

        const auto short_file =
            std::make_shared<ShortReadMemFile>("/test/concat.tar.gz", VFSHost::DummyHost(), concat_gz, 1);
        REQUIRE(short_file->Open(VFSFlags::OF_Read, nullptr));
        const auto res = InspectArchiveFile(short_file, "/test/concat.tar.gz");
        CHECK(res.status == ArchiveInspectionStatus::Ok);
        CHECK(res.format_name == "TAR · GZIP");
        REQUIRE(res.entries.size() == 2);
        CHECK(res.entries[0].path == "part1.txt");
        CHECK(res.entries[1].path == "part2.txt");
    }

    SECTION("Concatenated BZIP2 with 1-byte reads")
    {
        const auto compress_bz2 = [](const std::string_view _in) {
            std::vector<char> src(_in.begin(), _in.end());
            unsigned int out_len = static_cast<unsigned int>(_in.size() + (_in.size() / 100) + 1024);
            std::vector<uint8_t> out(out_len);
            REQUIRE(BZ2_bzBuffToBuffCompress(reinterpret_cast<char *>(out.data()),
                                             &out_len,
                                             src.data(),
                                             static_cast<unsigned int>(src.size()),
                                             1,
                                             0,
                                             0) == BZ_OK);
            out.resize(out_len);
            return out;
        };
        auto concat_bz2 = compress_bz2(first_half);
        const auto part2_bz2 = compress_bz2(second_half);
        concat_bz2.insert(concat_bz2.end(), part2_bz2.begin(), part2_bz2.end());

        const auto short_file =
            std::make_shared<ShortReadMemFile>("/test/concat.tar.bz2", VFSHost::DummyHost(), concat_bz2, 1);
        REQUIRE(short_file->Open(VFSFlags::OF_Read, nullptr));
        const auto res = InspectArchiveFile(short_file, "/test/concat.tar.bz2");
        CHECK(res.status == ArchiveInspectionStatus::Ok);
        CHECK(res.format_name == "TAR · BZIP2");
        REQUIRE(res.entries.size() == 2);
        CHECK(res.entries[0].path == "part1.txt");
        CHECK(res.entries[1].path == "part2.txt");
    }
}

TEST_CASE(PREFIX "Inspects real TAR.BZ2, TAR.XZ, TAR.ZSTD, and TAR.LZ4 archives")
{
    struct FilterCase {
        const char *path;
        const char *expected_label;
        int (*add_filter)(struct archive *);
    };
    const std::array<FilterCase, 4> cases{{
        {.path = "/test/a.tar.bz2", .expected_label = "TAR · BZIP2", .add_filter = archive_write_add_filter_bzip2},
        {.path = "/test/a.tar.xz", .expected_label = "TAR · XZ", .add_filter = archive_write_add_filter_xz},
        {.path = "/test/a.tar.zst", .expected_label = "TAR · ZSTD", .add_filter = archive_write_add_filter_zstd},
        {.path = "/test/a.tar.lz4", .expected_label = "TAR · LZ4", .add_filter = archive_write_add_filter_lz4},
    }};

    for( const auto &tc : cases ) {
        std::vector<uint8_t> bytes;
        struct archive *arc = archive_write_new();
        REQUIRE(arc != nullptr);
        REQUIRE(tc.add_filter(arc) == ARCHIVE_OK);
        REQUIRE(archive_write_set_format_pax_restricted(arc) == ARCHIVE_OK);
        archive_write_set_bytes_in_last_block(arc, 1);
        const auto write_cb = [](struct archive *, void *_client, const void *_buf, size_t _len) -> la_ssize_t {
            auto *out = static_cast<std::vector<uint8_t> *>(_client);
            const auto *src = static_cast<const uint8_t *>(_buf);
            out->insert(out->end(), src, src + _len);
            return static_cast<la_ssize_t>(_len);
        };
        REQUIRE(archive_write_open(arc, &bytes, nullptr, write_cb, nullptr) == ARCHIVE_OK);
        struct archive_entry *e = archive_entry_new();
        archive_entry_set_pathname(e, "dir/item.txt");
        archive_entry_set_filetype(e, AE_IFREG);
        archive_entry_set_perm(e, 0644);
        archive_entry_set_size(e, 4);
        REQUIRE(archive_write_header(arc, e) == ARCHIVE_OK);
        REQUIRE(archive_write_data(arc, "data", 4) == 4);
        archive_entry_free(e);
        REQUIRE(archive_write_close(arc) == ARCHIVE_OK);
        REQUIRE(archive_write_free(arc) == ARCHIVE_OK);

        const auto file = MakeMemFile(tc.path, bytes);
        const auto res = InspectArchiveFile(file, tc.path);
        CHECK(res.status == ArchiveInspectionStatus::Ok);
        CHECK(res.format_name == tc.expected_label);
        REQUIRE(res.entries.size() == 1);
        CHECK(res.entries[0].path == "dir/item.txt");
    }
}

TEST_CASE(PREFIX "Inspects single-file raw GZIP on a non-seekable sequential stream")
{
    const std::string payload(8192, 'Z');
    const auto bytes = BuildRawGzipBytes(payload);
    const auto seq_file = std::make_shared<SequentialMemFile>("/test/report.txt.gz", VFSHost::DummyHost(), bytes);
    REQUIRE(seq_file->Open(VFSFlags::OF_Read, nullptr));

    const auto res = InspectArchiveFile(seq_file, "/test/report.txt.gz");
    CHECK(res.status == ArchiveInspectionStatus::Ok);
    CHECK(res.format_name == "GZIP");
    CHECK(res.is_streaming_format);
    CHECK(res.uncompressed_size_unknown);
    REQUIRE(res.entries.size() == 1);
    CHECK(res.entries[0].path == "report.txt");
}

TEST_CASE(PREFIX "Streams RAR helper output and terminates producer immediately at limits")
{
    std::string tmpl = (std::filesystem::temp_directory_path() / "nc-rar-stream-ut-XXXXXX").native();
    std::vector<char> buf(tmpl.begin(), tmpl.end());
    buf.push_back('\0');
    REQUIRE(mkdtemp(buf.data()) != nullptr);
    const std::filesystem::path tmp_dir{buf.data()};
    const auto cleanup = at_scope_end([&] {
        std::error_code ec;
        std::filesystem::remove_all(tmp_dir, ec);
    });

    SECTION("Stops endless entry producer at max_entries and reaps child")
    {
        const auto pid_path = tmp_dir / "producer.pid";
        const auto script_path = tmp_dir / "fake_rar_entries.sh";
        {
            std::ofstream ofs(script_path);
            ofs << "#!/bin/sh\n";
            ofs << "echo $$ > \"" << pid_path.native() << "\"\n";
            ofs << "i=0\n";
            ofs << "while true; do\n";
            ofs << "  printf "
                   "'{\"index\":%d,\"name\":\"dir/file_%d.txt\",\"dir\":false,\"size\":12,\"mtime\":1700000000}\\n' "
                   "\"$i\" \"$i\" || exit 0\n";
            ofs << "  i=$((i + 1))\n";
            ofs << "done\n";
        }
        REQUIRE(::chmod(script_path.c_str(), 0755) == 0);

        ArchiveInspectionOptions opts;
        opts.max_entries = 5;
        const auto res = nc::vfs::detail::InspectRarHelperCommand(script_path.native(), {}, opts, {}, 1234, 1700000000);
        REQUIRE(res.has_value());
        CHECK(res->status == ArchiveInspectionStatus::Ok);
        CHECK(res->truncated);
        REQUIRE(res->entries.size() == 5);
        CHECK(res->entries[0].path == "dir/file_0.txt");
        CHECK(res->entries[4].path == "dir/file_4.txt");

        std::ifstream pid_in(pid_path);
        pid_t child_pid = -1;
        REQUIRE(pid_in >> child_pid);
        REQUIRE(child_pid > 0);
        CHECK(::kill(child_pid, 0) == -1);
        CHECK(errno == ESRCH);
    }

    SECTION("Stops producer emitting oversized JSON record at line limit")
    {
        const auto script_path = tmp_dir / "fake_rar_huge_line.sh";
        {
            std::ofstream ofs(script_path);
            ofs << "#!/bin/sh\n";
            ofs << "printf '{\"index\":0,\"name\":\"'\n";
            ofs << "dd if=/dev/zero bs=4096 count=128 2>/dev/null | tr '\\0' 'a'\n";
            ofs << "printf '\"}\\n'\n";
        }
        REQUIRE(::chmod(script_path.c_str(), 0755) == 0);

        ArchiveInspectionOptions opts;
        opts.max_path_bytes = 256;
        const auto res = nc::vfs::detail::InspectRarHelperCommand(script_path.native(), {}, opts, {}, 1234, 1700000000);
        REQUIRE(res.has_value());
        CHECK(res->status == ArchiveInspectionStatus::Ok);
        CHECK(res->truncated);
        CHECK(res->entries.empty());
    }
}

} // namespace ArchiveInspectionTest

#undef PREFIX
