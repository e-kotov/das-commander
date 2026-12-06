// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "Tests.h"
#include <Viewer/UltraViewer.h>

namespace ViewerUltraViewerTests {
using namespace nc::viewer;
using namespace nc::viewer::ultra;
using namespace std::chrono_literals;
using Clock = KeptPreviews::Clock;
using Ids = std::vector<uint64_t>;

constexpr uint64_t MB = 1024ull * 1024;
constexpr uint64_t GB = 1024 * MB;

static FileIdentity File(std::string _path, int64_t _modified = 1, uint64_t _size = 10)
{
    return {.path = std::move(_path), .modified_ns = _modified, .size = _size};
}

TEST_CASE("Only slow kinds of previews are kept and preloaded")
{
    CHECK(PreviewKindFor("/a/report.docx", 10'000) == PreviewKind::Office);
    CHECK(PreviewKindFor("/a/REPORT.DOCX", 10'000) == PreviewKind::Office);
    CHECK(PreviewKindFor("/a/sheet.xlsx", 10'000) == PreviewKind::Office);
    CHECK(PreviewKindFor("/a/slides.pptx", 10'000) == PreviewKind::Office);
    CHECK(PreviewKindFor("/a/old.doc", 10'000) == PreviewKind::Office);
    // Books are slow whatever their size.
    CHECK(PreviewKindFor("/a/book.epub", 500'000) == PreviewKind::Book);
    CHECK(PreviewKindFor("/a/Book.EPUB", 1) == PreviewKind::Book);
    CHECK(PreviewKindFor("/a/paper.pdf", 20 * MB) == PreviewKind::LargePDF);
    CHECK(PreviewKindFor("/a/paper.pdf", (20 * MB) - 1) == PreviewKind::Fast);
    CHECK(PreviewKindFor("/a/photo.png", 200 * MB) == PreviewKind::Fast);
    CHECK(PreviewKindFor("/a/movie.mp4", 2 * GB) == PreviewKind::Fast);
    CHECK(PreviewKindFor("/a/notes.md", 10) == PreviewKind::Fast);
    CHECK(PreviewKindFor("/a.epub/file", 10) == PreviewKind::Fast);
    CHECK(PreviewKindFor("/a/epub", 10) == PreviewKind::Fast);
}

TEST_CASE("The number of kept previews follows the Mac's memory unless set")
{
    CHECK(DefaultKeptPreviews(8 * GB) == 5);
    CHECK(DefaultKeptPreviews(16 * GB) == 10);
    CHECK(DefaultKeptPreviews(24 * GB) == 20);
    CHECK(DefaultKeptPreviews(32 * GB) == 20);
    CHECK(DefaultKeptPreviews(128 * GB) == 20);
    CHECK(EffectiveKeptPreviews(-1, 16 * GB) == 10);
    CHECK(EffectiveKeptPreviews(0, 16 * GB) == 0);
    CHECK(EffectiveKeptPreviews(3, 16 * GB) == 3);
    CHECK(EffectiveKeptPreviews(50, 8 * GB) == 50);
    CHECK(EffectiveKeptPreviews(500, 8 * GB) == MaxKeptPreviews);
}

TEST_CASE("Low Power Mode stops UltraViewer unless allowed")
{
    CHECK(AllowedInPowerState(false, false));
    CHECK(AllowedInPowerState(false, true));
    CHECK(!AllowedInPowerState(true, false));
    CHECK(AllowedInPowerState(true, true));
}

TEST_CASE("A preview is preloaded only when it can help")
{
    const PreloadCheck ok{.enabled = true,
                          .low_power = false,
                          .allowed_in_low_power = false,
                          .native_host = true,
                          .user_initiated = true,
                          .already_kept = false,
                          .can_keep = true,
                          .kind = PreviewKind::Office,
                          .mode = ViewMode::Preview,
                          .since_last_book_load = {}};
    CHECK(ShouldPreload(ok));

    auto off = ok;
    off.enabled = false;
    CHECK(!ShouldPreload(off));

    auto low_power = ok;
    low_power.low_power = true;
    CHECK(!ShouldPreload(low_power));
    low_power.allowed_in_low_power = true;
    CHECK(ShouldPreload(low_power));

    auto remote = ok;
    remote.native_host = false;
    CHECK(!ShouldPreload(remote));

    // The cursor placed by launching the app or opening a folder.
    auto automatic = ok;
    automatic.user_initiated = false;
    CHECK(!ShouldPreload(automatic));

    auto kept = ok;
    kept.already_kept = true;
    CHECK(!ShouldPreload(kept));

    // A preload that can't be kept would be wasted.
    auto no_room = ok;
    no_room.can_keep = false;
    CHECK(!ShouldPreload(no_room));

    auto fast = ok;
    fast.kind = PreviewKind::Fast;
    CHECK(!ShouldPreload(fast));

    // A file set to open as Text or Hex never needs Quick Look.
    auto text = ok;
    text.mode = ViewMode::Text;
    CHECK(!ShouldPreload(text));
    auto undecided = ok;
    undecided.mode = std::nullopt;
    CHECK(!ShouldPreload(undecided));
}

TEST_CASE("Background book loads are spaced out, other kinds are not")
{
    PreloadCheck book{.enabled = true,
                      .native_host = true,
                      .user_initiated = true,
                      .can_keep = true,
                      .kind = PreviewKind::Book,
                      .mode = ViewMode::Preview};
    CHECK(ShouldPreload(book));
    book.since_last_book_load = BookLoadSpacing - 1ms;
    CHECK(!ShouldPreload(book));
    book.since_last_book_load = BookLoadSpacing;
    CHECK(ShouldPreload(book));

    auto office = book;
    office.kind = PreviewKind::Office;
    office.since_last_book_load = 1s;
    CHECK(ShouldPreload(office));
}

TEST_CASE("Kept previews: the least recently used goes first")
{
    KeptPreviews kept;
    const auto t = Clock::now();
    CHECK(kept.Keep(File("/a"), 1, t, 2) == Ids{});
    CHECK(kept.Keep(File("/b"), 2, t + 1s, 2) == Ids{});
    CHECK(kept.Keep(File("/c"), 3, t + 2s, 2) == Ids{1});
    CHECK(kept.Size() == 2);
    CHECK(!kept.Contains("/a"));
    CHECK(kept.Contains("/b"));

    // Showing a kept preview takes it out; keeping it again makes it the most recent.
    CHECK(kept.Take(File("/b")).match == 2);
    CHECK(!kept.Contains("/b"));
    CHECK(kept.Keep(File("/b"), 2, t + 3s, 2) == Ids{});
    CHECK(kept.Keep(File("/d"), 4, t + 4s, 2) == Ids{3});
    CHECK(kept.Contains("/b"));
    CHECK(kept.Contains("/d"));
}

TEST_CASE("Kept previews: a capacity of zero keeps nothing")
{
    KeptPreviews kept;
    CHECK(kept.Keep(File("/a"), 7, Clock::now(), 0) == Ids{7});
    CHECK(kept.Size() == 0);
}

TEST_CASE("Kept previews: a changed file is never shown from an old preview")
{
    KeptPreviews kept;
    const auto t = Clock::now();
    kept.Keep(File("/a", 100, 10), 1, t, 5);
    const auto modified = kept.Take(File("/a", 200, 10));
    CHECK(!modified.match);
    CHECK(modified.stale == 1);
    CHECK(!kept.Contains("/a"));

    kept.Keep(File("/a", 100, 10), 2, t, 5);
    const auto resized = kept.Take(File("/a", 100, 11));
    CHECK(!resized.match);
    CHECK(resized.stale == 2);

    const auto missing = kept.Take(File("/nothing"));
    CHECK(!missing.match);
    CHECK(!missing.stale);
}

TEST_CASE("Kept previews: a second preview of the same file replaces the first")
{
    KeptPreviews kept;
    const auto t = Clock::now();
    kept.Keep(File("/a"), 1, t, 5);
    CHECK(kept.Keep(File("/a"), 2, t + 1s, 5) == Ids{1});
    CHECK(kept.Size() == 1);
    CHECK(kept.Take(File("/a")).match == 2);
    // Keeping the same preview again only refreshes it.
    kept.Keep(File("/a"), 2, t, 5);
    CHECK(kept.Keep(File("/a"), 2, t + 1s, 5) == Ids{});
}

TEST_CASE("Kept previews: unused ones expire, and folders and everything can be dropped")
{
    KeptPreviews kept;
    const auto t = Clock::now();
    kept.Keep(File("/Volumes/Stick/a.epub"), 1, t, 10);
    kept.Keep(File("/Volumes/Stick2/b.epub"), 2, t + 2min, 10);
    kept.Keep(File("/Users/me/c.docx"), 3, t + 4min, 10);
    CHECK(kept.Expire(t + KeptPreviewIdleLimit, KeptPreviewIdleLimit) == Ids{1});
    CHECK(kept.Size() == 2);
    // A sibling folder that shares the name's beginning is not inside.
    CHECK(kept.RemoveUnder("/Volumes/Stick") == Ids{});
    CHECK(kept.RemoveUnder("/Volumes/Stick2/") == Ids{2});
    CHECK(kept.Trim(0) == Ids{3});
    kept.Keep(File("/x"), 4, t, 10);
    kept.Keep(File("/y"), 5, t, 10);
    CHECK(kept.Clear() == Ids{4, 5});
    CHECK(kept.Size() == 0);
}

} // namespace ViewerUltraViewerTests
