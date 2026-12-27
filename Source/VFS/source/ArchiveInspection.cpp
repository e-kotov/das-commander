// Copyright (C) 2026 Nimble Commander-Fork contributors. Subject to GNU General Public License version 3.
#include "../include/VFS/ArchiveInspection.h"
#include "../include/VFS/VFSSeqToRandomWrapper.h"
#include "ArcHelper/Helper.h"
#include "ArcHelper/Protocol.h"
#include "ArcLA/EncodingDetection.h"
#include "ArcLARaw/Host.h"
#include <Base/CFPtr.h>
#include <Base/CFStackAllocator.h>
#include <Base/StackAllocator.h>
#include <Base/algo.h>
#include <Utility/DataBlockAnalysis.h>
#include <Utility/PathManip.h>
#include <algorithm>
#include <array>
#include <cctype>
#include <cerrno>
#include <chrono>
#include <cstring>
#include <libarchive/archive.h>
#include <libarchive/archive_entry.h>
#include <limits>
#include <memory_resource>
#include <optional>
#include <sys/stat.h>

namespace nc::vfs {
namespace {
namespace archive_inspection_detail {

constexpr std::chrono::seconds kRarHelperInspectTimeout{15};
constexpr size_t kInspectionReadBufferSize = 32768;

enum class NormalizePathStatus : uint8_t {
    Ok = 0,
    Empty,
    LimitExceeded
};

struct NormalizedPathResult {
    NormalizePathStatus status = NormalizePathStatus::Empty;
    std::string path;
};

size_t MaxRawPathBytes(const size_t _max_path_bytes) noexcept
{
    if( _max_path_bytes == 0 )
        return 0;
    constexpr size_t kRawMultiplier = 4;
    if( _max_path_bytes > std::numeric_limits<size_t>::max() / kRawMultiplier )
        return std::numeric_limits<size_t>::max();
    return _max_path_bytes * kRawMultiplier;
}

size_t MaxHeadersToScan(const size_t _max_entries) noexcept
{
    if( _max_entries == 0 )
        return 0;
    if( _max_entries > std::numeric_limits<size_t>::max() / 2 )
        return std::numeric_limits<size_t>::max();
    return std::max(_max_entries * 2, size_t{64});
}

std::string ASCIILower(std::string_view _sv)
{
    std::string out{_sv};
    std::ranges::transform(out, out.begin(), [](unsigned char _ch) {
        return (_ch >= 'A' && _ch <= 'Z') ? static_cast<char>(_ch - 'A' + 'a') : static_cast<char>(_ch);
    });
    return out;
}

bool ContainsCaseInsensitive(std::string_view _haystack, std::string_view _needle) noexcept
{
    if( _needle.empty() )
        return true;
    if( _haystack.size() < _needle.size() )
        return false;
    const auto sub = std::ranges::search(_haystack, _needle, [](char _a, char _b) {
        return std::tolower(static_cast<unsigned char>(_a)) == std::tolower(static_cast<unsigned char>(_b));
    });
    return !sub.empty();
}

bool IsEncryptedErrorText(std::string_view _msg) noexcept
{
    return ContainsCaseInsensitive(_msg, "passphrase") || ContainsCaseInsensitive(_msg, "encrypted") ||
           ContainsCaseInsensitive(_msg, "password");
}

NormalizedPathResult NormalizeEntryPath(const std::string_view _raw, const size_t _max_bytes, const size_t _max_depth)
{
    NormalizedPathResult out;
    out.path.reserve(_max_bytes > 0 ? std::min(_raw.size(), _max_bytes) : _raw.size());

    size_t depth = 0;
    size_t pos = 0;
    while( pos < _raw.size() ) {
        while( pos < _raw.size() && _raw[pos] == '/' )
            ++pos;
        if( pos >= _raw.size() )
            break;
        size_t end = _raw.find('/', pos);
        if( end == std::string_view::npos )
            end = _raw.size();
        const std::string_view component = _raw.substr(pos, end - pos);
        pos = end;

        if( component.empty() || component == "." || component == ".." )
            continue;
        if( _max_depth > 0 && depth >= _max_depth ) {
            out.status = NormalizePathStatus::LimitExceeded;
            out.path.clear();
            return out;
        }
        const size_t sep_len = out.path.empty() ? 0 : 1;
        if( _max_bytes > 0 &&
            (component.size() > _max_bytes || (out.path.size() + sep_len) > (_max_bytes - component.size())) ) {
            out.status = NormalizePathStatus::LimitExceeded;
            out.path.clear();
            return out;
        }
        if( !out.path.empty() )
            out.path.push_back('/');
        out.path.append(component);
        ++depth;
    }
    out.status = out.path.empty() ? NormalizePathStatus::Empty : NormalizePathStatus::Ok;
    return out;
}

void AppendDecodedUTF8(const std::span<const std::byte> _bytes, const CFStringEncoding _encoding, std::pmr::string &_to)
{
    const base::CFStackAllocator alloc;
    const base::CFPtr<CFStringRef> str =
        base::CFPtr<CFStringRef>::adopt(CFStringCreateWithBytesNoCopy(alloc,
                                                                      reinterpret_cast<const UInt8 *>(_bytes.data()),
                                                                      static_cast<CFIndex>(_bytes.size()),
                                                                      _encoding,
                                                                      false,
                                                                      kCFAllocatorNull));
    if( str ) {
        if( const char *utf8 = CFStringGetCStringPtr(str.get(), kCFStringEncodingUTF8) ) {
            _to.append(utf8);
            return;
        }
        char buf[4096];
        if( CFStringGetCString(str.get(), buf, static_cast<CFIndex>(sizeof(buf)), kCFStringEncodingUTF8) ) {
            _to.append(buf);
            return;
        }
    }
    _to.append(reinterpret_cast<const char *>(_bytes.data()), _bytes.size());
}

void DecodeEntryPathname(std::string_view _raw,
                         std::optional<CFStringEncoding> &_detected_encoding,
                         std::pmr::string &_out)
{
    _out.clear();
    if( _detected_encoding ) {
        AppendDecodedUTF8({reinterpret_cast<const std::byte *>(_raw.data()), _raw.size()}, *_detected_encoding, _out);
        return;
    }
    if( IsValidUTF8String(_raw.data(), _raw.size()) ) {
        _out.append(_raw);
        return;
    }
    _detected_encoding = arc::DetectEncoding(_raw.data(), _raw.size());
    AppendDecodedUTF8({reinterpret_cast<const std::byte *>(_raw.data()), _raw.size()}, *_detected_encoding, _out);
}

std::string FilterDisplayName(const int _filter_code)
{
    switch( _filter_code ) {
        case ARCHIVE_FILTER_GZIP:
            return "GZIP";
        case ARCHIVE_FILTER_BZIP2:
            return "BZIP2";
        case ARCHIVE_FILTER_XZ:
            return "XZ";
        case ARCHIVE_FILTER_ZSTD:
            return "ZSTD";
        case ARCHIVE_FILTER_LZMA:
            return "LZMA";
        case ARCHIVE_FILTER_LZIP:
            return "LZIP";
        case ARCHIVE_FILTER_LZ4:
            return "LZ4";
        case ARCHIVE_FILTER_LZOP:
            return "LZOP";
        case ARCHIVE_FILTER_COMPRESS:
            return "COMPRESS";
        case ARCHIVE_FILTER_RPM:
            return "RPM";
        case ARCHIVE_FILTER_UU:
            return "UU";
        default:
            return {};
    }
}

std::string FormatDisplayName(const int _format_code, const int _filter_code, const std::string_view _path_hint)
{
    const int base = _format_code & ARCHIVE_FORMAT_BASE_MASK;
    std::string fmt_label;
    switch( base ) {
        case ARCHIVE_FORMAT_ZIP:
            fmt_label = "ZIP";
            break;
        case ARCHIVE_FORMAT_7ZIP:
            fmt_label = "7-Zip";
            break;
        case ARCHIVE_FORMAT_RAR:
        case ARCHIVE_FORMAT_RAR_V5:
            fmt_label = "RAR";
            break;
        case ARCHIVE_FORMAT_TAR:
            fmt_label = "TAR";
            break;
        case ARCHIVE_FORMAT_ISO9660:
            fmt_label = "ISO 9660";
            break;
        case ARCHIVE_FORMAT_CAB:
            fmt_label = "CAB";
            break;
        case ARCHIVE_FORMAT_XAR:
            fmt_label = "XAR";
            break;
        case ARCHIVE_FORMAT_CPIO:
            fmt_label = "CPIO";
            break;
        case ARCHIVE_FORMAT_AR:
            fmt_label = "AR";
            break;
        case ARCHIVE_FORMAT_LHA:
            fmt_label = "LHA";
            break;
        case ARCHIVE_FORMAT_MTREE:
            fmt_label = "MTREE";
            break;
        case ARCHIVE_FORMAT_WARC:
            fmt_label = "WARC";
            break;
        case ARCHIVE_FORMAT_SHAR:
            fmt_label = "SHAR";
            break;
        case ARCHIVE_FORMAT_RAW:
            fmt_label = FilterDisplayName(_filter_code);
            return fmt_label.empty() ? GuessArchiveFormatLabel(_path_hint) : fmt_label;
        default:
            return GuessArchiveFormatLabel(_path_hint);
    }

    const std::string flt_label = FilterDisplayName(_filter_code);
    if( !flt_label.empty() && _filter_code != ARCHIVE_FILTER_NONE && base == ARCHIVE_FORMAT_TAR )
        return fmt_label + " · " + flt_label;
    if( !flt_label.empty() && _filter_code != ARCHIVE_FILTER_NONE && base != ARCHIVE_FORMAT_ZIP &&
        base != ARCHIVE_FORMAT_7ZIP && base != ARCHIVE_FORMAT_RAR && base != ARCHIVE_FORMAT_RAR_V5 ) {
        return fmt_label + " · " + flt_label;
    }
    return fmt_label;
}

bool IsRecognizedContainerFormat(const int _format_code) noexcept
{
    const int base = _format_code & ARCHIVE_FORMAT_BASE_MASK;
    return base == ARCHIVE_FORMAT_ZIP || base == ARCHIVE_FORMAT_7ZIP || base == ARCHIVE_FORMAT_RAR ||
           base == ARCHIVE_FORMAT_RAR_V5 || base == ARCHIVE_FORMAT_TAR || base == ARCHIVE_FORMAT_ISO9660 ||
           base == ARCHIVE_FORMAT_CAB || base == ARCHIVE_FORMAT_XAR || base == ARCHIVE_FORMAT_CPIO ||
           base == ARCHIVE_FORMAT_AR || base == ARCHIVE_FORMAT_LHA || base == ARCHIVE_FORMAT_MTREE ||
           base == ARCHIVE_FORMAT_WARC || base == ARCHIVE_FORMAT_SHAR;
}

struct InspectionMediator {
    VFSFilePtr file;
    VFSCancelChecker cancel_checker;
    uint64_t max_decompressed_bytes = 0;
    uint64_t max_read_bytes = 0;
    uint64_t total_bytes_read = 0;
    bool cancelled = false;
    bool budget_exceeded = false;
    std::unique_ptr<char[]> buf{new char[kInspectionReadBufferSize]};

    [[nodiscard]] bool CheckBudget(struct ::archive *_arc) noexcept
    {
        if( max_read_bytes > 0 && total_bytes_read > max_read_bytes ) {
            budget_exceeded = true;
            return false;
        }
        if( max_decompressed_bytes > 0 && _arc != nullptr ) {
            const int filter_count = archive_filter_count(_arc);
            const int filter_code = filter_count > 0 ? archive_filter_code(_arc, 0) : ARCHIVE_FILTER_NONE;
            if( filter_code != ARCHIVE_FILTER_NONE ) {
                const la_int64_t decompressed = archive_filter_bytes(_arc, 0);
                if( decompressed > 0 && static_cast<uint64_t>(decompressed) > max_decompressed_bytes ) {
                    budget_exceeded = true;
                    return false;
                }
            }
        }
        return true;
    }

    static la_ssize_t ReadCallback(struct ::archive *_arc, void *_client_data, const void **_buff)
    {
        auto *self = static_cast<InspectionMediator *>(_client_data);
        if( self->cancel_checker && self->cancel_checker() ) {
            self->cancelled = true;
            return ARCHIVE_FATAL;
        }
        if( !self->CheckBudget(_arc) )
            return ARCHIVE_FATAL;
        *_buff = self->buf.get();
        const std::expected<size_t, Error> res = self->file->Read(self->buf.get(), kInspectionReadBufferSize);
        if( !res )
            return ARCHIVE_FATAL;
        self->total_bytes_read += *res;
        if( !self->CheckBudget(_arc) )
            return ARCHIVE_FATAL;
        return static_cast<la_ssize_t>(*res);
    }

    static la_int64_t
    SeekCallback(struct ::archive *_arc, void *_client_data, const la_int64_t _offset, const int _whence)
    {
        auto *self = static_cast<InspectionMediator *>(_client_data);
        if( self->cancel_checker && self->cancel_checker() ) {
            self->cancelled = true;
            return ARCHIVE_FATAL;
        }
        if( !self->CheckBudget(_arc) )
            return ARCHIVE_FATAL;
        const std::expected<uint64_t, Error> res = self->file->Seek(static_cast<off_t>(_offset), _whence);
        if( !res )
            return ARCHIVE_FATAL;
        return static_cast<la_int64_t>(*res);
    }
};

struct ::archive *CreateContainerReader()
{
    struct ::archive *arc = archive_read_new();
    if( arc == nullptr )
        return nullptr;

    archive_read_support_filter_bzip2(arc);
    archive_read_support_filter_compress(arc);
    archive_read_support_filter_gzip(arc);
    archive_read_support_filter_lzip(arc);
    archive_read_support_filter_lzma(arc);
    archive_read_support_filter_xz(arc);
    archive_read_support_filter_uu(arc);
    archive_read_support_filter_rpm(arc);
    archive_read_support_filter_lzop(arc);
    archive_read_support_filter_lz4(arc);
    archive_read_support_filter_zstd(arc);

    archive_read_support_format_ar(arc);
    archive_read_support_format_cpio(arc);
    archive_read_support_format_lha(arc);
    archive_read_support_format_mtree(arc);
    archive_read_support_format_tar(arc);
    archive_read_support_format_xar(arc);
    archive_read_support_format_7zip(arc);
    archive_read_support_format_cab(arc);
    archive_read_support_format_iso9660(arc);
    archive_read_support_format_warc(arc);
    archive_read_support_format_zip(arc);
    archive_read_support_format_rar(arc);
    archive_read_support_format_rar5(arc);
    archive_read_support_format_empty(arc);
    return arc;
}

struct ::archive *CreateRawStreamReader()
{
    struct ::archive *arc = archive_read_new();
    if( arc == nullptr )
        return nullptr;

    archive_read_support_filter_bzip2(arc);
    archive_read_support_filter_compress(arc);
    archive_read_support_filter_gzip(arc);
    archive_read_support_filter_lzip(arc);
    archive_read_support_filter_lzma(arc);
    archive_read_support_filter_xz(arc);
    archive_read_support_filter_lzop(arc);
    archive_read_support_filter_lz4(arc);
    archive_read_support_filter_zstd(arc);
    archive_read_support_format_raw(arc);
    return arc;
}

std::optional<ArchiveInspectionResult> TryInspectWithRarHelper(const VFSHostPtr &_host,
                                                               const std::string_view _path,
                                                               const ArchiveInspectionOptions &_options,
                                                               const VFSCancelChecker &_cancel_checker,
                                                               const uint64_t _compressed_size,
                                                               const time_t _archive_mtime)
{
    if( !_host || !_host->IsNativeFS() )
        return std::nullopt;

    const std::optional<std::string> helper_path = rar::FindHelper();
    if( !helper_path )
        return std::nullopt;

    if( !rar::LooksLikeRarArchive(*_host, _path, _cancel_checker) )
        return std::nullopt;

    ArchiveInspectionResult result;
    result.format_name = "RAR";
    result.compressed_size = _compressed_size;
    result.archive_mtime = _archive_mtime;
    result.is_streaming_format = false;

    const std::vector<std::string> args{"list", std::string{_path}};
    std::expected<rar::ChildProcess, Error> process = rar::ChildProcess::Spawn(*helper_path, args, std::nullopt);
    if( !process )
        return std::nullopt;
    const auto terminate_process = at_scope_end([&] { process->Terminate(); });

    const std::expected<std::string, Error> output =
        rar::ReadChildOutput(*process, _cancel_checker, kRarHelperInspectTimeout);
    if( !output ) {
        if( output.error() == Error{Error::POSIX, ECANCELED} ) {
            result.status = ArchiveInspectionStatus::Cancelled;
            return result;
        }
        return std::nullopt;
    }

    const std::expected<std::optional<int>, Error> exit_code = process->WaitFor(rar::kHelperExitTimeout);
    if( !exit_code || !exit_code->has_value() )
        return std::nullopt;

    if( **exit_code != 0 ) {
        const Error mapped = rar::ErrorForHelperExitCode(**exit_code);
        if( mapped == Error{Error::POSIX, ECANCELED} ) {
            result.status = ArchiveInspectionStatus::Cancelled;
            return result;
        }
        if( mapped == Error{Error::POSIX, ENEEDAUTH} ) {
            result.status = ArchiveInspectionStatus::EncryptedHeaders;
            result.has_encrypted_entries = true;
            return result;
        }
        return std::nullopt;
    }

    const std::optional<rar::Listing> listing = rar::ParseListing(*output);
    if( !listing )
        return std::nullopt;

    result.status = ArchiveInspectionStatus::Ok;
    result.entries.reserve(std::min(listing->entries.size(), _options.max_entries));

    const size_t max_raw_path_bytes = MaxRawPathBytes(_options.max_path_bytes);
    const size_t max_headers = MaxHeadersToScan(_options.max_entries);
    size_t headers_seen = 0;

    for( const rar::Entry &src : listing->entries ) {
        if( _cancel_checker && _cancel_checker() ) {
            result.status = ArchiveInspectionStatus::Cancelled;
            result.entries.clear();
            return result;
        }
        if( max_headers > 0 && headers_seen >= max_headers ) {
            result.truncated = true;
            break;
        }
        ++headers_seen;

        if( max_raw_path_bytes > 0 && src.name.size() > max_raw_path_bytes ) {
            result.truncated = true;
            continue;
        }
        NormalizedPathResult norm = NormalizeEntryPath(src.name, _options.max_path_bytes, _options.max_path_depth);
        if( norm.status == NormalizePathStatus::LimitExceeded ) {
            result.truncated = true;
            continue;
        }
        if( norm.status != NormalizePathStatus::Ok )
            continue;

        if( src.encrypted )
            result.has_encrypted_entries = true;

        if( result.entries.size() >= _options.max_entries ) {
            result.truncated = true;
            break;
        }

        ArchiveInspectionEntry entry;
        entry.path = std::move(norm.path);
        entry.uncompressed_size = src.dir ? 0 : src.size;
        entry.mtime = src.mtime;
        entry.is_dir = src.dir;
        entry.is_symlink = src.IsLink();
        entry.is_encrypted = src.encrypted;
        if( src.link_target && (_options.max_path_bytes == 0 || src.link_target->size() <= _options.max_path_bytes) )
            entry.symlink_target = *src.link_target;

        if( entry.is_dir )
            ++result.dir_count;
        else {
            ++result.file_count;
            result.uncompressed_size += entry.uncompressed_size;
        }
        result.entries.push_back(std::move(entry));
    }

    return result;
}

ArchiveInspectionResult InspectRawSingleStream(const VFSFilePtr &_file,
                                               const std::string_view _path_hint,
                                               const ArchiveInspectionOptions &_options,
                                               const VFSCancelChecker &_cancel_checker,
                                               const uint64_t _compressed_size,
                                               const time_t _archive_mtime)
{
    ArchiveInspectionResult result;
    result.compressed_size = _compressed_size;
    result.archive_mtime = _archive_mtime;
    result.is_streaming_format = true;
    result.format_name = GuessArchiveFormatLabel(_path_hint);

    if( _file->GetReadParadigm() >= VFSFile::ReadParadigm::Seek ) {
        if( !_file->Seek(0, VFSFile::Seek_Set) ) {
            result.status = ArchiveInspectionStatus::NotAnArchive;
            return result;
        }
    }

    struct ::archive *arc = CreateRawStreamReader();
    if( arc == nullptr ) {
        result.status = ArchiveInspectionStatus::Error;
        result.error_detail = "Failed to initialize libarchive reader";
        return result;
    }
    const auto free_arc = at_scope_end([&] { archive_read_free(arc); });

    InspectionMediator mediator;
    mediator.file = _file;
    mediator.cancel_checker = _cancel_checker;
    mediator.max_decompressed_bytes = _options.max_decompressed_bytes;
    mediator.max_read_bytes = _options.max_read_bytes;
    archive_read_set_callback_data(arc, &mediator);
    archive_read_set_read_callback(arc, InspectionMediator::ReadCallback);

    if( archive_read_open1(arc) != ARCHIVE_OK ) {
        if( mediator.cancelled || (_cancel_checker && _cancel_checker()) ) {
            result.status = ArchiveInspectionStatus::Cancelled;
            return result;
        }
        if( mediator.budget_exceeded ) {
            result.status = ArchiveInspectionStatus::Error;
            result.error_detail = "Archive exceeded inspection decompression limit";
            return result;
        }
        result.status = ArchiveInspectionStatus::NotAnArchive;
        return result;
    }

    struct ::archive_entry *aentry = nullptr;
    const int ret = archive_read_next_header(arc, &aentry);
    if( mediator.cancelled || (_cancel_checker && _cancel_checker()) ) {
        result.status = ArchiveInspectionStatus::Cancelled;
        return result;
    }
    if( mediator.budget_exceeded ) {
        result.status = ArchiveInspectionStatus::Error;
        result.error_detail = "Archive exceeded inspection decompression limit";
        return result;
    }

    const int filter_count = archive_filter_count(arc);
    const int filter_code = filter_count > 0 ? archive_filter_code(arc, 0) : ARCHIVE_FILTER_NONE;
    if( ret != ARCHIVE_OK || filter_code == ARCHIVE_FILTER_NONE ) {
        result.status = ArchiveInspectionStatus::NotAnArchive;
        return result;
    }

    const std::string_view deduced = ArchiveRawHost::DeduceFilename(_path_hint);
    ArchiveInspectionEntry entry;
    entry.path = deduced.empty() ? std::string{"data"} : std::string{deduced};
    entry.is_dir = false;
    entry.uncompressed_size = 0;
    entry.mtime = _archive_mtime;

    result.status = ArchiveInspectionStatus::Ok;
    result.format_name = FormatDisplayName(ARCHIVE_FORMAT_RAW, filter_code, _path_hint);
    result.uncompressed_size_unknown = true;
    result.file_count = 1;
    result.entries.push_back(std::move(entry));
    return result;
}

ArchiveInspectionResult InspectArchiveFileImpl(const VFSFilePtr &_file,
                                               const std::string_view _path_hint,
                                               const ArchiveInspectionOptions &_options,
                                               const VFSCancelChecker &_cancel_checker,
                                               const uint64_t _known_compressed_size,
                                               const time_t _known_mtime)
{
    ArchiveInspectionResult result;
    result.compressed_size = _known_compressed_size;
    result.archive_mtime = _known_mtime;
    result.is_streaming_format = IsStreamingArchivePath(_path_hint);
    result.format_name = GuessArchiveFormatLabel(_path_hint);

    if( _cancel_checker && _cancel_checker() ) {
        result.status = ArchiveInspectionStatus::Cancelled;
        return result;
    }

    if( !_file ) {
        result.status = ArchiveInspectionStatus::Error;
        result.error_detail = "Null archive file handle";
        return result;
    }

    const VFSHostPtr file_host = _file->Host();
    const bool is_remote_host = file_host && !file_host->IsNativeFS() && file_host != VFSHost::DummyHost();
    const auto should_defer = [&] {
        if( _options.force_scan )
            return false;
        if( is_remote_host && result.compressed_size > _options.remote_auto_scan_limit )
            return true;
        if( result.is_streaming_format && result.compressed_size > _options.streaming_auto_scan_limit )
            return true;
        return false;
    };

    if( result.compressed_size > 0 && should_defer() ) {
        result.status = ArchiveInspectionStatus::DeferredLargeArchive;
        return result;
    }

    bool opened_here = false;
    if( !_file->IsOpened() ) {
        const auto open_rc = _file->Open(VFSFlags::OF_Read, _cancel_checker);
        if( !open_rc ) {
            result.status = ArchiveInspectionStatus::Error;
            result.error_detail = open_rc.error().LocalizedFailureReason();
            return result;
        }
        opened_here = true;
    }
    const auto close_if_opened = at_scope_end([&] {
        if( opened_here )
            std::ignore = _file->Close();
    });

    if( result.compressed_size == 0 ) {
        if( const auto sz = _file->Size(); sz )
            result.compressed_size = *sz;
    }
    if( result.compressed_size == 0 ) {
        result.status = ArchiveInspectionStatus::NotAnArchive;
        return result;
    }

    if( should_defer() ) {
        result.status = ArchiveInspectionStatus::DeferredLargeArchive;
        return result;
    }

    if( _file->GetReadParadigm() >= VFSFile::ReadParadigm::Seek ) {
        std::ignore = _file->Seek(0, VFSFile::Seek_Set);
    }

    bool try_raw_fallback = false;
    {
        struct ::archive *arc = CreateContainerReader();
        if( arc == nullptr ) {
            result.status = ArchiveInspectionStatus::Error;
            result.error_detail = "Failed to initialize libarchive reader";
            return result;
        }
        const auto free_arc = at_scope_end([&] { archive_read_free(arc); });

        InspectionMediator mediator;
        mediator.file = _file;
        mediator.cancel_checker = _cancel_checker;
        mediator.max_decompressed_bytes = _options.max_decompressed_bytes;
        mediator.max_read_bytes = _options.max_read_bytes;
        archive_read_set_callback_data(arc, &mediator);
        archive_read_set_read_callback(arc, InspectionMediator::ReadCallback);
        if( _file->GetReadParadigm() >= VFSFile::ReadParadigm::Random )
            archive_read_set_seek_callback(arc, InspectionMediator::SeekCallback);

        const int open_res = archive_read_open1(arc);
        if( mediator.cancelled || (_cancel_checker && _cancel_checker()) ) {
            result.status = ArchiveInspectionStatus::Cancelled;
            return result;
        }
        if( mediator.budget_exceeded ) {
            result.status = ArchiveInspectionStatus::Error;
            result.error_detail = "Archive exceeded inspection decompression limit";
            return result;
        }

        if( open_res != ARCHIVE_OK ) {
            const char *err_str = archive_error_string(arc);
            if( err_str != nullptr && IsEncryptedErrorText(err_str) ) {
                result.status = ArchiveInspectionStatus::EncryptedHeaders;
                result.has_encrypted_entries = true;
                return result;
            }
            if( ArchiveRawHost::HasSupportedExtension(_path_hint) ) {
                try_raw_fallback = true;
            }
            else {
                result.status = ArchiveInspectionStatus::NotAnArchive;
                if( err_str != nullptr )
                    result.error_detail = err_str;
                return result;
            }
        }
        else {
            std::optional<CFStringEncoding> detected_encoding;
            StackAllocator alloc;
            std::pmr::string decoded_path{&alloc};
            std::pmr::string decoded_link{&alloc};

            const size_t max_raw_path_bytes = MaxRawPathBytes(_options.max_path_bytes);
            const size_t max_headers = MaxHeadersToScan(_options.max_entries);
            size_t headers_seen = 0;

            struct ::archive_entry *aentry = nullptr;
            int ret = ARCHIVE_OK;
            while( (ret = archive_read_next_header(arc, &aentry)) == ARCHIVE_OK ) {
                if( _cancel_checker && _cancel_checker() ) {
                    result.status = ArchiveInspectionStatus::Cancelled;
                    result.entries.clear();
                    return result;
                }
                if( max_headers > 0 && headers_seen >= max_headers ) {
                    result.truncated = true;
                    break;
                }
                ++headers_seen;

                const struct stat *st = archive_entry_stat(aentry);
                const bool is_dir = (st != nullptr) && ((st->st_mode & S_IFMT) == S_IFDIR);
                const uint64_t entry_uncompressed_size =
                    (st != nullptr && !is_dir && st->st_size > 0) ? static_cast<uint64_t>(st->st_size) : 0;

                const auto exceeds_scan_budget = [&] {
                    const int cur_flt_count = archive_filter_count(arc);
                    const int cur_flt_code = cur_flt_count > 0 ? archive_filter_code(arc, 0) : ARCHIVE_FILTER_NONE;
                    if( cur_flt_code != ARCHIVE_FILTER_NONE && _options.max_decompressed_bytes > 0 ) {
                        const la_int64_t decompressed_raw = archive_filter_bytes(arc, 0);
                        const uint64_t decompressed_so_far =
                            decompressed_raw > 0 ? static_cast<uint64_t>(decompressed_raw) : 0;
                        if( decompressed_so_far >= _options.max_decompressed_bytes ||
                            entry_uncompressed_size > (_options.max_decompressed_bytes - decompressed_so_far) ) {
                            return true;
                        }
                    }
                    else if( _file->GetReadParadigm() < VFSFile::ReadParadigm::Random && _options.max_read_bytes > 0 ) {
                        if( mediator.total_bytes_read >= _options.max_read_bytes ||
                            entry_uncompressed_size > (_options.max_read_bytes - mediator.total_bytes_read) ) {
                            return true;
                        }
                    }
                    return false;
                };

                const char *raw_path = archive_entry_pathname(aentry);
                if( st == nullptr || raw_path == nullptr || raw_path[0] == '\0' ) {
                    if( exceeds_scan_budget() ) {
                        result.truncated = true;
                        break;
                    }
                    continue;
                }

                const std::string_view raw_path_sv{raw_path};
                if( max_raw_path_bytes > 0 && raw_path_sv.size() > max_raw_path_bytes ) {
                    result.truncated = true;
                    if( exceeds_scan_budget() )
                        break;
                    continue;
                }

                DecodeEntryPathname(raw_path_sv, detected_encoding, decoded_path);
                NormalizedPathResult norm =
                    NormalizeEntryPath(decoded_path, _options.max_path_bytes, _options.max_path_depth);
                if( norm.status == NormalizePathStatus::LimitExceeded ) {
                    result.truncated = true;
                    if( exceeds_scan_budget() )
                        break;
                    continue;
                }
                if( norm.status != NormalizePathStatus::Ok ) {
                    if( exceeds_scan_budget() ) {
                        result.truncated = true;
                        break;
                    }
                    continue;
                }

                const bool entry_encrypted =
                    archive_entry_is_data_encrypted(aentry) > 0 || archive_entry_is_metadata_encrypted(aentry) > 0;
                if( entry_encrypted )
                    result.has_encrypted_entries = true;

                if( result.entries.size() >= _options.max_entries ) {
                    result.truncated = true;
                    break;
                }

                const bool is_symlink = (st->st_mode & S_IFMT) == S_IFLNK;

                ArchiveInspectionEntry entry;
                entry.path = std::move(norm.path);
                entry.is_dir = is_dir;
                entry.is_symlink = is_symlink;
                entry.is_encrypted = entry_encrypted;
                entry.uncompressed_size = entry_uncompressed_size;

                if( archive_entry_mtime_is_set(aentry) != 0 && st->st_mtimespec.tv_sec != 0 )
                    entry.mtime = st->st_mtimespec.tv_sec;

                if( is_symlink ) {
                    if( const char *raw_link = archive_entry_symlink(aentry);
                        raw_link != nullptr && raw_link[0] != '\0' ) {
                        const std::string_view raw_link_sv{raw_link};
                        if( max_raw_path_bytes == 0 || raw_link_sv.size() <= max_raw_path_bytes ) {
                            DecodeEntryPathname(raw_link_sv, detected_encoding, decoded_link);
                            if( _options.max_path_bytes == 0 || decoded_link.size() <= _options.max_path_bytes )
                                entry.symlink_target.assign(decoded_link.data(), decoded_link.size());
                        }
                    }
                }

                if( is_dir ) {
                    ++result.dir_count;
                }
                else {
                    ++result.file_count;
                    result.uncompressed_size += entry.uncompressed_size;
                }
                result.entries.push_back(std::move(entry));

                // Stop before calling archive_read_next_header again if skipping this entry's
                // payload would exceed the decompression or sequential-read budget.
                if( exceeds_scan_budget() ) {
                    result.truncated = true;
                    break;
                }
            }

            if( mediator.cancelled || (_cancel_checker && _cancel_checker()) ) {
                result.status = ArchiveInspectionStatus::Cancelled;
                result.entries.clear();
                return result;
            }

            const int fmt_code = archive_format(arc);
            const int flt_count = archive_filter_count(arc);
            const int flt_code = flt_count > 0 ? archive_filter_code(arc, 0) : ARCHIVE_FILTER_NONE;
            result.format_name = FormatDisplayName(fmt_code, flt_code, _path_hint);

            if( mediator.budget_exceeded ) {
                if( !result.entries.empty() ) {
                    result.truncated = true;
                    result.status = ArchiveInspectionStatus::Ok;
                    return result;
                }
                result.status = ArchiveInspectionStatus::Error;
                result.error_detail = "Archive exceeded inspection decompression limit";
                return result;
            }

            const char *err_str = archive_error_string(arc);
            const bool err_indicates_encrypted = (err_str != nullptr && IsEncryptedErrorText(err_str));
            const bool arc_has_encrypted = archive_read_has_encrypted_entries(arc) > 0;
            if( arc_has_encrypted )
                result.has_encrypted_entries = true;

            if( result.entries.empty() && (err_indicates_encrypted || (arc_has_encrypted && ret != ARCHIVE_EOF)) ) {
                result.status = ArchiveInspectionStatus::EncryptedHeaders;
                result.has_encrypted_entries = true;
                return result;
            }

            if( ret == ARCHIVE_EOF || result.truncated ) {
                if( !result.entries.empty() || IsRecognizedContainerFormat(fmt_code) ) {
                    result.status = ArchiveInspectionStatus::Ok;
                    return result;
                }
                // Empty format detected — fall back to raw stream check for single-file .gz/.xz/etc.
                if( ArchiveRawHost::HasSupportedExtension(_path_hint) ) {
                    try_raw_fallback = true;
                }
                else {
                    result.status = ArchiveInspectionStatus::NotAnArchive;
                    return result;
                }
            }
            else if( !result.entries.empty() && result.has_encrypted_entries && err_indicates_encrypted ) {
                result.status = ArchiveInspectionStatus::Ok;
                return result;
            }
            else if( ArchiveRawHost::HasSupportedExtension(_path_hint) ) {
                try_raw_fallback = true;
            }
            else {
                result.status = ArchiveInspectionStatus::NotAnArchive;
                if( err_str != nullptr )
                    result.error_detail = err_str;
                return result;
            }
        }
    }

    if( try_raw_fallback ) {
        return InspectRawSingleStream(
            _file, _path_hint, _options, _cancel_checker, result.compressed_size, result.archive_mtime);
    }

    result.status = ArchiveInspectionStatus::NotAnArchive;
    return result;
}

} // namespace archive_inspection_detail
} // namespace

bool IsStreamingArchivePath(const std::string_view _path) noexcept
{
    const std::string lower_name = archive_inspection_detail::ASCIILower(utility::PathManip::Filename(_path));
    if( lower_name.empty() )
        return false;

    static constexpr std::array<std::string_view, 23> kStreamingSuffixes{
        ".tar.gz", ".tar.bz2", ".tar.xz", ".tar.zst", ".tar.lz", ".tar.lz4", ".tar.lzma", ".tar.lzo",
        ".tgz",    ".tbz",     ".tbz2",   ".txz",     ".tzst",   ".tlz",     ".cpgz",     ".gz",
        ".gzip",   ".bz2",     ".bzip2",  ".xz",      ".zst",    ".lz",      ".lz4",
    };
    for( const std::string_view suffix : kStreamingSuffixes ) {
        if( lower_name.ends_with(suffix) )
            return true;
    }
    return lower_name.ends_with(".lzma") || lower_name.ends_with(".lzo") || lower_name.ends_with(".z");
}

std::string GuessArchiveFormatLabel(const std::string_view _path)
{
    const std::string lower_name = archive_inspection_detail::ASCIILower(utility::PathManip::Filename(_path));
    if( lower_name.ends_with(".tar.gz") || lower_name.ends_with(".tgz") )
        return "TAR · GZIP";
    if( lower_name.ends_with(".tar.bz2") || lower_name.ends_with(".tbz2") || lower_name.ends_with(".tbz") )
        return "TAR · BZIP2";
    if( lower_name.ends_with(".tar.xz") || lower_name.ends_with(".txz") )
        return "TAR · XZ";
    if( lower_name.ends_with(".tar.zst") || lower_name.ends_with(".tzst") )
        return "TAR · ZSTD";
    if( lower_name.ends_with(".tar.lz") || lower_name.ends_with(".tlz") )
        return "TAR · LZIP";
    if( lower_name.ends_with(".tar.lz4") )
        return "TAR · LZ4";
    if( lower_name.ends_with(".tar.lzma") )
        return "TAR · LZMA";
    if( lower_name.ends_with(".tar.lzo") )
        return "TAR · LZOP";
    if( lower_name.ends_with(".cpgz") )
        return "CPIO · GZIP";

    const std::string ext = archive_inspection_detail::ASCIILower(utility::PathManip::Extension(lower_name));
    if( ext == "zip" )
        return "ZIP";
    if( ext == "jar" )
        return "JAR";
    if( ext == "war" )
        return "WAR";
    if( ext == "ear" )
        return "EAR";
    if( ext == "apk" )
        return "APK";
    if( ext == "ipa" )
        return "IPA";
    if( ext == "whl" )
        return "WHL";
    if( ext == "7z" )
        return "7-Zip";
    if( ext == "rar" )
        return "RAR";
    if( ext == "tar" )
        return "TAR";
    if( ext == "iso" )
        return "ISO 9660";
    if( ext == "cab" )
        return "CAB";
    if( ext == "xar" )
        return "XAR";
    if( ext == "cpio" )
        return "CPIO";
    if( ext == "pax" )
        return "PAX";
    if( ext == "ar" || ext == "deb" )
        return ext == "deb" ? "DEB" : "AR";
    if( ext == "rpm" )
        return "RPM";
    if( ext == "lha" )
        return "LHA";
    if( ext == "mtree" )
        return "MTREE";
    if( ext == "gz" || ext == "gzip" )
        return "GZIP";
    if( ext == "bz2" || ext == "bzip2" )
        return "BZIP2";
    if( ext == "xz" )
        return "XZ";
    if( ext == "zst" )
        return "ZSTD";
    if( ext == "lz" )
        return "LZIP";
    if( ext == "lz4" )
        return "LZ4";
    if( ext == "lzma" )
        return "LZMA";
    if( ext == "lzo" )
        return "LZOP";
    if( ext == "z" )
        return "COMPRESS";
    return "ARCHIVE";
}

ArchiveInspectionResult InspectArchive(const VFSHostPtr &_host,
                                       const std::string_view _path,
                                       const ArchiveInspectionOptions &_options,
                                       const VFSCancelChecker &_cancel_checker)
{
    ArchiveInspectionResult result;
    result.format_name = GuessArchiveFormatLabel(_path);
    result.is_streaming_format = IsStreamingArchivePath(_path);

    if( _cancel_checker && _cancel_checker() ) {
        result.status = ArchiveInspectionStatus::Cancelled;
        return result;
    }

    if( !_host || _path.empty() ) {
        result.status = ArchiveInspectionStatus::Error;
        result.error_detail = "Invalid host or path";
        return result;
    }

    const std::expected<VFSStat, Error> st = _host->Stat(_path, 0, _cancel_checker);
    if( _cancel_checker && _cancel_checker() ) {
        result.status = ArchiveInspectionStatus::Cancelled;
        return result;
    }
    if( !st ) {
        result.status = ArchiveInspectionStatus::Error;
        result.error_detail = st.error().LocalizedFailureReason();
        return result;
    }

    result.compressed_size = st->size;
    result.archive_mtime = st->mtime.tv_sec;
    if( st->mode_bits.dir || st->size == 0 ) {
        result.status = ArchiveInspectionStatus::NotAnArchive;
        return result;
    }

    if( !_options.force_scan ) {
        if( !_host->IsNativeFS() && st->size > _options.remote_auto_scan_limit ) {
            result.status = ArchiveInspectionStatus::DeferredLargeArchive;
            return result;
        }
        if( result.is_streaming_format && st->size > _options.streaming_auto_scan_limit ) {
            result.status = ArchiveInspectionStatus::DeferredLargeArchive;
            return result;
        }
    }

    if( auto rar_res = archive_inspection_detail::TryInspectWithRarHelper(
            _host, _path, _options, _cancel_checker, st->size, st->mtime.tv_sec) ) {
        return *rar_res;
    }

    const std::expected<VFSFilePtr, Error> exp_file = _host->CreateFile(_path, _cancel_checker);
    if( !exp_file ) {
        if( _cancel_checker && _cancel_checker() ) {
            result.status = ArchiveInspectionStatus::Cancelled;
            return result;
        }
        result.status = ArchiveInspectionStatus::Error;
        result.error_detail = exp_file.error().LocalizedFailureReason();
        return result;
    }

    VFSFilePtr source_file = *exp_file;
    if( const auto open_rc = source_file->Open(VFSFlags::OF_Read, _cancel_checker); !open_rc ) {
        if( _cancel_checker && _cancel_checker() ) {
            result.status = ArchiveInspectionStatus::Cancelled;
            return result;
        }
        result.status = ArchiveInspectionStatus::Error;
        result.error_detail = open_rc.error().LocalizedFailureReason();
        return result;
    }
    const auto close_source = at_scope_end([&] { std::ignore = source_file->Close(); });

    VFSFilePtr inspect_file = source_file;
    VFSSeqToRandomROWrapperFilePtr seq_wrapper;
    if( !_host->IsNativeFS() && source_file->GetReadParadigm() < VFSFile::ReadParadigm::Random ) {
        seq_wrapper = std::make_shared<VFSSeqToRandomROWrapperFile>(source_file);
        const auto wrap_rc = seq_wrapper->Open(VFSFlags::OF_Read, _cancel_checker);
        if( !wrap_rc ) {
            if( _cancel_checker && _cancel_checker() ) {
                result.status = ArchiveInspectionStatus::Cancelled;
                return result;
            }
            result.status = ArchiveInspectionStatus::Error;
            result.error_detail = wrap_rc.error().LocalizedFailureReason();
            return result;
        }
        inspect_file = seq_wrapper;
    }
    const auto close_wrapper = at_scope_end([&] {
        if( seq_wrapper )
            std::ignore = seq_wrapper->Close();
    });

    return archive_inspection_detail::InspectArchiveFileImpl(
        inspect_file, _path, _options, _cancel_checker, st->size, st->mtime.tv_sec);
}

ArchiveInspectionResult InspectArchiveFile(const VFSFilePtr &_file,
                                           const std::string_view _path_hint,
                                           const ArchiveInspectionOptions &_options,
                                           const VFSCancelChecker &_cancel_checker)
{
    return archive_inspection_detail::InspectArchiveFileImpl(_file, _path_hint, _options, _cancel_checker, 0, 0);
}

} // namespace nc::vfs
