// Copyright (C) 2013-2025 Michael Kazakov. Subject to GNU General Public License version 3.
#include "SearchInFile.h"
#include <Utility/Encodings.h>
#include <VFS/FileWindow.h>
#include <algorithm>
#include <cstring>
#include <exception>
#include <string>
#include <string_view>

namespace nc::vfs {

namespace {

std::optional<std::string> ExtractPureAsciiNeedle(CFStringRef _str)
{
    if( _str == nullptr )
        return std::nullopt;
    const CFIndex len = CFStringGetLength(_str);
    if( len <= 0 )
        return std::nullopt;
    std::string out;
    out.resize(static_cast<size_t>(len));
    for( CFIndex i = 0; i < len; ++i ) {
        const UniChar ch = CFStringGetCharacterAtIndex(_str, i);
        if( ch >= 0x80 )
            return std::nullopt;
        out[static_cast<size_t>(i)] = static_cast<char>(ch);
    }
    return out;
}

size_t AvailableSequentialStart(size_t _requested, size_t _current, size_t _cache_pos, size_t _cache_size)
{
    if( _requested >= _current )
        return _requested;
    const bool contiguous_cache = _cache_size != 0 && _cache_pos <= _current && _current - _cache_pos <= _cache_size;
    return std::max(_requested, contiguous_cache ? _cache_pos : _current);
}

// A sequential reader may already have discarded the leftmost bytes before whole-phrase mode
// is enabled. Reject only a candidate whose own preceding character cannot be classified.
bool HasUnknownLeftBoundary(const uint8_t *_bytes, size_t _match_start, utility::Encoding _encoding)
{
    if( _match_start == 0 )
        return true;
    if( _encoding == utility::Encoding::ENCODING_UTF8 && _match_start < 4 )
        return std::all_of(_bytes, _bytes + _match_start, [](uint8_t _ch) { return (_ch & 0xC0) == 0x80; });
    if( utility::BytesForCodeUnit(_encoding) == 2 && _match_start == 2 ) {
        const uint8_t high_byte = _encoding == utility::Encoding::ENCODING_UTF16LE ? _bytes[1] : _bytes[0];
        return high_byte >= 0xDC && high_byte <= 0xDF;
    }
    return false;
}

// A window may end partway through the character immediately after a whole phrase.
bool HasIncompleteBoundaryCharacter(const uint8_t *_bytes, size_t _size, utility::Encoding _encoding)
{
    if( _size == 0 )
        return true;
    if( _encoding == utility::Encoding::ENCODING_UTF8 ) {
        const uint8_t first = _bytes[0];
        size_t expected = 1;
        if( first >= 0xC2 && first <= 0xDF )
            expected = 2;
        else if( first >= 0xE0 && first <= 0xEF )
            expected = 3;
        else if( first >= 0xF0 && first <= 0xF4 )
            expected = 4;
        if( expected <= _size )
            return false;
        return std::all_of(_bytes + 1, _bytes + _size, [](uint8_t _ch) { return (_ch & 0xC0) == 0x80; });
    }
    if( utility::BytesForCodeUnit(_encoding) == 2 ) {
        if( _size < 2 )
            return true;
        const uint8_t high_byte = _encoding == utility::Encoding::ENCODING_UTF16LE ? _bytes[1] : _bytes[0];
        return high_byte >= 0xD8 && high_byte <= 0xDB && _size < 4;
    }
    return false;
}

const uint8_t *FindAsciiRaw(const uint8_t *_haystack, size_t _haystack_len, std::string_view _needle, bool _case_sens)
{
    if( _needle.empty() || _haystack_len < _needle.size() )
        return nullptr;
    if( _case_sens ) {
        return static_cast<const uint8_t *>(::memmem(_haystack, _haystack_len, _needle.data(), _needle.size()));
    }

    const auto fold = [](uint8_t _c) noexcept -> uint8_t {
        return (_c >= 'A' && _c <= 'Z') ? static_cast<uint8_t>(_c - 'A' + 'a') : _c;
    };
    const size_t nlen = _needle.size();
    uint8_t folded_stack[256];
    std::string folded_heap;
    uint8_t *folded = folded_stack;
    if( nlen > sizeof(folded_stack) ) {
        folded_heap.resize(nlen);
        folded = reinterpret_cast<uint8_t *>(folded_heap.data());
    }
    for( size_t j = 0; j < nlen; ++j )
        folded[j] = fold(static_cast<uint8_t>(_needle[j]));

    const uint8_t first_lower = folded[0];
    const uint8_t first_upper =
        (first_lower >= 'a' && first_lower <= 'z') ? static_cast<uint8_t>(first_lower - 'a' + 'A') : first_lower;
    const uint8_t last_lower = folded[nlen - 1];
    const size_t search_span = _haystack_len - nlen + 1;

    // Use SIMD-accelerated libc memchr() to jump directly to candidate first-byte positions.
    size_t pos = 0;
    while( pos < search_span ) {
        const size_t rem = search_span - pos;
        const uint8_t *cand = nullptr;
        if( first_lower == first_upper ) {
            cand = static_cast<const uint8_t *>(std::memchr(_haystack + pos, first_lower, rem));
        }
        else {
            const size_t slab = std::min<size_t>(rem, 65536);
            const auto *const p_lo = static_cast<const uint8_t *>(std::memchr(_haystack + pos, first_lower, slab));
            const size_t hi_lim = p_lo != nullptr ? static_cast<size_t>(p_lo - (_haystack + pos)) : slab;
            const auto *const p_hi =
                hi_lim > 0 ? static_cast<const uint8_t *>(std::memchr(_haystack + pos, first_upper, hi_lim)) : nullptr;
            cand = p_hi != nullptr ? p_hi : p_lo;
            if( cand == nullptr ) {
                pos += slab;
                continue;
            }
        }
        if( cand == nullptr )
            return nullptr;

        const size_t idx = static_cast<size_t>(cand - _haystack);
        if( nlen == 1 )
            return cand;
        if( fold(_haystack[idx + nlen - 1]) == last_lower ) {
            bool match = true;
            for( size_t j = 1; j + 1 < nlen; ++j ) {
                if( fold(_haystack[idx + j]) != folded[j] ) {
                    match = false;
                    break;
                }
            }
            if( match )
                return cand;
        }
        pos = idx + 1;
    }
    return nullptr;
}

} // namespace

SearchInFile::SearchInFile(nc::vfs::FileWindow &_file) : m_File(_file)
{
    if( !m_File.FileOpened() )
        throw std::invalid_argument("SearchInFile: FileWindow should be opened");
    m_Position = _file.WindowPos();
    // m_DecodedBuffer and m_DecodedBufferIndx are allocated lazily on first non-ASCII / whole-phrase
    // decode so ASCII searches and unused instances avoid allocating 12 MiB for a 2 MiB window.
}

SearchInFile::~SearchInFile()
{
    if( m_RequestedTextSearch != nullptr )
        CFRelease(m_RequestedTextSearch);
    if( m_DecodedBufferString != nullptr )
        CFRelease(m_DecodedBufferString);
}

void SearchInFile::MoveCurrentPosition(uint64_t _pos)
{
    // SearchText positions the window when the encoding and whole-phrase option are known.
    m_Position = std::min<uint64_t>(_pos, m_File.FileSize());
    if( m_File.File()->GetReadParadigm() != VFSFile::ReadParadigm::Sequential )
        m_WholePhraseBytes.clear();
}

void SearchInFile::ToggleTextSearch(CFStringRef _string, utility::Encoding _encoding)
{
    if( m_RequestedTextSearch != nullptr )
        CFRelease(m_RequestedTextSearch);
    m_RequestedTextSearch = CFStringCreateCopy(nullptr, _string);
    m_TextSearchEncoding = _encoding;

    m_WorkMode = WorkMode::Text;
}

SearchInFile::Result SearchInFile::Search(const CancelChecker &_checker)
{
    if( m_WorkMode == WorkMode::Text ) {
        uint64_t offset = 0;
        uint64_t bytes_len = 0;
        Result result;
        result.response = SearchText(&offset, &bytes_len, _checker);
        if( result.response == Response::Found )
            result.location = {.offset = offset, .bytes_len = bytes_len};
        return result;
    }
    else {
        Result result;
        result.response = Response::NotFound;
        return result;
    }
}

bool SearchInFile::IsEOF() const
{
    return m_Position >= m_File.FileSize();
}

bool SearchInFile::LoadWholePhraseWindow(size_t _position, size_t _size, size_t _file_size)
{
    auto &bytes = m_WholePhraseBytes;
    if( _position < m_WholePhraseBytesPos || _position - m_WholePhraseBytesPos > bytes.size() ) {
        bytes.clear();
    }
    else {
        const size_t discard = _position - m_WholePhraseBytesPos;
        bytes.erase(bytes.begin(), bytes.begin() + static_cast<ptrdiff_t>(discard));
    }
    m_WholePhraseBytesPos = _position;
    if( bytes.size() > _size )
        bytes.resize(_size);
    bytes.reserve(_size);

    // Keep the overlap in the logical window even if the underlying FileWindow has already
    // advanced to fetch following bytes. Sequential VFS readers cannot seek backwards.
    const size_t physical_size = m_File.WindowSize();
    while( bytes.size() < _size ) {
        const size_t offset = _position + bytes.size();
        size_t active_pos = m_File.WindowPos();
        if( active_pos > _file_size - physical_size || offset < active_pos || offset - active_pos >= physical_size ) {
            const size_t end = _position + _size;
            const size_t target = std::min(offset, end > physical_size ? end - physical_size : size_t{0});
            if( !m_File.MoveWindow(std::min(target, _file_size - physical_size)) )
                return false;
            active_pos = m_File.WindowPos();
        }
        const size_t gap = offset - active_pos;
        const size_t take = std::min(_size - bytes.size(), physical_size - gap);
        const auto *const window = static_cast<const uint8_t *>(m_File.Window());
        bytes.insert(bytes.end(), window + gap, window + gap + take);
    }
    return true;
}

SearchInFile::Response SearchInFile::SearchText(uint64_t *_offset, uint64_t *_bytes_len, CancelChecker _checker)
{
    if( m_File.FileSize() == 0 )
        return Response::NotFound; // for singular case

    if( m_File.FileSize() < static_cast<size_t>(utility::BytesForCodeUnit(m_TextSearchEncoding)) )
        return Response::NotFound; // for singular case

    if( m_Position >= m_File.FileSize() )
        return Response::EndOfFile; // when finished searching

    if( m_RequestedTextSearch == nullptr || CFStringGetLength(m_RequestedTextSearch) <= 0 )
        return Response::Invalid;

    const size_t needle_unichars = static_cast<size_t>(CFStringGetLength(m_RequestedTextSearch));
    const size_t min_bytes_per_unichar = utility::BytesForCodeUnit(m_TextSearchEncoding);
    const size_t min_needle_bytes = needle_unichars * std::max<size_t>(1, min_bytes_per_unichar);
    const bool is_utf16 = utility::BytesForCodeUnit(m_TextSearchEncoding) == 2;
    const size_t max_bytes_per_unichar =
        (m_TextSearchEncoding == utility::Encoding::ENCODING_UTF8) ? size_t{4} : size_t{m_MaximumCodeUnit};
    const size_t raw_tail_overlap = needle_unichars * max_bytes_per_unichar;
    constexpr size_t kWholePhraseContextBytes = 4;
    constexpr size_t kWholePhraseExtraBytes = kWholePhraseContextBytes * 2;

    // Fast path for pure-ASCII non-whole-phrase searches in UTF-8 or single-byte encodings:
    // scans raw window bytes directly without allocating/decoding millions of UniChars per window.
    const bool can_use_raw_ascii =
        !m_SearchOptionsBits.find_whole_phrase && (m_TextSearchEncoding == utility::Encoding::ENCODING_UTF8 ||
                                                   utility::BytesForCodeUnit(m_TextSearchEncoding) == 1);
    const std::optional<std::string> ascii_needle =
        can_use_raw_ascii ? ExtractPureAsciiNeedle(m_RequestedTextSearch) : std::nullopt;

    bool reload_whole_phrase = false;
    while( true ) {
        const size_t file_size = m_File.FileSize();
        const size_t physical_window_size = m_File.WindowSize();
        if( file_size == 0 || physical_window_size == 0 || file_size < physical_window_size ||
            m_Position >= file_size || min_needle_bytes > file_size || min_needle_bytes > physical_window_size )
            break; // finished searching, needle cannot fit in window/file, or file shrank below window size

        if( _checker && _checker() )
            return Response::Canceled;

        // Reuse the already-loaded window when m_Position lies inside it (and either covers the tail
        // or still has enough runway beyond m_Position) to avoid redundant memmove/re-reads.
        const size_t decoded_overlap =
            raw_tail_overlap + (m_SearchOptionsBits.find_whole_phrase ? max_bytes_per_unichar : 0);
        const size_t effective_overlap = ascii_needle ? ascii_needle->size() - 1 : decoded_overlap;
        size_t active_win_pos = 0;
        size_t window_size = physical_window_size;
        const uint8_t *window = nullptr;

        if( m_SearchOptionsBits.find_whole_phrase ) {
            const size_t aligned_position = m_Position + (is_utf16 && ((m_Position & 1) == 1) ? 1 : 0);
            size_t anchor =
                aligned_position > kWholePhraseContextBytes ? aligned_position - kWholePhraseContextBytes : size_t{0};
            const size_t cache_pos = m_WholePhraseBytesPos;
            const size_t cache_size = m_WholePhraseBytes.size();
            if( m_File.File()->GetReadParadigm() == VFSFile::ReadParadigm::Sequential && anchor < m_File.WindowPos() ) {
                // A previous ordinary search may have advanced the stream before whole-phrase mode was enabled.
                // Keep whatever preceding bytes remain available, without requiring the maximal lookbehind.
                anchor = AvailableSequentialStart(anchor, m_File.WindowPos(), cache_pos, cache_size);
                if( anchor > m_Position )
                    return Response::IOErr; // the requested start itself was discarded
            }
            const bool can_reuse =
                !reload_whole_phrase && cache_size != 0 && cache_pos <= anchor && cache_pos <= file_size &&
                cache_size <= file_size - cache_pos && m_Position - cache_pos < cache_size &&
                (cache_pos + cache_size == file_size || cache_size - (m_Position - cache_pos) > effective_overlap);
            if( !can_reuse ) {
                // Both adjacent code points fit even when the match itself occupies a full physical window.
                const size_t logical_size = std::min(file_size - anchor, physical_window_size + kWholePhraseExtraBytes);
                if( !LoadWholePhraseWindow(anchor, logical_size, file_size) )
                    return Response::IOErr;
            }
            reload_whole_phrase = false;
            active_win_pos = m_WholePhraseBytesPos;
            window_size = m_WholePhraseBytes.size();
            window = m_WholePhraseBytes.data();
        }
        else if( m_File.WindowPos() > m_Position && m_WholePhraseBytesPos <= m_Position &&
                 m_Position - m_WholePhraseBytesPos < m_WholePhraseBytes.size() ) {
            // A whole-phrase search may have consumed lookahead on a sequential file. If the
            // option is then disabled, continue from the retained bytes rather than seeking back.
            const size_t context_start =
                m_Position > kWholePhraseContextBytes ? m_Position - kWholePhraseContextBytes : size_t{0};
            const size_t anchor = std::max(context_start, m_WholePhraseBytesPos);
            const size_t logical_size = std::min(file_size - anchor, physical_window_size + kWholePhraseExtraBytes);
            if( !LoadWholePhraseWindow(anchor, logical_size, file_size) )
                return Response::IOErr;
            active_win_pos = anchor;
            window_size = m_WholePhraseBytes.size();
            window = m_WholePhraseBytes.data();
        }
        else {
            const size_t cur_win_pos = m_File.WindowPos();
            const bool can_reuse = cur_win_pos <= file_size - window_size && m_Position >= cur_win_pos &&
                                   m_Position - cur_win_pos < window_size &&
                                   (cur_win_pos + window_size == file_size ||
                                    window_size - (m_Position - cur_win_pos) > effective_overlap);
            if( !can_reuse ) {
                const size_t window_pos = std::min<size_t>(m_Position, file_size - window_size);
                if( m_File.File()->GetReadParadigm() == VFSFile::ReadParadigm::Sequential &&
                    window_pos > cur_win_pos ) {
                    // Preserve the preceding few raw bytes before discarding them. This is only
                    // boundary context for a later option change; ASCII scans still use FileWindow directly.
                    const size_t requested =
                        window_pos > kWholePhraseContextBytes ? window_pos - kWholePhraseContextBytes : size_t{0};
                    const size_t context = AvailableSequentialStart(
                        requested, cur_win_pos, m_WholePhraseBytesPos, m_WholePhraseBytes.size());
                    if( !LoadWholePhraseWindow(context, window_pos - context, file_size) )
                        return Response::IOErr;
                }
                // Alignment is handled while decoding; do not seek backwards merely for UTF-16 alignment.
                if( !m_File.MoveWindow(window_pos) )
                    return Response::IOErr;
            }
            active_win_pos = m_File.WindowPos();
            window = static_cast<const uint8_t *>(m_File.Window());
        }

        if( m_Position < active_win_pos || m_Position - active_win_pos >= window_size )
            return Response::IOErr;
        const size_t left_window_gap = m_Position - active_win_pos;

        if( ascii_needle && ascii_needle->size() <= window_size ) {
            const auto *const slice_begin = window + left_window_gap;
            const size_t slice_len = window_size - left_window_gap;
            if( const uint8_t *const hit =
                    FindAsciiRaw(slice_begin, slice_len, *ascii_needle, m_SearchOptionsBits.case_sensitive) ) {
                const size_t rel_off = static_cast<size_t>(hit - slice_begin);
                if( _offset != nullptr )
                    *_offset = m_Position + rel_off;
                if( _bytes_len != nullptr )
                    *_bytes_len = ascii_needle->size();
                m_Position = m_Position + rel_off + ascii_needle->size();
                return Response::Found;
            }

            if( active_win_pos + window_size < file_size ) {
                const size_t raw_overlap = !ascii_needle->empty() ? ascii_needle->size() - 1 : 0;
                const size_t step = (raw_overlap < window_size) ? (window_size - raw_overlap) : size_t{1};
                const size_t next_pos = active_win_pos + step;
                m_Position = next_pos > m_Position ? next_pos : (m_Position + 1);
            }
            else {
                m_Position = file_size;
            }
            continue;
        }

        // Lazily allocate UTF-16 decode buffers only when needed.
        if( !m_DecodedBuffer ) {
            m_DecodedBuffer = std::make_unique<uint16_t[]>(physical_window_size + kWholePhraseExtraBytes);
            m_DecodedBufferIndx = std::make_unique<uint32_t[]>(physical_window_size + kWholePhraseExtraBytes);
        }

        // get UniChars from this full window so whole-phrase left/right boundary checks see context
        assert(utility::BytesForCodeUnit(m_TextSearchEncoding) <= 2); // TODO: support for UTF-32 in the future
        const bool win_odd = is_utf16 && ((active_win_pos & 1) == 1);
        const size_t decode_start = win_odd ? size_t{1} : size_t{0};
        if( decode_start >= window_size ) {
            m_Position = file_size;
            break;
        }
        if( m_DecodedBufferString != nullptr ) {
            CFRelease(m_DecodedBufferString);
            m_DecodedBufferString = nullptr;
        }
        utility::InterpretAsUnichar(m_TextSearchEncoding,
                                    window + decode_start,
                                    window_size - decode_start,
                                    m_DecodedBuffer.get(),
                                    m_DecodedBufferIndx.get(),
                                    &m_DecodedBufferSize);

        if( m_DecodedBufferSize == 0 ) {
            m_Position = file_size;
            break;
        }

        // use this UniChars to produce a regular CFString
        m_DecodedBufferString =
            CFStringCreateWithCharactersNoCopy(nullptr, m_DecodedBuffer.get(), m_DecodedBufferSize, kCFAllocatorNull);

        const size_t desired_gap = left_window_gap + ((is_utf16 && ((m_Position & 1) == 1)) ? size_t{1} : size_t{0});
        const size_t min_rel_byte = desired_gap > decode_start ? (desired_gap - decode_start) : size_t{0};
        const uint32_t *const idx_begin = m_DecodedBufferIndx.get();
        const uint32_t *const idx_end = idx_begin + m_DecodedBufferSize;
        const auto start_it = std::lower_bound(idx_begin, idx_end, static_cast<uint32_t>(min_rel_byte));

        const auto find_flags = m_SearchOptionsBits.case_sensitive ? 0 : kCFCompareCaseInsensitive;
        const CFIndex decoded_len = static_cast<CFIndex>(m_DecodedBufferSize);
        const size_t decoded_byte_limit =
            is_utf16 ? ((window_size - decode_start) & ~size_t{1}) : (window_size - decode_start);
        bool deferred_tail_match = false;
        CFIndex search_loc = static_cast<CFIndex>(start_it - idx_begin);
        while( search_loc < decoded_len ) {
            if( _checker && _checker() ) {
                m_Position =
                    std::max<size_t>(m_Position, active_win_pos + decode_start + m_DecodedBufferIndx[search_loc]);
                return Response::Canceled;
            }
            CFRange result{};
            if( !CFStringFindWithOptions(m_DecodedBufferString,
                                         m_RequestedTextSearch,
                                         CFRangeMake(search_loc, decoded_len - search_loc),
                                         find_flags,
                                         &result) ) {
                break;
            }
            assert(size_t(result.location + result.length) <= m_DecodedBufferSize); // sanity check
            // The match may end exactly at the end of the decoded window, in which case the index
            // array has no entry for its end - the byte length of the window tail has to be used
            // instead. Reading the entry unconditionally overran the buffer by one element.
            const size_t match_end = static_cast<size_t>(result.location + result.length);
            const size_t match_end_byte =
                match_end < m_DecodedBufferSize ? m_DecodedBufferIndx[match_end] : decoded_byte_limit;
            const size_t match_start_byte = m_DecodedBufferIndx[result.location];
            if( m_SearchOptionsBits.find_whole_phrase && active_win_pos + decode_start != 0 &&
                HasUnknownLeftBoundary(window + decode_start, match_start_byte, m_TextSearchEncoding) ) {
                search_loc = result.location + 1;
                continue;
            }
            if( m_SearchOptionsBits.find_whole_phrase && match_end_byte - match_start_byte > physical_window_size ) {
                // The logical window's extra bytes are boundary context, not additional needle capacity.
                search_loc = result.location + 1;
                continue;
            }
            if( m_SearchOptionsBits.find_whole_phrase && active_win_pos + window_size < file_size &&
                HasIncompleteBoundaryCharacter(window + decode_start + match_end_byte,
                                               window_size - decode_start - match_end_byte,
                                               m_TextSearchEncoding) ) {
                // Anchor the next logical window at this candidate with preceding and following context.
                // Bytes already read remain available even for a sequential-only underlying file.
                m_Position = active_win_pos + decode_start + match_start_byte;
                reload_whole_phrase = true;
                deferred_tail_match = true;
                break;
            }
            // check for whole phrase if this option is set
            if( m_SearchOptionsBits.find_whole_phrase && !IsWholePhrase(m_DecodedBufferString, result) ) {
                // Advance within the already-decoded buffer by 1 code unit so overlapping candidates
                // (e.g. "hellohello") are never skipped and we never re-decode the whole window.
                search_loc = result.location + 1;
                continue;
            }

            if( _offset != nullptr )
                *_offset = active_win_pos + decode_start + m_DecodedBufferIndx[result.location];

            if( _bytes_len != nullptr )
                *_bytes_len = match_end_byte - m_DecodedBufferIndx[result.location];
            m_Position = active_win_pos + decode_start + match_end_byte;
            return Response::Found;
        }
        if( deferred_tail_match )
            continue;

        // No match in the remaining decoded slice - advance to the next overlapping window.
        if( active_win_pos + window_size < file_size ) {
            // Keep the full potential overlap (not just half the window) so long needles are not skipped.
            // When the overlap is very large, advance by at least one byte to ensure progress.
            const size_t capped_overlap = std::min(effective_overlap, window_size - 1);
            const size_t step = (capped_overlap < window_size) ? (window_size - capped_overlap) : size_t{1};
            const size_t next_pos = active_win_pos + step;
            m_Position = next_pos > m_Position ? next_pos : (m_Position + 1);
        }
        else { // this is the end (c)
            m_Position = file_size;
        }
    }

    return Response::NotFound;
}

CFStringRef SearchInFile::TextSearchString()
{
    return m_RequestedTextSearch;
}

utility::Encoding SearchInFile::TextSearchEncoding()
{
    return m_TextSearchEncoding;
}

void SearchInFile::SetSearchOptions(Options _options)
{
    m_SearchOptions = _options;
}

SearchInFile::Options SearchInFile::SearchOptions() const
{
    return m_SearchOptions;
}

bool SearchInFile::IsWholePhrase(CFStringRef _string, CFRange _range)
{
    static const auto alphanumeric = CFCharacterSetGetPredefined(kCFCharacterSetAlphaNumeric);
    assert(_range.length > 0);
    assert(_range.location >= 0);

    if( _range.location > 0 ) {
        const auto character = CFStringGetCharacterAtIndex(_string, _range.location - 1);
        if( CFCharacterSetIsCharacterMember(alphanumeric, character) )
            return false;
    }

    if( _range.location + _range.length < CFStringGetLength(_string) ) {
        const auto character = CFStringGetCharacterAtIndex(_string, _range.location + _range.length);
        if( CFCharacterSetIsCharacterMember(alphanumeric, character) )
            return false;
    }

    return true;
}

} // namespace nc::vfs
