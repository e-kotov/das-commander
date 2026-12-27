// Copyright (C) 2019-2025 Michael Kazakov. Subject to GNU General Public License version 3.
#include "Tests.h"
#include "TextModeWorkingSet.h"
#include "HexModeProcessing.h"
#include "HexModeFrame.h"
#include "HexModeLayout.h"
#include <Utility/Encodings.h>
#include <Base/algo.h>
#include <limits>

#define PREFIX "HexModeLayout "

namespace HexModeLayoutTests {

using namespace nc::viewer;
using Catch::Approx;

static std::shared_ptr<const TextModeWorkingSet>
ProduceWorkingSet(const char *_chars, int _chars_number, long _ws_offset = 0);
static std::shared_ptr<const HexModeFrame>
ProduceFrame(const std::shared_ptr<const TextModeWorkingSet> &ws, const char *_chars, int _chars_number, int _cols = 2);

static std::unique_ptr<HexModeLayout> ProduceLayout(std::shared_ptr<const HexModeFrame> _frame);

TEST_CASE(PREFIX "Correctly performs a hit-test on columns")
{
    const auto string = std::string(10000, 'X');
    const auto ws = ProduceWorkingSet(string.data(), static_cast<int>(string.length()));
    const auto frame = ProduceFrame(ws, string.data(), static_cast<int>(string.length()));
    const auto layout = ProduceLayout(frame);
    const auto offsets = layout->CalcHorizontalOffsets();
    const auto fc = offsets.columns.front();
    const auto fs = offsets.snippet;

    CHECK(layout->ByteOffsetFromColumnHit({fc - 64., 8.}) == 0);
    CHECK(layout->ByteOffsetFromColumnHit({fc + 10., 8.}) == 0);
    CHECK(layout->ByteOffsetFromColumnHit({fc + 14., 8.}) == 0);
    CHECK(layout->ByteOffsetFromColumnHit({fc + 20., 8.}) == 1);
    CHECK(layout->ByteOffsetFromColumnHit({fc + 36., 8.}) == 1);
    CHECK(layout->ByteOffsetFromColumnHit({fc + 174., 8.}) == 7);
    CHECK(layout->ByteOffsetFromColumnHit({fc + 374., 8.}) == 15);
    CHECK(layout->ByteOffsetFromColumnHit({fc + 386., 8.}) == 16);
    CHECK(layout->ByteOffsetFromColumnHit({fc + 374., 22.}) == 31);
    CHECK(layout->ByteOffsetFromColumnHit({fc + 386., 22.}) == 32);
    CHECK(layout->CharOffsetFromSnippetHit({fs - 50., 8.}) == 0);
    CHECK(layout->CharOffsetFromSnippetHit({fs + 3., 8.}) == 0);
    CHECK(layout->CharOffsetFromSnippetHit({fs + 10., 8.}) == 1);
    CHECK(layout->CharOffsetFromSnippetHit({fs + 121., 8.}) == 15);
    CHECK(layout->CharOffsetFromSnippetHit({fs + 178., 8.}) == 16);
}

TEST_CASE(PREFIX "Correctly calculates a selection background range")
{
    const auto string = std::string(100, 'X');
    const auto ws = ProduceWorkingSet(string.data(), static_cast<int>(string.length()));
    const auto frame = ProduceFrame(ws, string.data(), static_cast<int>(string.length()));
    const auto layout = ProduceLayout(frame);
    const auto offsets = layout->CalcHorizontalOffsets();
    const auto fc = offsets.columns.front();
    const auto fs = offsets.snippet;

    {
        const auto sel = layout->CalcColumnSelectionBackground({.location = 1000, .length = 1}, 0, 0, offsets);
        CHECK(sel.first == 0.);
        CHECK(sel.second == 0.);
    }
    {
        const auto sel = layout->CalcColumnSelectionBackground({.location = 0, .length = 1}, 0, 0, offsets);
        CHECK(sel.first == Approx(fc + 0.));
        CHECK(sel.second == Approx(fc + 16.));
    }
    {
        const auto sel = layout->CalcColumnSelectionBackground({.location = 0, .length = 2}, 0, 0, offsets);
        CHECK(sel.first == Approx(fc + 0.));
        CHECK(sel.second == Approx(fc + 40.));
    }
    {
        const auto sel = layout->CalcColumnSelectionBackground({.location = 7, .length = 1}, 0, 0, offsets);
        CHECK(sel.first == Approx(fc + 164.));
        CHECK(sel.second == Approx(fc + 181.));
    }
    {
        const auto sel = layout->CalcColumnSelectionBackground({.location = 0, .length = 8}, 0, 0, offsets);
        CHECK(sel.first == Approx(fc + 0.));
        CHECK(sel.second == Approx(fc + 181.));
    }
    {
        const auto sel = layout->CalcSnippetSelectionBackground({.location = 1000, .length = 1}, 0, offsets);
        CHECK(sel.first == 0.);
        CHECK(sel.second == 0.);
    }
    {
        const auto sel = layout->CalcSnippetSelectionBackground({.location = 0, .length = 1}, 0, offsets);
        CHECK(sel.first == Approx(fs + 0.));
        CHECK(sel.second == Approx(fs + 8.));
    }
    {
        const auto sel = layout->CalcSnippetSelectionBackground({.location = 0, .length = 2}, 0, offsets);
        CHECK(sel.first == Approx(fs + 0.));
        CHECK(sel.second == Approx(fs + 16.));
    }
    {
        const auto sel = layout->CalcSnippetSelectionBackground({.location = 0, .length = 1000}, 0, offsets);
        CHECK(sel.first == Approx(fs + 0.));
        CHECK(sel.second == Approx(fs + 126.));
    }
    {
        const auto sel = layout->CalcSnippetSelectionBackground({.location = 1, .length = 1000}, 0, offsets);
        CHECK(sel.first == Approx(fs + 7.));
        CHECK(sel.second == Approx(fs + 126.));
    }
    {
        const auto sel = layout->CalcSnippetSelectionBackground({.location = 1, .length = 3}, 0, offsets);
        CHECK(sel.first == Approx(fs + 7.));
        CHECK(sel.second == Approx(fs + 32.));
    }
}

TEST_CASE(PREFIX "Adaptive columns, header height, and horizontal scroll")
{
    const auto font = CTFontCreateWithName(CFSTR("Menlo-Regular"), 13., nullptr);
    const auto release_font = at_scope_end([&] { CFRelease(font); });
    const nc::utility::FontGeometryInfo fi{font};
    const HexModeLayout::Gaps gaps{
        .left_inset = 8., .address_columns_gap = 24., .between_columns_gap = 14., .columns_snippet_gap = 24.};
    CHECK(HexModeLayout::ChooseColumnsForWidth(420., fi, 8, 8, gaps) == 1);
    CHECK(HexModeLayout::ChooseColumnsForWidth(760., fi, 8, 8, gaps) == 2);
    CHECK(HexModeLayout::ChooseColumnsForWidth(1400., fi, 8, 8, gaps) == 4);

    const auto string = std::string(128, 'A');
    const auto ws = ProduceWorkingSet(string.data(), static_cast<int>(string.length()));
    const auto frame = ProduceFrame(ws, string.data(), static_cast<int>(string.length()));
    const auto layout = ProduceLayout(frame);
    const double lh = fi.LineHeight();

    layout->SetHeaderHeight(24.);
    CHECK(layout->RowsInView() == static_cast<int>(std::floor((1000. - 26.) / lh)));
    CHECK(layout->RowIndexFromYCoordinate(10.) == -1);
    CHECK(layout->RowIndexFromYCoordinate(25.) == -1);
    CHECK(layout->RowIndexFromYCoordinate(26. + lh - 0.5) == 0);
    CHECK(layout->RowIndexFromYCoordinate(26. + lh + 0.5) == 1);

    const auto unshifted = layout->CalcHorizontalOffsets();
    const double content_w = layout->ContentWidth();
    layout->SetViewSize(CGSizeMake(300., 500.));
    REQUIRE(content_w > 300.);
    const auto hpos_start = layout->CalcHorizontalScrollerPosition();
    CHECK(hpos_start.proportion == Approx(300. / content_w));
    CHECK(hpos_start.position == Approx(0.));

    layout->SetHorizontalOffset(50.);
    const auto shifted = layout->CalcHorizontalOffsets();
    CHECK(shifted.address == Approx(unshifted.address - 50.));
    CHECK(shifted.columns.front() == Approx(unshifted.columns.front() - 50.));
    CHECK(shifted.snippet == Approx(unshifted.snippet - 50.));

    // Clamps when growing view width
    layout->SetHorizontalOffset(99999.);
    CHECK(layout->HorizontalOffset() == Approx(layout->MaxHorizontalOffset()));
    layout->SetViewSize(CGSizeMake(2000., 500.));
    CHECK(layout->HorizontalOffset() == Approx(0.));
    CHECK(layout->CalcHorizontalScrollerPosition().proportion == Approx(1.));
}

TEST_CASE(PREFIX "HitTestByte maps hex columns, snippet, and multi-byte UTF-8")
{
    const auto string = std::string{reinterpret_cast<const char *>(u8"HiПр")}; // 2 + 4 = 6 bytes, 4 chars
    const auto ws = ProduceWorkingSet(string.data(), static_cast<int>(string.length()));
    const auto frame = ProduceFrame(ws, string.data(), static_cast<int>(string.length()));
    const auto layout = ProduceLayout(frame);
    layout->SetHeaderHeight(20.);
    const auto offsets = layout->CalcHorizontalOffsets();
    const double symb_w = frame->FontInfo().PreciseMonospaceWidth();
    const double y_row0 = 25.;

    // Header & address column return nullopt
    CHECK_FALSE(layout->HitTestByte({.x = offsets.columns.front() + 2., .y = 5.}));
    CHECK_FALSE(layout->HitTestByte({.x = offsets.address + 2., .y = y_row0}));

    // First hex byte ('H')
    const auto h0 = layout->HitTestByte({.x = offsets.columns.front() + 1., .y = y_row0});
    REQUIRE(h0.has_value());
    CHECK(h0->local_byte_index == 0);
    CHECK(h0->local_char_index == 0);
    CHECK(h0->row_index == 0);
    CHECK_FALSE(h0->in_snippet);

    // Second byte of UTF-8 'П' (byte index 3 -> maps back to char index 2)
    const auto h3 = layout->HitTestByte({.x = offsets.columns.front() + (3 * symb_w * 3.) + 1., .y = y_row0});
    REQUIRE(h3.has_value());
    CHECK(h3->local_byte_index == 3);
    CHECK(h3->local_char_index == 2);
    CHECK_FALSE(h3->in_snippet);

    // Snippet hit on 'П' (char index 2 -> byte index 2)
    const auto s2 = layout->HitTestByte({.x = offsets.snippet + (2.2 * symb_w), .y = y_row0});
    REQUIRE(s2.has_value());
    CHECK(s2->in_snippet);
    CHECK(s2->local_char_index == 2);
    CHECK(s2->local_byte_index == 2);

    // Beyond row content returns nullopt
    CHECK_FALSE(layout->HitTestByte({.x = offsets.columns.front() + (7 * symb_w * 3.), .y = y_row0}));
    CHECK_FALSE(layout->HitTestByte({.x = offsets.snippet + 200., .y = y_row0}));
}

TEST_CASE(PREFIX "Continuation-only row has raw bytes and no snippet")
{
    const std::string bytes = "1234567\xC3\xA9";
    const auto ws = ProduceWorkingSet(bytes.data(), static_cast<int>(bytes.size()));
    const auto frame = ProduceFrame(ws, bytes.data(), static_cast<int>(bytes.size()), 1);
    REQUIRE(frame->NumberOfRows() == 2);
    CHECK(frame->RowAtIndex(0).CharsNum() == 8);
    const auto &last = frame->RowAtIndex(1);
    CHECK(CFEqual(last.ColumnString(0), CFSTR("A9")));
    CHECK(CFStringGetLength(last.SnippetString()) == 0);
    CHECK(last.BytesStart() == 8);
    CHECK(last.BytesEnd() == 9);

    const auto layout = ProduceLayout(frame);
    layout->SetHeaderHeight(24.);
    const auto offsets = layout->CalcHorizontalOffsets();
    const double x = offsets.columns.front() + 1.;
    const double boundary = 26. + frame->FontInfo().LineHeight();
    const auto above = layout->HitTestByte({.x = x, .y = boundary - 0.5});
    const auto below = layout->HitTestByte({.x = x, .y = boundary + 0.5});
    REQUIRE(above);
    REQUIRE(below);
    CHECK(above->local_byte_index == 0);
    CHECK(below->local_byte_index == 8);
    CHECK(below->local_char_index == 7);
    CHECK_FALSE(layout->HitTestByte({offsets.snippet + 1., boundary + 0.5}));
    CHECK(layout->CharOffsetFromSnippetHit({offsets.snippet + 1., boundary + 0.5}) == 8);
}

TEST_CASE(PREFIX "Vertical thumb endpoints use unobscured complete rows")
{
    const std::string bytes(97, 'X'); // 32 B rows, one byte on the final row
    const auto ws = ProduceWorkingSet(bytes.data(), 97);
    const auto frame = ProduceFrame(ws, bytes.data(), 97, 4);
    const auto layout = ProduceLayout(frame);
    const double lh = frame->FontInfo().LineHeight();
    const double height = 26. + (2. * lh) + 15.5;
    layout->SetHeaderHeight(24.);
    layout->SetViewSize({.width = 420., .height = height});
    CHECK(layout->HasHorizontalScroller());
    CHECK(layout->HasVerticalScroller());
    CHECK(layout->RowsInView() == 2);
    CHECK(layout->CalcGlobalOffsetForScrollerPosition({.position = 0.}) == 0);
    const auto bottom = layout->CalcGlobalOffsetForScrollerPosition({.position = 1.});
    CHECK(bottom == 64);
    const auto top_row = layout->FindRowToScrollWithGlobalOffset(bottom);
    REQUIRE(top_row);
    layout->SetOffset({.row = *top_row});
    CHECK(layout->CalcScrollerPosition().position == 1.);
    const double x = layout->CalcHorizontalOffsets().columns.front() + 1.;
    const auto final_byte = layout->HitTestByte({.x = x, .y = 26. + lh + 0.5});
    REQUIRE(final_byte);
    CHECK(final_byte->local_byte_index == 96);
    CHECK_FALSE(layout->HitTestByte({x, height - 1.}));

    // Both scrollers come and go without retaining a circular dependency after resize.
    const double content_w = layout->ContentWidth();
    layout->SetHorizontalOffset(42.);
    layout->SetViewSize({.width = content_w + 1., .height = height});
    CHECK(layout->HasVerticalScroller());
    CHECK(layout->HasHorizontalScroller()); // vertical strip alone makes the content too wide
    layout->SetViewSize({.width = content_w + 1., .height = 26. + (4. * lh) + 0.5});
    layout->ClampVerticalOffset();
    CHECK_FALSE(layout->HasVerticalScroller());
    CHECK_FALSE(layout->HasHorizontalScroller());
    CHECK(layout->HorizontalOffset() == 0.);
    CHECK(layout->CalcGlobalOffset() == 0);
}

TEST_CASE(PREFIX "Vertical thumb ignores partial-window row alignment at file endpoints")
{
    const std::string bytes(33, 'X');
    auto frame = ProduceFrame(ProduceWorkingSet(bytes.data(), 33, 64), bytes.data(), 33, 4);
    const auto layout = ProduceLayout(frame);
    layout->SetFileSize(97);
    CHECK(layout->CalcGlobalOffsetForScrollerPosition({.position = 1.}) == 64);
    CHECK(layout->CalcScrollerPosition().position == 1.);
    CHECK(layout->CalcGlobalOffsetForScrollerPosition({.position = 0.}) == 0);

    // An unaligned beginning of a read window is the real top offset on that row.
    frame = ProduceFrame(ProduceWorkingSet(bytes.data(), 33, 11), bytes.data(), 33, 4);
    layout->SetFrame(frame);
    CHECK(layout->CalcGlobalOffset() == 11);
    CHECK(layout->CalcScrollerPosition().position == Approx(11. / 64.));

    const int64_t large_file_size = (int64_t{1} << 40) + 7;
    const auto eof_window_start = large_file_size - 33;
    layout->SetFileSize(large_file_size);
    layout->SetFrame(ProduceFrame(ProduceWorkingSet(bytes.data(), 33, eof_window_start), bytes.data(), 33, 4));
    CHECK(layout->CalcGlobalOffsetForScrollerPosition({.position = 1.}) == eof_window_start);
    CHECK(layout->CalcScrollerPosition().position == 1.);
}

TEST_CASE(PREFIX "A read window shorter than a row can seek near the largest byte offsets")
{
    const std::string bytes(16, 'X');
    const int64_t file_size = std::numeric_limits<int64_t>::max();
    // Offset 23 in an aligned row: a 16-byte read at the aligned start misses it.
    const int64_t requested = file_size - 72;
    auto frame = ProduceFrame(ProduceWorkingSet(bytes.data(), 16, requested - 23), bytes.data(), 16, 4);
    const auto layout = ProduceLayout(frame);
    layout->SetFileSize(file_size);
    CHECK_FALSE(layout->FindRowToScrollWithGlobalOffset(requested));
    const auto start = layout->WindowPositionForGlobalOffset(requested);
    CHECK(start == requested);
    frame = ProduceFrame(ProduceWorkingSet(bytes.data(), 16, start), bytes.data(), 16, 4);
    layout->SetFrame(frame);
    const auto row = layout->FindRowToScrollWithGlobalOffset(requested);
    REQUIRE(row);
    layout->SetOffset({.row = *row});
    CHECK(layout->CalcGlobalOffset() == requested);
    CHECK(layout->WindowPositionForGlobalOffset(file_size) == file_size - 16);
}

TEST_CASE(PREFIX "Drag boundaries include the clipped rows visible with a smooth offset")
{
    const std::string bytes(128, 'X');
    const auto frame = ProduceFrame(ProduceWorkingSet(bytes.data(), 128, 11), bytes.data(), 128, 4);
    const auto layout = ProduceLayout(frame);
    const double lh = frame->FontInfo().LineHeight();
    layout->SetFileSize(512);
    layout->SetHeaderHeight(24.);
    layout->SetViewSize({.width = 1400., .height = 26. + (2. * lh)});
    layout->SetOffset({.row = 1, .smooth = 3.});
    const auto [first, end] = layout->VisibleRows();
    CHECK(first == 1);
    CHECK(end == 4);
    const auto offsets = layout->CalcHorizontalOffsets();
    CHECK(layout->ByteOffsetFromColumnHit({offsets.columns.front() + 40., 22.}) == 21);
    CHECK(layout->CharOffsetFromSnippetHit({offsets.snippet + 40., 22.}) == 21);
    CHECK(layout->ByteOffsetFromColumnHit({offsets.columns.front(), 27. + (2. * lh)}) == 117);
    CHECK(layout->CharOffsetFromSnippetHit({offsets.snippet, 27. + (2. * lh)}) == 117);
}

static std::shared_ptr<const TextModeWorkingSet>
ProduceWorkingSet(const char *_chars, const int _chars_number, long _ws_offset)
{
    const auto utf16_chars = std::make_unique<unsigned short[]>(_chars_number);
    const auto utf16_chars_offsets = std::make_unique<unsigned[]>(_chars_number);
    size_t utf16_length = 0;
    nc::utility::InterpretAsUnichar(nc::utility::Encoding::ENCODING_UTF8,
                                    reinterpret_cast<const unsigned char *>(_chars),
                                    _chars_number,
                                    utf16_chars.get(),
                                    utf16_chars_offsets.get(),
                                    &utf16_length);
    auto source = TextModeWorkingSet::Source{};
    source.unprocessed_characters = reinterpret_cast<const char16_t *>(utf16_chars.get());
    source.mapping_to_byte_offsets = reinterpret_cast<const int *>(utf16_chars_offsets.get());
    source.characters_number = static_cast<int>(utf16_length);
    source.bytes_offset = _ws_offset;
    source.bytes_length = static_cast<int>(_chars_number);
    return std::make_shared<TextModeWorkingSet>(source);
}

static std::shared_ptr<const HexModeFrame> ProduceFrame(const std::shared_ptr<const TextModeWorkingSet> &ws,
                                                        const char *_chars,
                                                        const int _chars_number,
                                                        int _cols)
{
    const auto font = CTFontCreateWithName(CFSTR("Menlo-Regular"), 13., nullptr);
    const auto release_font = at_scope_end([&] { CFRelease(font); });
    HexModeFrame::Source source;
    source.working_set = ws;
    source.raw_bytes_begin = reinterpret_cast<const std::byte *>(_chars);
    source.raw_bytes_end = reinterpret_cast<const std::byte *>(_chars) + _chars_number;
    source.font = font;
    source.font_info = nc::utility::FontGeometryInfo{font};
    source.foreground_color = CGColorGetConstantColor(kCGColorBlack);
    source.digits_in_address = 10;
    source.bytes_per_column = 8;
    source.number_of_columns = _cols;
    return std::make_shared<HexModeFrame>(source);
}

static std::unique_ptr<HexModeLayout> ProduceLayout(std::shared_ptr<const HexModeFrame> _frame)
{
    HexModeLayout::Source source;
    source.frame = _frame;
    source.view_size = CGSizeMake(1000., 1000.);
    source.file_size = _frame->WorkingSet().BytesLength();
    return std::make_unique<HexModeLayout>(source);
}

} // namespace HexModeLayoutTests

#undef PREFIX
