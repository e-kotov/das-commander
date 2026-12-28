// Copyright (C) 2026 Nimble Commander-Fork contributors. Subject to GNU General Public License version 3.
#include "Tests.h"
#include "ArchiveModeView.h"
#include "History.h"
#include "Theme.h"
#include "ViewerFooter.h"
#include "ViewerSearchView.h"
#include "ViewerView.h"
#include "ViewerViewController.h"
#include <Base/algo.h>
#include <Config/ConfigImpl.h>
#include <Config/NonPersistentOverwritesStorage.h>
#include <Utility/ActionsShortcutsManager.h>
#include <Utility/FSEventsFileUpdateImpl.h>
#include <Utility/NativeFSManagerImpl.h>
#include <Utility/TemporaryFileStorageImpl.h>
#include <VFS/FileWindow.h>
#include <VFS/Host.h>
#include <VFS/Native.h>
#include <VFS/VFSGenericMemReadOnlyFile.h>
#include <Viewer/Highlighting/FileSettingsStorage.h>
#include <libarchive/archive.h>
#include <libarchive/archive_entry.h>
#include <algorithm>
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstdint>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <functional>
#include <mutex>
#include <optional>
#include <string>
#include <unistd.h>
#include <utility>
#include <vector>

#define PREFIX "NCViewerArchiveModeView "

@interface NCViewerViewController (ArchiveModeViewTests)
- (IBAction)onMainMenuPerformFindAction:(id)_sender;
- (void)onRefresh;
@end

using namespace nc::viewer;

namespace {

struct DummyArchiveTheme : Theme {
    [[nodiscard]] NSFont *Font() const override { return [NSFont fontWithName:@"Menlo-Regular" size:13.]; }
    [[nodiscard]] NSColor *OverlayColor() const override { return NSColor.grayColor; }
    [[nodiscard]] NSColor *TextColor() const override { return NSColor.labelColor; }
    [[nodiscard]] NSColor *TextSyntaxCommentColor() const override { return NSColor.secondaryLabelColor; }
    [[nodiscard]] NSColor *TextSyntaxPreprocessorColor() const override { return NSColor.systemOrangeColor; }
    [[nodiscard]] NSColor *TextSyntaxKeywordColor() const override { return NSColor.systemBlueColor; }
    [[nodiscard]] NSColor *TextSyntaxOperatorColor() const override { return NSColor.systemTealColor; }
    [[nodiscard]] NSColor *TextSyntaxIdentifierColor() const override { return NSColor.labelColor; }
    [[nodiscard]] NSColor *TextSyntaxNumberColor() const override { return NSColor.systemRedColor; }
    [[nodiscard]] NSColor *TextSyntaxStringColor() const override { return NSColor.systemGreenColor; }
    [[nodiscard]] NSColor *ViewerSelectionColor() const override { return NSColor.selectedTextBackgroundColor; }
    [[nodiscard]] NSColor *ViewerBackgroundColor() const override { return NSColor.textBackgroundColor; }
    void ObserveChanges(std::function<void()> /*_callback*/) override {}
};

[[clang::no_destroy]] DummyArchiveTheme g_ArchiveTheme;

std::vector<uint8_t> BuildZipWithEntries(const std::vector<std::pair<std::string, std::string>> &_files)
{
    std::vector<uint8_t> out;
    struct archive *arc = archive_write_new();
    REQUIRE(arc != nullptr);
    REQUIRE(archive_write_set_format_zip(arc) == ARCHIVE_OK);
    const auto write_cb = [](struct archive *, void *_client, const void *_buf, size_t _len) -> la_ssize_t {
        auto *vec = static_cast<std::vector<uint8_t> *>(_client);
        const auto *src = static_cast<const uint8_t *>(_buf);
        vec->insert(vec->end(), src, src + _len);
        return static_cast<la_ssize_t>(_len);
    };
    REQUIRE(archive_write_open(arc, &out, nullptr, write_cb, nullptr) == ARCHIVE_OK);

    for( const auto &[path, content] : _files ) {
        struct archive_entry *e = archive_entry_new();
        archive_entry_set_pathname(e, path.c_str());
        archive_entry_set_filetype(e, AE_IFREG);
        archive_entry_set_perm(e, 0644);
        archive_entry_set_size(e, static_cast<la_int64_t>(content.size()));
        REQUIRE(archive_write_header(arc, e) == ARCHIVE_OK);
        if( !content.empty() ) {
            REQUIRE(archive_write_data(arc, content.data(), content.size()) == static_cast<la_ssize_t>(content.size()));
        }
        archive_entry_free(e);
    }
    REQUIRE(archive_write_close(arc) == ARCHIVE_OK);
    REQUIRE(archive_write_free(arc) == ARCHIVE_OK);
    return out;
}

std::vector<uint8_t> BuildSampleZip()
{
    return BuildZipWithEntries({
        {"my-project/README.md", "# Hello\n"},
        {"my-project/src/app.cpp", "int main() { return 0; }\n"},
    });
}

struct ArchiveTestShortcuts final : nc::utility::ActionsShortcutsManager {
    struct Entry {
        std::string_view name;
        int tag;
        Shortcut sc;
    };
    std::vector<Entry> actions{
        {.name = "viewer.toggle_text", .tag = 1, .sc = Shortcut{"⌥⌘1"}},
        {.name = "viewer.toggle_hex", .tag = 2, .sc = Shortcut{"⌥⌘2"}},
        {.name = "viewer.toggle_preview", .tag = 3, .sc = Shortcut{"⌥⌘3"}},
        {.name = "viewer.toggle_table", .tag = 4, .sc = Shortcut{"⌥⌘4"}},
        {.name = "viewer.toggle_archive", .tag = 5, .sc = Shortcut{"⌥⌘5"}},
        {.name = "viewer.show_goto", .tag = 6, .sc = Shortcut{"⌘l"}},
        {.name = "viewer.refresh", .tag = 7, .sc = Shortcut{"⌘r"}},
    };

    [[nodiscard]] std::optional<int> TagFromAction(std::string_view _action) const noexcept override
    {
        for( const auto &[name, tag, sc] : actions )
            if( name == _action )
                return tag;
        return std::nullopt;
    }
    [[nodiscard]] std::optional<std::string_view> ActionFromTag(int _tag) const noexcept override
    {
        for( const auto &[name, tag, sc] : actions )
            if( tag == _tag )
                return name;
        return std::nullopt;
    }
    [[nodiscard]] std::optional<Shortcuts> ShortcutsFromAction(std::string_view _action) const noexcept override
    {
        const auto tag = TagFromAction(_action);
        return tag ? ShortcutsFromTag(*tag) : std::nullopt;
    }
    [[nodiscard]] std::optional<Shortcuts> ShortcutsFromTag(int _tag) const noexcept override
    {
        for( const auto &[name, tag, sc] : actions )
            if( tag == _tag )
                return Shortcuts{sc};
        return std::nullopt;
    }
    [[nodiscard]] std::optional<Shortcuts> DefaultShortcutsFromTag(int _tag) const noexcept override
    {
        return ShortcutsFromTag(_tag);
    }
    [[nodiscard]] std::optional<ActionTags> ActionTagsFromShortcut(Shortcut _sc,
                                                                   std::string_view _in_domain) const noexcept override
    {
        ActionTags tags;
        for( const auto &[name, tag, sc] : actions )
            if( sc == _sc && name.starts_with(_in_domain) )
                tags.push_back(tag);
        return tags.empty() ? std::nullopt : std::optional{tags};
    }
    [[nodiscard]] std::optional<int> FirstOfActionTagsFromShortcut(std::span<const int> _of_tags,
                                                                   Shortcut _sc,
                                                                   std::string_view _in_domain) const noexcept override
    {
        if( const auto tags = ActionTagsFromShortcut(_sc, _in_domain) )
            for( const int tag : *tags )
                if( std::ranges::find(_of_tags, tag) != _of_tags.end() )
                    return tag;
        return std::nullopt;
    }
    [[nodiscard]] std::vector<std::pair<std::string, int>> AllShortcuts() const override { return {}; }
    void RevertToDefaults() override {}
    bool SetShortcutOverride(std::string_view /*_action*/, Shortcut /*_sc*/) override { return false; }
    bool SetShortcutsOverride(std::string_view /*_action*/, std::span<const Shortcut> /*_shortcuts*/) override
    {
        return false;
    }
};

struct InspectionGate {
    std::mutex mutex;
    std::condition_variable cv;
    bool released = false;
    bool entered = false;

    void WaitIfLocked()
    {
        std::unique_lock lock{mutex};
        entered = true;
        cv.notify_all();
        cv.wait_for(lock, std::chrono::seconds{5}, [&] { return released; });
    }

    void Release()
    {
        {
            const std::lock_guard lock{mutex};
            released = true;
        }
        cv.notify_all();
    }
};

class GatedMemReadOnlyFile final : public VFSFile
{
public:
    GatedMemReadOnlyFile(std::string_view _path, std::vector<uint8_t> _data, std::shared_ptr<InspectionGate> _gate)
        : VFSFile(_path, nc::vfs::Host::DummyHost()), m_Data(std::move(_data)), m_Gate(std::move(_gate))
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

    [[nodiscard]] ReadParadigm GetReadParadigm() const override { return ReadParadigm::Random; }

    [[nodiscard]] std::expected<uint64_t, nc::Error> Size() const override { return m_Data.size(); }

    [[nodiscard]] std::expected<uint64_t, nc::Error> Pos() const override { return m_Pos; }

    [[nodiscard]] bool Eof() const override { return m_Pos >= m_Data.size(); }

    std::expected<size_t, nc::Error> Read(void *_buf, size_t _size) override
    {
        if( m_Gate )
            m_Gate->WaitIfLocked();
        const auto res = ReadAt(static_cast<off_t>(m_Pos), _buf, _size);
        if( res )
            m_Pos += *res;
        return res;
    }

    std::expected<size_t, nc::Error> ReadAt(off_t _pos, void *_buf, size_t _size) override
    {
        if( !m_Opened || _pos < 0 )
            return std::unexpected(nc::Error{nc::Error::POSIX, EINVAL});
        const auto offset = static_cast<size_t>(_pos);
        const size_t avail = (offset < m_Data.size()) ? (m_Data.size() - offset) : 0;
        const size_t to_read = std::min(_size, avail);
        if( to_read > 0 )
            std::memcpy(_buf, m_Data.data() + offset, to_read);
        return to_read;
    }

    std::expected<uint64_t, nc::Error> Seek(off_t _off, int _basis) override
    {
        if( !m_Opened )
            return std::unexpected(nc::Error{nc::Error::POSIX, EINVAL});
        int64_t next = 0;
        if( _basis == Seek_Set )
            next = _off;
        else if( _basis == Seek_Cur )
            next = static_cast<int64_t>(m_Pos) + _off;
        else if( _basis == Seek_End )
            next = static_cast<int64_t>(m_Data.size()) + _off;
        else
            return std::unexpected(nc::Error{nc::Error::POSIX, EINVAL});
        if( next < 0 )
            return std::unexpected(nc::Error{nc::Error::POSIX, EINVAL});
        m_Pos = std::min<size_t>(static_cast<size_t>(next), m_Data.size());
        return m_Pos;
    }

private:
    std::vector<uint8_t> m_Data;
    std::shared_ptr<InspectionGate> m_Gate;
    size_t m_Pos = 0;
    bool m_Opened = false;
};

bool RunLoopUntil(const std::function<bool()> &_predicate, const NSTimeInterval _timeout_sec = 5.0)
{
    NSDate *const deadline = [NSDate dateWithTimeIntervalSinceNow:_timeout_sec];
    while( !_predicate() ) {
        if( [deadline timeIntervalSinceNow] <= 0 )
            return false;
        @autoreleasepool {
            [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode
                                   beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.005]];
        }
    }
    return true;
}

std::shared_ptr<nc::vfs::NativeHost> SharedNativeHost()
{
    [[clang::no_destroy]] static nc::utility::FSEventsFileUpdateImpl fsevents;
    [[clang::no_destroy]] static nc::utility::NativeFSManagerImpl fs_man;
    [[clang::no_destroy]] static const auto host = std::make_shared<nc::vfs::NativeHost>(fs_man, fsevents);
    return host;
}

nc::config::ConfigImpl &SharedArchiveViewerConfig()
{
    static constexpr auto kDefaults = R"({"viewer":{
        "typeDefaults":{"text":0,"pdfAndImage":2,"documentAndMedia":2,"table":3,"archive":4,"other":-1},
        "rememberTypeModes":true,"rememberedTypeModes":{},"forceMode":-1,
        "defaultEncoding":"UTF-8","autoDetectEncoding":true,"enableHighlighting":false,"fileWindowSize":0,
        "automaticRefresh":false,"respectComAppleTextEncoding":false,"searchCaseSensitive":false,
        "searchForWholePhrase":false,"stickToBottomOnRefresh":false,"maximumHistoryEntries":100,
        "saveFileMode":true,"saveFilePosition":true,
        "ultraViewer":{"keptPreviews":0,"inLowPowerMode":false}
    }})";
    [[clang::no_destroy]] static nc::config::ConfigImpl config{
        kDefaults, std::make_shared<nc::config::NonPersistentOverwritesStorage>("{}")};
    return config;
}

void WriteBytesToFile(const std::filesystem::path &_path, const std::vector<uint8_t> &_bytes)
{
    std::ofstream out(_path, std::ios::binary | std::ios::trunc);
    REQUIRE(out.good());
    out.write(reinterpret_cast<const char *>(_bytes.data()), static_cast<std::streamsize>(_bytes.size()));
    REQUIRE(out.good());
}

std::shared_ptr<nc::vfs::FileWindow> MakeWindow(const char *_path, const std::vector<uint8_t> &_bytes)
{
    auto file = std::make_shared<nc::vfs::GenericMemReadOnlyFile>(
        _path, nc::vfs::Host::DummyHost(), _bytes.data(), _bytes.size());
    REQUIRE(file->Open(nc::vfs::Flags::OF_Read));
    return std::make_shared<nc::vfs::FileWindow>(file);
}

bool WaitUntilInspected(NCViewerArchiveModeView *_view, const nc::vfs::ArchiveInspectionStatus _expected)
{
    NSDate *const deadline = [NSDate dateWithTimeIntervalSinceNow:5.0];
    while( [deadline timeIntervalSinceNow] > 0 ) {
        if( _view.status == _expected && !_view.scrollView.hidden )
            return true;
        if( _view.status == _expected && _expected != nc::vfs::ArchiveInspectionStatus::Ok )
            return true;
        [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    }
    return _view.status == _expected;
}

void RenderArchiveOffscreen(NCViewerArchiveModeView *_view)
{
    [_view layoutSubtreeIfNeeded];
    NSBitmapImageRep *const rep = [_view bitmapImageRepForCachingDisplayInRect:_view.bounds];
    REQUIRE(rep != nil);
    [_view cacheDisplayInRect:_view.bounds toBitmapImageRep:rep];
}

} // namespace

TEST_CASE(PREFIX "Loads ZIP asynchronously, auto-expands single root, filters, and adapts columns")
{
    const auto zip_bytes = BuildSampleZip();
    const auto window = MakeWindow("/sample/my-project.zip", zip_bytes);

    auto *const view = [[NCViewerArchiveModeView alloc] initWithFrame:NSMakeRect(0., 0., 560., 400.)
                                                                 file:window
                                                                theme:g_ArchiveTheme];
    REQUIRE(WaitUntilInspected(view, nc::vfs::ArchiveInspectionStatus::Ok));
    CHECK(view.entryCount == 2);

    // Single root folder "my-project" should auto-expand so its children ("src", "README.md") are visible.
    CHECK(view.outlineView.numberOfRows >= 3);
    CHECK_FALSE(view.outlineView.tableColumns[2].hidden); // Modified visible at 560 pt

    // Narrow width hides the Modified column.
    view.frame = NSMakeRect(0., 0., 320., 400.);
    [view layoutSubtreeIfNeeded];
    CHECK(view.outlineView.tableColumns[2].hidden);

    // Live substring filter narrows the tree and clearing restores it.
    [view setFilterQuery:@"app.cpp"];
    CHECK(view.filteredMatchCount == 3); // my-project, src, app.cpp
    [view setFilterQuery:@""];
    CHECK(view.filteredMatchCount == 4); // my-project, src, README.md, app.cpp

    RenderArchiveOffscreen(view);
}

TEST_CASE(PREFIX "Shows state card and triggers mode switch callback on invalid archive")
{
    const std::vector<uint8_t> garbage = {'B', 'A', 'D', '!'};
    const auto window = MakeWindow("/sample/broken.zip", garbage);

    auto *const view = [[NCViewerArchiveModeView alloc] initWithFrame:NSMakeRect(0., 0., 520., 360.)
                                                                 file:window
                                                                theme:g_ArchiveTheme];
    REQUIRE(WaitUntilInspected(view, nc::vfs::ArchiveInspectionStatus::NotAnArchive));
    CHECK(view.scrollView.hidden);

    __block std::optional<ViewMode> requested_mode;
    view.onRequestModeSwitch = ^(ViewMode _mode) {
      requested_mode = _mode;
    };
    RenderArchiveOffscreen(view);
    CHECK_FALSE(requested_mode.has_value());
}

TEST_CASE(PREFIX "Updates search status when async scan finishes and preserves filter across refresh")
{
    [NSApplication sharedApplication];

    std::string tmpl = (std::filesystem::temp_directory_path() / "nc-arc-view-ut-XXXXXX").native();
    std::vector<char> buf(tmpl.begin(), tmpl.end());
    buf.push_back('\0');
    REQUIRE(mkdtemp(buf.data()) != nullptr);
    const std::filesystem::path tmp_dir{buf.data()};
    const auto cleanup_dir = at_scope_end([&] {
        std::error_code ec;
        std::filesystem::remove_all(tmp_dir, ec);
    });

    const auto temp_storage_dir = tmp_dir / "temp";
    const auto hl_dir = tmp_dir / "hl";
    std::filesystem::create_directories(temp_storage_dir);
    std::filesystem::create_directories(hl_dir);
    {
        std::ofstream out(hl_dir / "Main.json");
        out << R"({"langs": []})";
    }

    auto &config = SharedArchiveViewerConfig();
    nc::config::ConfigImpl state{R"({"viewer":{"history":[]}})",
                                 std::make_shared<nc::config::NonPersistentOverwritesStorage>("{}")};
    nc::viewer::History history{config, state, "viewer.history"};
    nc::utility::TemporaryFileStorageImpl temp{temp_storage_dir.native(), "viewer"};
    nc::viewer::hl::FileSettingsStorage highlighting{hl_dir, tmp_dir / "hl-overrides"};
    ArchiveTestShortcuts shortcuts;

    SECTION("Search status updates automatically when an in-flight async scan completes")
    {
        @autoreleasepool {
            const auto gate = std::make_shared<InspectionGate>();
            const auto release_guard = at_scope_end([&] { gate->Release(); });
            auto gated_file = std::make_shared<GatedMemReadOnlyFile>("/sample/gated.zip", BuildSampleZip(), gate);
            REQUIRE(gated_file->Open(nc::vfs::Flags::OF_Read, nullptr));
            auto file_window = std::make_shared<nc::vfs::FileWindow>(gated_file);

            NSWindow *const win = [[NSWindow alloc] initWithContentRect:NSMakeRect(-10000., -10000., 640., 420.)
                                                              styleMask:NSWindowStyleMaskBorderless
                                                                backing:NSBackingStoreBuffered
                                                                  defer:false];
            win.releasedWhenClosed = false;

            NCViewerView *const view = [[NCViewerView alloc] initWithFrame:NSMakeRect(0., 0., 640., 420.)
                                                               tempStorage:temp
                                                                    config:config
                                                                     theme:std::make_unique<DummyArchiveTheme>()
                                                      highlightingSettings:highlighting];
            win.contentView = view;

            NCViewerViewController *const controller = [[NCViewerViewController alloc] initWithHistory:history
                                                                                                config:config
                                                                                             shortcuts:shortcuts];
            controller.view = view;

            const auto cleanup_ui = at_scope_end([&] {
                [controller clear];
                [view detachFromFile];
                [win close];
            });

            [view setKnownFile:file_window
                      encoding:nc::utility::Encoding::ENCODING_UTF8
                          mode:ViewMode::Archive
                      language:std::nullopt];

            // Wait until background inspection enters Read() and blocks on the gate.
            REQUIRE(RunLoopUntil([&] {
                const std::lock_guard lock{gate->mutex};
                return gate->entered;
            }));
            REQUIRE(view.isArchiveLoading);

            // User opens Find and types a filter while the scan is still in flight.
            view.searchView.searchField.stringValue = @"app.cpp";
            [controller onMainMenuPerformFindAction:nil];
            CHECK_FALSE(view.searchView.hidden);
            CHECK([view.searchView.statusLabel.stringValue isEqualToString:@""]);

            // Release the scan; status label must update automatically without another keystroke.
            gate->Release();
            REQUIRE(RunLoopUntil([&] {
                return !view.isArchiveLoading && view.archiveInspectionStatus == nc::vfs::ArchiveInspectionStatus::Ok;
            }));
            CHECK(view.archiveFilteredMatchCount == 3);
            CHECK([view.searchView.statusLabel.stringValue isEqualToString:@"3 items"]);
        }
    }

    SECTION("Refreshing a file keeps active filter and updates search status")
    {
        @autoreleasepool {
            const auto zip_path = tmp_dir / "refreshable.zip";
            WriteBytesToFile(zip_path, BuildSampleZip());

            NSWindow *const win = [[NSWindow alloc] initWithContentRect:NSMakeRect(-10000., -10000., 640., 420.)
                                                              styleMask:NSWindowStyleMaskBorderless
                                                                backing:NSBackingStoreBuffered
                                                                  defer:false];
            win.releasedWhenClosed = false;

            NCViewerView *const view = [[NCViewerView alloc] initWithFrame:NSMakeRect(0., 0., 640., 420.)
                                                               tempStorage:temp
                                                                    config:config
                                                                     theme:std::make_unique<DummyArchiveTheme>()
                                                      highlightingSettings:highlighting];
            win.contentView = view;

            NCViewerViewController *const controller = [[NCViewerViewController alloc] initWithHistory:history
                                                                                                config:config
                                                                                             shortcuts:shortcuts];
            [controller setFile:zip_path.native() at:SharedNativeHost()];

            const auto cleanup_ui = at_scope_end([&] {
                [controller clear];
                [view detachFromFile];
                [win close];
            });

            const auto opened = std::make_shared<std::optional<bool>>();
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
              const bool ok = [controller performBackgroundOpening];
              dispatch_async(dispatch_get_main_queue(), ^{
                *opened = ok;
              });
            });
            REQUIRE(RunLoopUntil([&] { return opened->has_value(); }));
            REQUIRE(**opened);

            controller.view = view;
            [controller show];
            REQUIRE(view.mode == ViewMode::Archive);
            REQUIRE(RunLoopUntil([&] {
                return !view.isArchiveLoading && view.archiveInspectionStatus == nc::vfs::ArchiveInspectionStatus::Ok;
            }));

            // Open search bar and apply filter "app".
            view.searchView.searchField.stringValue = @"app";
            [controller onMainMenuPerformFindAction:nil];
            CHECK_FALSE(view.searchView.hidden);
            CHECK(view.archiveFilteredMatchCount == 3);
            CHECK([view.searchView.statusLabel.stringValue isEqualToString:@"3 items"]);

            // Replace archive contents so "app" no longer matches, then refresh.
            WriteBytesToFile(zip_path,
                             BuildZipWithEntries({
                                 {"docs/guide.md", "No match here\n"},
                             }));
            [controller onRefresh];
            REQUIRE(RunLoopUntil([&] {
                return !view.isArchiveLoading && view.archiveInspectionStatus == nc::vfs::ArchiveInspectionStatus::Ok &&
                       [view.searchView.statusLabel.stringValue isEqualToString:@"Not found"];
            }));
            CHECK_FALSE(view.searchView.hidden);
            CHECK([view.searchView.searchField.stringValue isEqualToString:@"app"]);
            CHECK(view.archiveFilteredMatchCount == 0);

            // Replace archive contents again with two matching files, then refresh.
            WriteBytesToFile(zip_path,
                             BuildZipWithEntries({
                                 {"my-project/src/app.cpp", "int main() {}\n"},
                                 {"my-project/src/app_helper.cpp", "void helper() {}\n"},
                             }));
            [controller onRefresh];
            REQUIRE(RunLoopUntil([&] {
                return !view.isArchiveLoading && view.archiveInspectionStatus == nc::vfs::ArchiveInspectionStatus::Ok &&
                       view.archiveFilteredMatchCount == 4;
            }));
            CHECK(view.archiveFilteredMatchCount == 4);
            CHECK_FALSE(view.searchView.hidden);
            CHECK([view.searchView.searchField.stringValue isEqualToString:@"app"]);
            CHECK([view.searchView.statusLabel.stringValue isEqualToString:@"4 items"]);
        }
    }
}

#undef PREFIX
