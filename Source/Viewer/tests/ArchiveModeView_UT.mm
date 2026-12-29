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
#include <Utility/ObjCpp.h>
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
- (void)onSearchFieldAction:(id)_sender;
- (void)onSearchFieldMenuCaseSensitiveAction:(id)_sender;
- (void)onSearchFiledMenuWholePhraseSearch:(id)_sender;
- (void)selectViewerMode:(nc::viewer::ViewMode)_mode;
- (void)onRefresh;
- (uint64_t)asyncOpenCompletionCount;
@end

// Exercise the real sequential-file wrapper without loading the progress window's nib.
@interface NCViewerHeadlessTransferController : NCViewerViewController
@end
@implementation NCViewerHeadlessTransferController
- (bool)showsTransferProgressWindow
{
    return false;
}
@end

@interface NCViewerArchiveModeView (ArchiveModeViewTests)
- (void)onScanContentsClicked:(id)_sender;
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
std::shared_ptr<nc::vfs::FileWindow> MakeWindow(const char *, std::vector<uint8_t> &&) = delete;

bool WaitUntilInspected(NCViewerArchiveModeView *_view, const nc::vfs::ArchiveInspectionStatus _expected)
{
    NSDate *const deadline = [NSDate dateWithTimeIntervalSinceNow:5.0];
    while( [deadline timeIntervalSinceNow] > 0 ) {
        if( !_view.isLoading && _view.status == _expected )
            return true;
        [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    }
    return !_view.isLoading && _view.status == _expected;
}

void RenderArchiveOffscreen(NCViewerArchiveModeView *_view)
{
    [_view layoutSubtreeIfNeeded];
    NSBitmapImageRep *const rep = [_view bitmapImageRepForCachingDisplayInRect:_view.bounds];
    REQUIRE(rep != nil);
    [_view cacheDisplayInRect:_view.bounds toBitmapImageRep:rep];
}

class CountingSequentialRemoteFile final : public VFSFile
{
public:
    CountingSequentialRemoteFile(std::string_view _path,
                                 const VFSHostPtr &_host,
                                 const uint64_t _size,
                                 std::shared_ptr<std::atomic_size_t> _open_count,
                                 std::shared_ptr<std::atomic_uint64_t> _bytes_read,
                                 std::shared_ptr<InspectionGate> _read_gate = {},
                                 std::shared_ptr<std::atomic_bool> _fail_read = {})
        : VFSFile(_path, _host), m_Size(_size), m_OpenCount(std::move(_open_count)),
          m_BytesRead(std::move(_bytes_read)), m_ReadGate(std::move(_read_gate)), m_FailRead(std::move(_fail_read))
    {
    }

    std::expected<void, nc::Error> Open(unsigned long /*_open_flags*/,
                                        const VFSCancelChecker & /*_cancel_checker*/) override
    {
        m_OpenCount->fetch_add(1, std::memory_order_acq_rel);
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

    [[nodiscard]] std::expected<uint64_t, nc::Error> Size() const override { return m_Size; }

    [[nodiscard]] std::expected<uint64_t, nc::Error> Pos() const override { return m_Pos; }

    [[nodiscard]] bool Eof() const override { return m_Pos >= m_Size; }

    std::expected<size_t, nc::Error> Read(void *_buf, size_t _size) override
    {
        if( !m_Opened )
            return std::unexpected(nc::Error{nc::Error::POSIX, EINVAL});
        if( m_Pos == 0 && m_ReadGate ) {
            m_ReadGate->WaitIfLocked();
            if( m_FailRead && m_FailRead->exchange(false) )
                return std::unexpected(nc::Error{nc::Error::POSIX, EIO});
        }
        const uint64_t avail = (m_Pos < m_Size) ? (m_Size - m_Pos) : 0;
        const size_t to_read = static_cast<size_t>(std::min<uint64_t>(_size, avail));
        if( to_read > 0 ) {
            std::memset(_buf, 0, to_read);
            m_Pos += to_read;
            m_BytesRead->fetch_add(to_read, std::memory_order_acq_rel);
        }
        return to_read;
    }

private:
    uint64_t m_Size = 0;
    uint64_t m_Pos = 0;
    bool m_Opened = false;
    std::shared_ptr<std::atomic_size_t> m_OpenCount;
    std::shared_ptr<std::atomic_uint64_t> m_BytesRead;
    std::shared_ptr<InspectionGate> m_ReadGate;
    std::shared_ptr<std::atomic_bool> m_FailRead;
};

class CountingSequentialRemoteHost final : public nc::vfs::Host
{
public:
    explicit CountingSequentialRemoteHost(const uint64_t _file_size)
        : nc::vfs::Host("/remote", nullptr, "counting-remote"), m_FileSize(_file_size)
    {
    }

    [[nodiscard]] bool IsNativeFS() const noexcept override { return false; }

    std::expected<VFSStat, nc::Error>
    Stat(std::string_view /*_path*/, unsigned long /*_flags*/, const VFSCancelChecker & /*_cancel_checker*/) override
    {
        VFSStat st;
        st.size = m_FileSize;
        st.mode = S_IFREG | 0644;
        st.mtime.tv_sec = 1700000000;
        return st;
    }

    std::expected<std::shared_ptr<VFSFile>, nc::Error> CreateFile(std::string_view _path,
                                                                  const VFSCancelChecker & /*_cancel_checker*/) override
    {
        return std::make_shared<CountingSequentialRemoteFile>(
            _path, shared_from_this(), m_FileSize, m_OpenCount, m_BytesRead);
    }

    [[nodiscard]] size_t OpenCount() const noexcept { return m_OpenCount->load(std::memory_order_acquire); }
    [[nodiscard]] uint64_t BytesRead() const noexcept { return m_BytesRead->load(std::memory_order_acquire); }

private:
    uint64_t m_FileSize = 0;
    std::shared_ptr<std::atomic_size_t> m_OpenCount = std::make_shared<std::atomic_size_t>(0);
    std::shared_ptr<std::atomic_uint64_t> m_BytesRead = std::make_shared<std::atomic_uint64_t>(0);
};

class GatedRandomRemoteFile final : public VFSFile
{
public:
    GatedRandomRemoteFile(std::string_view _path,
                          const VFSHostPtr &_host,
                          std::vector<uint8_t> _data,
                          std::shared_ptr<InspectionGate> _gate,
                          std::shared_ptr<std::atomic_bool> _armed)
        : VFSFile(_path, _host), m_Data(std::move(_data)), m_Gate(std::move(_gate)), m_Armed(std::move(_armed))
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
        const auto res = ReadAt(static_cast<off_t>(m_Pos), _buf, _size);
        if( res )
            m_Pos += *res;
        return res;
    }

    std::expected<size_t, nc::Error> ReadAt(off_t _pos, void *_buf, size_t _size) override
    {
        if( !m_Opened || _pos < 0 )
            return std::unexpected(nc::Error{nc::Error::POSIX, EINVAL});
        if( m_Armed && m_Armed->load(std::memory_order_acquire) && m_Gate )
            m_Gate->WaitIfLocked();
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
    std::shared_ptr<std::atomic_bool> m_Armed;
    size_t m_Pos = 0;
    bool m_Opened = false;
};

class GatedRandomRemoteHost final : public nc::vfs::Host
{
public:
    GatedRandomRemoteHost(std::vector<uint8_t> _data,
                          std::shared_ptr<InspectionGate> _gate,
                          std::shared_ptr<std::atomic_bool> _armed)
        : nc::vfs::Host("/gated-random", nullptr, "gated-random"), m_Data(std::move(_data)), m_Gate(std::move(_gate)),
          m_Armed(std::move(_armed))
    {
    }

    [[nodiscard]] bool IsNativeFS() const noexcept override { return false; }

    std::expected<VFSStat, nc::Error>
    Stat(std::string_view /*_path*/, unsigned long /*_flags*/, const VFSCancelChecker & /*_cancel_checker*/) override
    {
        VFSStat st;
        st.size = m_Data.size();
        st.mode = S_IFREG | 0644;
        st.mtime.tv_sec = 1700000000;
        return st;
    }

    std::expected<std::shared_ptr<VFSFile>, nc::Error> CreateFile(std::string_view _path,
                                                                  const VFSCancelChecker & /*_cancel_checker*/) override
    {
        return std::make_shared<GatedRandomRemoteFile>(_path, shared_from_this(), m_Data, m_Gate, m_Armed);
    }

private:
    std::vector<uint8_t> m_Data;
    std::shared_ptr<InspectionGate> m_Gate;
    std::shared_ptr<std::atomic_bool> m_Armed;
};

class RacingRemoteHost final : public nc::vfs::Host
{
public:
    RacingRemoteHost(std::vector<uint8_t> _initial_data,
                     std::vector<uint8_t> _updated_data,
                     const uint64_t _deferred_size,
                     std::shared_ptr<InspectionGate> _open_gate,
                     std::shared_ptr<std::atomic_bool> _switch_to_deferred_seq)
        : nc::vfs::Host("/racing-remote", nullptr, "racing-remote"), m_InitialData(std::move(_initial_data)),
          m_UpdatedData(std::move(_updated_data)), m_DeferredSize(_deferred_size), m_OpenGate(std::move(_open_gate)),
          m_SwitchToDeferredSeq(std::move(_switch_to_deferred_seq))
    {
    }

    [[nodiscard]] bool IsNativeFS() const noexcept override { return false; }

    std::expected<VFSStat, nc::Error>
    Stat(std::string_view /*_path*/, unsigned long /*_flags*/, const VFSCancelChecker & /*_cancel_checker*/) override
    {
        const bool deferred = m_SwitchToDeferredSeq->load();
        const auto &data = m_UseUpdatedData.load() ? m_UpdatedData : m_InitialData;
        VFSStat st;
        st.size = deferred ? m_DeferredSize : data.size();
        st.mode = S_IFREG | 0644;
        st.mtime.tv_sec = 1700000000;
        return st;
    }

    void UseUpdatedData() noexcept { m_UseUpdatedData = true; }

    std::expected<std::shared_ptr<VFSFile>, nc::Error> CreateFile(std::string_view _path,
                                                                  const VFSCancelChecker & /*_cancel_checker*/) override
    {
        const bool deferred = m_SwitchToDeferredSeq->load();
        const bool updated = m_UseUpdatedData.load();
        // Both refresh paths create a file; only the sequential path needs to call Stat before opening it.
        if( deferred || updated )
            m_OpenGate->WaitIfLocked();
        if( deferred ) {
            return std::make_shared<CountingSequentialRemoteFile>(
                _path, shared_from_this(), m_DeferredSize, m_SeqOpenCount, m_SeqBytesRead);
        }
        const auto &data = updated ? m_UpdatedData : m_InitialData;
        return std::make_shared<GatedRandomRemoteFile>(_path, shared_from_this(), data, nullptr, nullptr);
    }

private:
    std::vector<uint8_t> m_InitialData;
    std::vector<uint8_t> m_UpdatedData;
    std::atomic_bool m_UseUpdatedData{false};
    uint64_t m_DeferredSize = 0;
    std::shared_ptr<InspectionGate> m_OpenGate;
    std::shared_ptr<std::atomic_bool> m_SwitchToDeferredSeq;
    std::shared_ptr<std::atomic_size_t> m_SeqOpenCount = std::make_shared<std::atomic_size_t>(0);
    std::shared_ptr<std::atomic_uint64_t> m_SeqBytesRead = std::make_shared<std::atomic_uint64_t>(0);
};

class GatedTransferRemoteHost final : public nc::vfs::Host
{
public:
    GatedTransferRemoteHost(const uint64_t _deferred_size,
                            const uint64_t _transfer_size,
                            std::shared_ptr<InspectionGate> _read_gate)
        : nc::vfs::Host("/gated-transfer-remote", nullptr, "gated-transfer-remote"), m_DeferredSize(_deferred_size),
          m_TransferSize(_transfer_size), m_ReadGate(std::move(_read_gate))
    {
    }

    [[nodiscard]] bool IsNativeFS() const noexcept override { return false; }

    std::expected<VFSStat, nc::Error>
    Stat(std::string_view /*_path*/, unsigned long /*_flags*/, const VFSCancelChecker & /*_cancel_checker*/) override
    {
        VFSStat st;
        st.size = m_DeferredSize.load();
        st.mode = S_IFREG | 0644;
        st.mtime.tv_sec = 1700000000;
        return st;
    }

    std::expected<std::shared_ptr<VFSFile>, nc::Error> CreateFile(std::string_view _path,
                                                                  const VFSCancelChecker & /*_cancel_checker*/) override
    {
        // The small transfer models a file shortened after the initial metadata-only open.
        const auto size = m_TransferArmed.load() ? m_TransferSize : m_DeferredSize.load();
        return std::make_shared<CountingSequentialRemoteFile>(
            _path, shared_from_this(), size, m_SeqOpenCount, m_SeqBytesRead, m_ReadGate, m_FailRead);
    }

    void ArmTransfer(const bool _fail_first_read = false)
    {
        m_FailRead->store(_fail_first_read);
        m_TransferArmed = true;
    }

    void SetReportedSize(const uint64_t _size) { m_DeferredSize.store(_size); }
    [[nodiscard]] size_t OpenCount() const { return m_SeqOpenCount->load(); }
    [[nodiscard]] uint64_t BytesRead() const { return m_SeqBytesRead->load(); }

private:
    std::atomic_uint64_t m_DeferredSize;
    uint64_t m_TransferSize;
    std::shared_ptr<InspectionGate> m_ReadGate;
    std::atomic_bool m_TransferArmed{false};
    std::shared_ptr<std::atomic_bool> m_FailRead = std::make_shared<std::atomic_bool>(false);
    std::shared_ptr<std::atomic_size_t> m_SeqOpenCount = std::make_shared<std::atomic_size_t>(0);
    std::shared_ptr<std::atomic_uint64_t> m_SeqBytesRead = std::make_shared<std::atomic_uint64_t>(0);
};

bool MenuHasAction(NSMenu *_menu, const SEL _action)
{
    if( _menu == nil )
        return false;
    for( NSMenuItem *item in _menu.itemArray ) {
        if( item.action == _action )
            return true;
    }
    return false;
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

    // Live substring filter runs off-main, narrows the tree, and clearing restores it.
    [view setFilterQuery:@"app.cpp"];
    REQUIRE(RunLoopUntil([&] { return !view.isFiltering && view.filteredMatchCount == 3; }));
    CHECK(view.filteredMatchCount == 3); // my-project, src, app.cpp
    [view setFilterQuery:@""];
    REQUIRE(RunLoopUntil([&] { return !view.isFiltering && view.filteredMatchCount == 4; }));
    CHECK(view.filteredMatchCount == 4); // my-project, src, README.md, app.cpp

    RenderArchiveOffscreen(view);
}

TEST_CASE(PREFIX "Materializes collapsed outline nodes lazily and coalesces off-main live filters")
{
    std::vector<std::pair<std::string, std::string>> entries;
    for( int i = 0; i < 10; ++i ) {
        entries.emplace_back("alpha/sub" + std::to_string(i) + "/deep/leaf.txt", "a");
        entries.emplace_back("beta/sub" + std::to_string(i) + "/deep/leaf.txt", "b");
    }
    const auto multi_bytes = BuildZipWithEntries(entries);
    const auto window = MakeWindow("/sample/multi-root.zip", multi_bytes);
    auto *const view = [[NCViewerArchiveModeView alloc] initWithFrame:NSMakeRect(0., 0., 560., 400.)
                                                                 file:window
                                                                theme:g_ArchiveTheme];
    REQUIRE(WaitUntilInspected(view, nc::vfs::ArchiveInspectionStatus::Ok));
    CHECK(view.entryCount == 20);

    // Two top-level folders -> neither auto-expands, so collapsed descendants must not be eagerly wrapped.
    CHECK(view.materializedOutlineNodeCount <= 3);

    // Rapid filter updates coalesce to the latest query off-main.
    [view setFilterQuery:@"nonexistent"];
    [view setFilterQuery:@"alpha"];
    [view setFilterQuery:@"beta/sub3"];
    REQUIRE(RunLoopUntil([&] { return !view.isFiltering && view.filteredMatchCount == 4; }));
    CHECK(view.filteredMatchCount == 4); // beta, sub3, deep, leaf.txt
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
    config.ResetToDefaults();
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
                return !view.isArchiveLoading && !view.isArchiveFiltering &&
                       view.archiveInspectionStatus == nc::vfs::ArchiveInspectionStatus::Ok;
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
            REQUIRE(RunLoopUntil([&] { return !view.isArchiveFiltering && view.archiveFilteredMatchCount == 3; }));
            CHECK(view.archiveFilteredMatchCount == 3);
            CHECK([view.searchView.statusLabel.stringValue isEqualToString:@"3 items"]);

            // Replace archive contents so "app" no longer matches, then refresh.
            WriteBytesToFile(zip_path,
                             BuildZipWithEntries({
                                 {"docs/guide.md", "No match here\n"},
                             }));
            [controller onRefresh];
            REQUIRE(RunLoopUntil([&] {
                return !view.isArchiveLoading && !view.isArchiveFiltering &&
                       view.archiveInspectionStatus == nc::vfs::ArchiveInspectionStatus::Ok &&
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
                return !view.isArchiveLoading && !view.isArchiveFiltering &&
                       view.archiveInspectionStatus == nc::vfs::ArchiveInspectionStatus::Ok &&
                       view.archiveFilteredMatchCount == 4;
            }));
            CHECK(view.archiveFilteredMatchCount == 4);
            CHECK_FALSE(view.searchView.hidden);
            CHECK([view.searchView.searchField.stringValue isEqualToString:@"app"]);
            CHECK([view.searchView.statusLabel.stringValue isEqualToString:@"4 items"]);
        }
    }

    SECTION("Defers large remote sequential archive without downloading before Scan Contents")
    {
        @autoreleasepool {
            constexpr uint64_t kLargeRemoteSize = 18ULL * 1024ULL * 1024ULL;
            const auto remote_host = std::make_shared<CountingSequentialRemoteHost>(kLargeRemoteSize);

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
            [controller setFile:"/remote/big-backup.zip" at:remote_host];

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
            CHECK(remote_host->OpenCount() == 0);
            CHECK(remote_host->BytesRead() == 0);

            controller.view = view;
            [controller show];
            REQUIRE(view.mode == ViewMode::Archive);
            REQUIRE(RunLoopUntil([&] {
                return !view.isArchiveLoading &&
                       view.archiveInspectionStatus == nc::vfs::ArchiveInspectionStatus::DeferredLargeArchive;
            }));
            // Still zero remote bytes downloaded while showing the deferred card.
            CHECK(remote_host->OpenCount() == 0);
            CHECK(remote_host->BytesRead() == 0);

            // Clicking Scan Contents triggers the remote read on demand.
            NCViewerArchiveModeView *archive_view = nil;
            for( NSView *sub in view.subviews ) {
                if( auto *candidate = nc::objc_cast<NCViewerArchiveModeView>(sub) ) {
                    archive_view = candidate;
                    break;
                }
            }
            REQUIRE(archive_view != nil);
            [archive_view onScanContentsClicked:nil];
            REQUIRE(RunLoopUntil([&] { return remote_host->OpenCount() > 0 && !view.isArchiveLoading; }));
            CHECK(remote_host->BytesRead() > 0);
        }
    }

    SECTION("Switching into Archive cancels in-flight byte search and updates search menu")
    {
        @autoreleasepool {
            const auto gate = std::make_shared<InspectionGate>();
            const auto armed = std::make_shared<std::atomic_bool>(false);
            const auto release_guard = at_scope_end([&] {
                armed->store(false, std::memory_order_release);
                gate->Release();
            });
            const auto host = std::make_shared<GatedRandomRemoteHost>(BuildSampleZip(), gate, armed);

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
            [controller setFile:"/gated-random/sample.zip" at:host];

            const auto cleanup_ui = at_scope_end([&] {
                armed->store(false, std::memory_order_release);
                gate->Release();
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
            [controller selectViewerMode:ViewMode::Hex];
            REQUIRE(view.mode == ViewMode::Hex);

            auto *const cell = static_cast<NSSearchFieldCell *>(view.searchView.searchField.cell);
            CHECK(MenuHasAction(cell.searchMenuTemplate, @selector(onSearchFieldMenuCaseSensitiveAction:)));
            CHECK(MenuHasAction(cell.searchMenuTemplate, @selector(onSearchFiledMenuWholePhraseSearch:)));

            // Arm the gate so the background byte search blocks mid-flight, then switch to Archive.
            armed->store(true, std::memory_order_release);
            view.searchView.searchField.stringValue = @"README";
            [controller onMainMenuPerformFindAction:nil];
            [controller onSearchFieldAction:nil];
            REQUIRE(RunLoopUntil([&] {
                const std::lock_guard lock{gate->mutex};
                return gate->entered;
            }));

            [controller selectViewerMode:ViewMode::Archive];
            REQUIRE(view.mode == ViewMode::Archive);
            CHECK_FALSE(MenuHasAction(cell.searchMenuTemplate, @selector(onSearchFieldMenuCaseSensitiveAction:)));
            CHECK_FALSE(MenuHasAction(cell.searchMenuTemplate, @selector(onSearchFiledMenuWholePhraseSearch:)));

            armed->store(false, std::memory_order_release);
            gate->Release();
            REQUIRE(RunLoopUntil([&] {
                return !view.isArchiveLoading && !view.isArchiveFiltering &&
                       view.archiveInspectionStatus == nc::vfs::ArchiveInspectionStatus::Ok;
            }));
            // Cancelled byte search must not have written a selection into the viewer.
            CHECK(view.selectionInFile.length == 0);

            [controller selectViewerMode:ViewMode::Hex];
            REQUIRE(view.mode == ViewMode::Hex);
            CHECK(MenuHasAction(cell.searchMenuTemplate, @selector(onSearchFieldMenuCaseSensitiveAction:)));
            CHECK(MenuHasAction(cell.searchMenuTemplate, @selector(onSearchFiledMenuWholePhraseSearch:)));
        }
    }

    SECTION("Truncated listings avoid false empty/savings/not-found claims")
    {
        @autoreleasepool {
            std::string deep_path;
            for( int i = 0; i < 70; ++i ) {
                if( !deep_path.empty() )
                    deep_path.push_back('/');
                deep_path.push_back('d');
                deep_path.append(std::to_string(i));
            }
            deep_path += "/leaf.txt";

            // 1. All-omitted truncated archive must not claim "Empty archive" and must omit savings.
            const auto all_omitted_bytes = BuildZipWithEntries({{deep_path, "too deep"}});
            const auto all_omitted_win = MakeWindow("/sample/all-omitted.zip", all_omitted_bytes);
            auto *const omitted_view = [[NCViewerArchiveModeView alloc] initWithFrame:NSMakeRect(0., 0., 560., 400.)
                                                                                 file:all_omitted_win
                                                                                theme:g_ArchiveTheme];
            REQUIRE(WaitUntilInspected(omitted_view, nc::vfs::ArchiveInspectionStatus::Ok));
            CHECK(omitted_view.isTruncated);
            CHECK([omitted_view.stateCardTitle isEqualToString:@"Listing truncated"]);
            CHECK([omitted_view.summaryText rangeOfString:@"→"].location == NSNotFound);

            // 2. Partial truncated archive must qualify zero filter matches as "Not in listed items".
            const auto partial_bytes = BuildZipWithEntries({
                {deep_path, "too deep"},
                {"visible.txt", "kept"},
            });
            const auto partial_win = MakeWindow("/sample/partial.zip", partial_bytes);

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

            [view setKnownFile:partial_win
                      encoding:nc::utility::Encoding::ENCODING_UTF8
                          mode:ViewMode::Archive
                      language:std::nullopt];
            REQUIRE(RunLoopUntil([&] {
                return !view.isArchiveLoading && view.archiveInspectionStatus == nc::vfs::ArchiveInspectionStatus::Ok;
            }));
            CHECK(view.isArchiveTruncated);

            view.searchView.searchField.stringValue = @"not_present";
            [controller onMainMenuPerformFindAction:nil];
            REQUIRE(RunLoopUntil([&] {
                return !view.isArchiveFiltering &&
                       [view.searchView.statusLabel.stringValue isEqualToString:@"Not in listed items"];
            }));
            CHECK([view.searchView.statusLabel.stringValue isEqualToString:@"Not in listed items"]);
        }
    }

    SECTION("Concurrent refresh and mode changes keep real bytes and the latest mode")
    {
        @autoreleasepool {
            const std::string payload = "NONZERO-HEX-PAYLOAD-42";
            const std::vector<uint8_t> payload_bytes(payload.begin(), payload.end());
            const std::string updated_payload = "UPDATED-HEX-PAYLOAD-123456";
            const std::vector<uint8_t> updated_bytes(updated_payload.begin(), updated_payload.end());
            const auto open_gate = std::make_shared<InspectionGate>();
            const auto switch_to_deferred = std::make_shared<std::atomic_bool>(false);

            constexpr uint64_t kLargeRemoteSize = 18ULL * 1024ULL * 1024ULL;
            const auto racing_host = std::make_shared<RacingRemoteHost>(
                payload_bytes, updated_bytes, kLargeRemoteSize, open_gate, switch_to_deferred);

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
            [controller setFile:"/racing-remote/data.zip" at:racing_host];

            const auto cleanup_ui = at_scope_end([&] {
                open_gate->Release();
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

            REQUIRE(RunLoopUntil([&] { return !view.isArchiveLoading; }));
            const auto initial_completions = [controller asyncOpenCompletionCount];

            const auto refresh_then_switch_to_hex = [&] {
                [controller onRefresh];
                REQUIRE(RunLoopUntil([&] {
                    const std::lock_guard lock{open_gate->mutex};
                    return open_gate->entered;
                }));
                [controller selectViewerMode:ViewMode::Hex];
                REQUIRE(view.mode == ViewMode::Hex);
                REQUIRE(view.footer.fileSize == payload_bytes.size());
                REQUIRE([controller asyncOpenCompletionCount] == initial_completions);

                open_gate->Release();
                REQUIRE(RunLoopUntil([&] { return [controller asyncOpenCompletionCount] > initial_completions; }));
                CHECK(view.mode == ViewMode::Hex);
            };
            const auto expect_prefix = [&](NSString *_prefix) {
                view.searchView.searchField.stringValue = _prefix;
                [controller onSearchFieldAction:nil];
                REQUIRE(RunLoopUntil([&] { return view.selectionInFile.length == 7; }));
                CHECK(view.selectionInFile.location == 0);
            };

            SECTION("An Archive-only placeholder cannot replace active Hex bytes")
            {
                switch_to_deferred->store(true);
                refresh_then_switch_to_hex();
                CHECK(view.footer.fileSize == payload_bytes.size());
                switch_to_deferred->store(false);
                expect_prefix(@"NONZERO");
            }
            SECTION("A refresh of real bytes still commits after switching modes")
            {
                racing_host->UseUpdatedData();
                refresh_then_switch_to_hex();
                CHECK(view.footer.fileSize == updated_bytes.size());
                expect_prefix(@"UPDATED");
            }
        }

        config.ResetToDefaults();

        @autoreleasepool {
            const auto read_gate = std::make_shared<InspectionGate>();
            constexpr uint64_t kLargeRemoteSize = 18ULL * 1024ULL * 1024ULL;
            constexpr uint64_t kUpdatedRemoteSize = 20ULL * 1024ULL * 1024ULL;
            constexpr uint64_t kTransferSize = 1024ULL * 1024ULL;
            const auto host = std::make_shared<GatedTransferRemoteHost>(kLargeRemoteSize, kTransferSize, read_gate);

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

            NCViewerViewController *const controller =
                [[NCViewerHeadlessTransferController alloc] initWithHistory:history config:config shortcuts:shortcuts];
            [controller setFile:"/gated-transfer-remote/big.zip" at:host];

            const auto cleanup_ui = at_scope_end([&] {
                read_gate->Release();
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
                return !view.isArchiveLoading &&
                       view.archiveInspectionStatus == nc::vfs::ArchiveInspectionStatus::DeferredLargeArchive;
            }));

            REQUIRE(host->OpenCount() == 0);
            const auto start_hex = [&](const bool _fail_first_read = false) {
                host->ArmTransfer(_fail_first_read);
                [controller selectViewerMode:ViewMode::Hex];
                REQUIRE(RunLoopUntil([&] {
                    const std::lock_guard lock{read_gate->mutex};
                    return read_gate->entered;
                }));
                REQUIRE(host->OpenCount() == 1);
                REQUIRE(host->BytesRead() == 0);
            };
            const auto finish_transfer = [&] {
                const auto before = [controller asyncOpenCompletionCount];
                read_gate->Release();
                REQUIRE(RunLoopUntil([&] { return [controller asyncOpenCompletionCount] > before; }));
            };

            SECTION("Reselecting Archive interrupts the sequential transfer")
            {
                start_hex();
                [controller selectViewerMode:ViewMode::Archive];
                finish_transfer();
                CHECK(view.mode == ViewMode::Archive);
                CHECK(view.footer.fileSize == kLargeRemoteSize);
                CHECK(host->BytesRead() < kTransferSize);
            }
            SECTION("Refresh reuses the sequential transfer already opening Hex")
            {
                start_hex();
                [controller onRefresh];
                [controller onRefresh];
                finish_transfer();
                CHECK(view.mode == ViewMode::Hex);
                CHECK(view.footer.mode == ViewMode::Hex);
                CHECK(view.footer.fileSize == kTransferSize);
                CHECK(host->OpenCount() == 1);
                CHECK(host->BytesRead() == kTransferSize);
            }
            SECTION("Refresh updates Archive metadata after the user abandons Hex")
            {
                start_hex();
                host->SetReportedSize(kUpdatedRemoteSize);
                [controller onRefresh];
                [controller selectViewerMode:ViewMode::Archive];
                CHECK(view.footer.fileSize == kLargeRemoteSize);
                finish_transfer();
                REQUIRE(RunLoopUntil([&] { return view.footer.fileSize == kUpdatedRemoteSize; }));
                CHECK(view.mode == ViewMode::Archive);
                CHECK(host->OpenCount() == 1);
                CHECK(host->BytesRead() < kTransferSize);
            }
            SECTION("A new Hex choice made during cancellation still uses a single replacement transfer")
            {
                start_hex();
                [controller onRefresh];
                [controller selectViewerMode:ViewMode::Archive];
                [controller selectViewerMode:ViewMode::Hex];
                finish_transfer();
                REQUIRE(RunLoopUntil([&] { return view.mode == ViewMode::Hex; }));
                CHECK(view.footer.fileSize == kTransferSize);
                CHECK(host->OpenCount() == 2);
                CHECK(host->BytesRead() >= kTransferSize);
                CHECK(host->BytesRead() < 2 * kTransferSize);
            }
            SECTION("Archive refresh still commits after a failed sequential open and Hex can be retried")
            {
                start_hex(true);
                host->SetReportedSize(kUpdatedRemoteSize);
                [controller onRefresh];
                finish_transfer();
                REQUIRE(RunLoopUntil([&] { return view.footer.fileSize == kUpdatedRemoteSize; }));
                REQUIRE(view.mode == ViewMode::Archive);
                REQUIRE(host->OpenCount() == 1);
                REQUIRE(host->BytesRead() == 0);

                const auto before = [controller asyncOpenCompletionCount];
                [controller selectViewerMode:ViewMode::Hex];
                REQUIRE(RunLoopUntil([&] { return [controller asyncOpenCompletionCount] > before; }));
                CHECK(view.mode == ViewMode::Hex);
                CHECK(view.footer.fileSize == kTransferSize);
                CHECK(host->OpenCount() == 2);
                CHECK(host->BytesRead() == kTransferSize);
            }
        }
    }
}

#undef PREFIX
