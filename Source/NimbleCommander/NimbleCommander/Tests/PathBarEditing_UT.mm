// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "Tests.h"

#include <Base/algo.h>
#include <NimbleCommander/GeneralUI/AskForPasswordWindowController.h>
#include <NimbleCommander/States/FilePanels/Actions/GoToFolder.h>
#include <NimbleCommander/States/FilePanels/Helpers/PathBarEditing.h>
#include <NimbleCommander/States/FilePanels/NCPanelBreadcrumbsView.h>
#include <NimbleCommander/States/FilePanels/NCPanelPathBarController.h>
#include <NimbleCommander/States/FilePanels/NCPanelPathBarView.h>
#include <NimbleCommander/States/FilePanels/PanelController.h>
#include <NimbleCommander/States/FilePanels/PanelDataPersistency.h>
#include <Panel/PanelData.h>
#include <Panel/PanelDataFilter.h>
#include <Panel/PanelDataSortMode.h>
#include <VFS/ArcLA.h>
#include <VFS/ArcLARaw.h>
#include <VFS/NetFTP.h>
#include <VFS/NetSFTP.h>
#include <VFS/NetWebDAV.h>
#include <VFS/PS.h>
#include <VFS/RarHelper.h>
#include <VFS/VFSListingInput.h>
#include <VFS/XAttr.h>
#include <atomic>
#include <cerrno>
#include <chrono>
#include <condition_variable>
#include <dirent.h>
#include <fstream>
#include <mutex>
#include <sys/stat.h>
#include <thread>
#include <vector>

using namespace nc::panel;

#define PREFIX "PathBarEditing "

@interface PanelController (PathBarCancelTest)
- (std::expected<void, nc::Error>)doGoToDirWithContext:(std::shared_ptr<nc::panel::DirectoryChangeRequest>)_request
                                              sortMode:(nc::panel::data::SortMode)_sort_mode
                                            hardFilter:(nc::panel::data::HardFilter)_hard_filter
                                            softFilter:(nc::panel::data::TextualFilter)_soft_filter
                                       previousListing:(const VFSListingPtr &)_previous_listing
                                       navigationEpoch:(uint64_t)_epoch
                                           cancelEpoch:(uint64_t)_cancel_epoch;
- (void)waitForBackgroundLoading;
- (uint64_t)currentDirectoryLoadCancelEpoch;
- (void)reloadRefreshedListing:(const VFSListingPtr &)_ptr;
- (bool)checkAgainstRequestedFocusing;
@end

namespace {

void DrainMainQueueForTest()
{
    __block bool reached = false;
    dispatch_async(dispatch_get_main_queue(), ^{
      reached = true;
    });
    const auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(2);
    while( !reached && std::chrono::steady_clock::now() < deadline )
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.01, false);
}

template <typename Predicate>
bool WaitForMainQueueCondition(Predicate &&_predicate, std::chrono::milliseconds _timeout = std::chrono::seconds(2))
{
    const auto deadline = std::chrono::steady_clock::now() + _timeout;
    while( !_predicate() && std::chrono::steady_clock::now() < deadline )
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.005, false);
    return _predicate();
}

struct SyncGate {
    std::mutex mutex;
    std::condition_variable cv;
    bool entered = false;
    bool released = false;

    void MarkEntered()
    {
        {
            const std::lock_guard<std::mutex> lock(mutex);
            entered = true;
        }
        cv.notify_all();
    }

    bool IsEntered()
    {
        const std::lock_guard<std::mutex> lock(mutex);
        return entered;
    }

    bool WaitUntilEntered(std::chrono::milliseconds _timeout = std::chrono::seconds(2))
    {
        std::unique_lock<std::mutex> lock(mutex);
        return cv.wait_for(lock, _timeout, [this] { return entered; });
    }

    bool WaitUntilReleased(std::chrono::milliseconds _timeout = std::chrono::seconds(2))
    {
        std::unique_lock<std::mutex> lock(mutex);
        return cv.wait_for(lock, _timeout, [this] { return released; });
    }

    void Release()
    {
        {
            const std::lock_guard<std::mutex> lock(mutex);
            released = true;
        }
        cv.notify_all();
    }
};

VFSListingPtr
BuildTestListing(const VFSHostPtr &_host, std::string_view _directory, std::string_view _filename = "entry.txt")
{
    std::string dir{_directory};
    if( dir.empty() || dir.back() != '/' )
        dir.push_back('/');
    nc::vfs::ListingInput input;
    input.hosts[0] = _host;
    input.directories[0] = dir;
    input.filenames.emplace_back(_filename);
    input.unix_modes.emplace_back(S_IFREG | 0644);
    input.unix_types.emplace_back(DT_REG);
    return VFSListing::Build(std::move(input));
}

class PolicyTestVFSHost final : public VFSHost
{
public:
    PolicyTestVFSHost(const char *_tag, bool _is_native, bool _is_immutable)
        : VFSHost("", nullptr, _tag), m_IsNative(_is_native), m_IsImmutable(_is_immutable)
    {
    }

    bool IsNativeFS() const noexcept override { return m_IsNative; }
    bool IsImmutableFS() const noexcept override { return m_IsImmutable; }

private:
    bool m_IsNative;
    bool m_IsImmutable;
};

class RaceTestVFSHost final : public VFSHost
{
public:
    using FetchHandler = std::function<
        std::expected<VFSListingPtr, nc::Error>(std::string_view, unsigned long, const VFSCancelChecker &)>;
    using IncrementalHandler = std::function<std::expected<void, nc::Error>(std::string_view,
                                                                            unsigned long,
                                                                            const VFSCancelChecker &,
                                                                            const DirectoryListingChunkHandler &)>;

    RaceTestVFSHost() : VFSHost("", nullptr, "race_test") {}

    std::atomic<int> fetch_calls{0};
    FetchHandler on_fetch;
    IncrementalHandler on_incremental;

    std::expected<VFSListingPtr, nc::Error> FetchDirectoryListing(std::string_view _path,
                                                                  unsigned long _flags,
                                                                  const VFSCancelChecker &_cancel_checker) override
    {
        fetch_calls.fetch_add(1);
        if( on_fetch )
            return on_fetch(_path, _flags, _cancel_checker);
        return BuildTestListing(SharedPtr(), _path);
    }

    std::expected<void, nc::Error>
    FetchDirectoryListingIncremental(std::string_view _path,
                                     unsigned long _flags,
                                     const VFSCancelChecker &_cancel_checker,
                                     const DirectoryListingChunkHandler &_on_chunk) override
    {
        if( on_incremental )
            return on_incremental(_path, _flags, _cancel_checker, _on_chunk);
        return VFSHost::FetchDirectoryListingIncremental(_path, _flags, _cancel_checker, _on_chunk);
    }
};

class FakeSFTPSession final : public nc::vfs::sftp::Session
{
public:
    using Attributes = nc::vfs::sftp::Attributes;
    using DirEntry = nc::vfs::sftp::DirEntry;
    using FSStat = nc::vfs::sftp::FSStat;
    using Handle = nc::vfs::sftp::Handle;
    using RealPathHandler = std::function<std::expected<std::string, nc::Error>(std::string_view)>;

    std::atomic<int> real_path_calls{0};
    std::mutex mutex;
    RealPathHandler on_real_path;
    std::vector<std::string> opened_dirs;
    Handle next_handle = 1;

    void SetRealPathHandler(RealPathHandler _handler)
    {
        const std::lock_guard<std::mutex> lock(mutex);
        on_real_path = std::move(_handler);
    }

    std::vector<std::string> OpenedDirs()
    {
        const std::lock_guard<std::mutex> lock(mutex);
        return opened_dirs;
    }

    [[nodiscard]] bool Alive() const override { return true; }

    std::expected<Attributes, nc::Error> Stat(std::string_view /*_path*/, bool /*_follow_symlinks*/) override
    {
        return Unsupported();
    }

    std::expected<Handle, nc::Error> OpenDir(std::string_view _path) override
    {
        const std::lock_guard<std::mutex> lock(mutex);
        opened_dirs.emplace_back(_path);
        return next_handle++;
    }

    std::expected<std::vector<DirEntry>, nc::Error> ReadDir(Handle /*_handle*/) override { return {}; }

    std::expected<Handle, nc::Error>
    Open(std::string_view /*_path*/, uint32_t /*_open_flags*/, uint32_t /*_mode*/) override
    {
        return Unsupported();
    }

    std::expected<Attributes, nc::Error> FStat(Handle /*_handle*/) override { return Unsupported(); }

    std::expected<size_t, nc::Error>
    Read(Handle /*_handle*/, uint64_t /*_offset*/, void * /*_buf*/, size_t /*_size*/) override
    {
        return Unsupported();
    }

    std::expected<size_t, nc::Error>
    Write(Handle /*_handle*/, uint64_t /*_offset*/, const void * /*_buf*/, size_t /*_size*/) override
    {
        return Unsupported();
    }

    std::expected<void, nc::Error> Close(Handle /*_handle*/) override { return {}; }

    std::expected<void, nc::Error> Unlink(std::string_view /*_path*/) override { return Unsupported(); }

    std::expected<void, nc::Error> Rename(std::string_view /*_old_path*/, std::string_view /*_new_path*/) override
    {
        return Unsupported();
    }

    std::expected<void, nc::Error> MakeDirectory(std::string_view /*_path*/, uint32_t /*_mode*/) override
    {
        return Unsupported();
    }

    std::expected<void, nc::Error> RemoveDirectory(std::string_view /*_path*/) override { return Unsupported(); }

    std::expected<std::string, nc::Error> ReadLink(std::string_view /*_path*/) override { return Unsupported(); }

    std::expected<void, nc::Error> Symlink(std::string_view /*_link_path*/, std::string_view /*_link_value*/) override
    {
        return Unsupported();
    }

    std::expected<void, nc::Error> SetStat(std::string_view /*_path*/, const Attributes & /*_attrs*/) override
    {
        return Unsupported();
    }

    std::expected<std::string, nc::Error> RealPath(std::string_view _path) override
    {
        real_path_calls.fetch_add(1);
        RealPathHandler handler;
        {
            const std::lock_guard<std::mutex> lock(mutex);
            handler = on_real_path;
        }
        if( handler )
            return handler(_path);
        return Unsupported();
    }

    std::expected<FSStat, nc::Error> StatFS(std::string_view /*_path*/) override { return Unsupported(); }

    std::expected<std::string, nc::Error> Execute(const std::string & /*_command*/) override { return Unsupported(); }

private:
    static std::unexpected<nc::Error> Unsupported() { return std::unexpected(nc::Error{nc::Error::POSIX, ENOTSUP}); }
};

class FakeSFTPHost final : public VFSHost
{
public:
    explicit FakeSFTPHost(std::shared_ptr<FakeSFTPSession> _session)
        : VFSHost("", nullptr, nc::vfs::SFTPHost::UniqueTag), m_Session(std::move(_session))
    {
    }

    std::expected<VFSListingPtr, nc::Error> FetchDirectoryListing(std::string_view _path,
                                                                  unsigned long _flags,
                                                                  const VFSCancelChecker &_cancel_checker) override
    {
        return nc::vfs::SFTPHost::FetchDirectoryListingWithSession(
            SharedPtr(), *m_Session, _path, _flags, _cancel_checker);
    }

private:
    std::shared_ptr<FakeSFTPSession> m_Session;
};

bool ListingHasEntry(const nc::vfs::Listing &_listing, std::string_view _name)
{
    for( unsigned i = 0; i < _listing.Count(); ++i ) {
        if( _listing.Filename(i) == _name )
            return true;
    }
    return false;
}

class RaceTestDirectoryAccessProvider final : public DirectoryAccessProvider
{
public:
    std::function<bool(PanelController *, const std::string &, VFSHost &)> on_has_access;
    std::function<bool(PanelController *, const std::string &, VFSHost &)> on_request_access;

    bool HasAccess(PanelController *_panel, const std::string &_directory_path, VFSHost &_host) override
    {
        if( on_has_access )
            return on_has_access(_panel, _directory_path, _host);
        return true;
    }

    bool RequestAccessSync(PanelController *_panel, const std::string &_directory_path, VFSHost &_host) override
    {
        if( on_request_access )
            return on_request_access(_panel, _directory_path, _host);
        return true;
    }
};

std::expected<void, nc::Error>
LoadInitialSyncDirectory(PanelController *_panel, const VFSHostPtr &_host, const std::string &_path)
{
    auto req = std::make_shared<DirectoryChangeRequest>();
    req->RequestedDirectory = _path;
    req->VFS = _host;
    req->PerformAsynchronous = false;
    req->InitiatedByUser = true;
    return [_panel GoToDirWithContext:req];
}

struct CompletionRecord {
    std::atomic<bool> called{false};
    std::atomic<bool> ok{false};
    std::atomic<int64_t> error_code{0};

    static PathBarNavigationCompletion MakeCallback(const std::shared_ptr<CompletionRecord> &_record)
    {
        return [_record](const std::expected<void, nc::Error> &_result) {
            _record->ok.store(_result.has_value());
            if( !_result )
                _record->error_code.store(_result.error().Code());
            _record->called.store(true);
        };
    }
};

} // namespace

TEST_CASE(PREFIX "Trims whitespace and cancels silently on empty input")
{
    CHECK_FALSE(ResolvePathBarEditInput("", "/Users/me", "/tmp", true).valid);
    CHECK(ResolvePathBarEditInput("", "/Users/me", "/tmp", true).error_message.empty());
    CHECK_FALSE(ResolvePathBarEditInput("   \t\r\n  ", "/Users/me", "/tmp", true).valid);
    CHECK(ResolvePathBarEditInput("   \t\r\n  ", "/Users/me", "/tmp", true).error_message.empty());
}

TEST_CASE(PREFIX "Rejects embedded control characters")
{
    const auto with_newline = ResolvePathBarEditInput("/tmp/foo\nbar", "/Users/me", "/tmp", true);
    CHECK_FALSE(with_newline.valid);
    CHECK_FALSE(with_newline.error_message.empty());

    const auto with_nul = ResolvePathBarEditInput(std::string_view{"/tmp/a\0b", 8}, "/Users/me", "/tmp", true);
    CHECK_FALSE(with_nul.valid);
    CHECK_FALSE(with_nul.error_message.empty());
}

TEST_CASE(PREFIX "Expands tilde, quotes, and relative paths on native FS")
{
    const auto home_only = ResolvePathBarEditInput("~", "/Users/alice", "/tmp", true);
    REQUIRE(home_only.valid);
    CHECK(home_only.resolved_path == "/Users/alice");

    const auto home_sub = ResolvePathBarEditInput("  ~/Documents/notes/  ", "/Users/alice", "/tmp", true);
    REQUIRE(home_sub.valid);
    CHECK(home_sub.resolved_path == "/Users/alice/Documents/notes");

    const auto quoted = ResolvePathBarEditInput("'~/Desktop/My Folder/'", "/Users/alice", "/tmp", true);
    REQUIRE(quoted.valid);
    CHECK(quoted.resolved_path == "/Users/alice/Desktop/My Folder");

    const auto relative = ResolvePathBarEditInput("sub/../other/", "/Users/alice", "/tmp/work", true);
    REQUIRE(relative.valid);
    CHECK(relative.resolved_path == "/tmp/work/sub/../other");

    const auto root = ResolvePathBarEditInput("/", "/Users/alice", "/tmp", true);
    REQUIRE(root.valid);
    CHECK(root.resolved_path == "/");

    const auto unknown_user = ResolvePathBarEditInput("~no_such_das_commander_user_xyz", "/Users/alice", "/tmp", true);
    CHECK_FALSE(unknown_user.valid);
    CHECK_FALSE(unknown_user.error_message.empty());
}

TEST_CASE(PREFIX "Resolves non-native VFS paths without local home expansion")
{
    constexpr auto lexical = PathBarDotSegmentPolicy::NormalizeLexically;

    const auto tilde = ResolvePathBarEditInput("~", "/Users/alice", "/remote/dir", false, lexical);
    REQUIRE(tilde.valid);
    CHECK(tilde.resolved_path == "/");

    const auto rel = ResolvePathBarEditInput("child/", "/Users/alice", "/remote/dir", false, lexical);
    REQUIRE(rel.valid);
    CHECK(rel.resolved_path == "/remote/dir/child");

    const auto dotdot = ResolvePathBarEditInput("..", "/Users/alice", "/dir", false, lexical);
    REQUIRE(dotdot.valid);
    CHECK(dotdot.resolved_path == "/");
    const auto dotdot_target = ResolveNavigablePathBarTarget(dotdot.resolved_path, false);
    REQUIRE(dotdot_target.has_value());
    CHECK(*dotdot_target == "/");

    const auto rel_dotdot = ResolvePathBarEditInput("../other/", "/Users/alice", "/dir/sub", false, lexical);
    REQUIRE(rel_dotdot.valid);
    CHECK(rel_dotdot.resolved_path == "/dir/other");

    const auto clamp_root = ResolvePathBarEditInput("/../../", "/Users/alice", "/dir", false, lexical);
    REQUIRE(clamp_root.valid);
    CHECK(clamp_root.resolved_path == "/");

    const auto literal_space =
        ResolvePathBarEditInput("/archive/foo ", "/Users/alice", "/archive/foo ", false, lexical);
    REQUIRE(literal_space.valid);
    CHECK(literal_space.resolved_path == "/archive/foo ");
}

TEST_CASE(PREFIX "PathBarDotSegmentPolicyForHost distinguishes native, SFTP, archive, and virtual hosts")
{
    CHECK(PathBarDotSegmentPolicyForHost(nullptr) == PathBarDotSegmentPolicy::PreserveForHost);

    const PolicyTestVFSHost native_host("native", true, false);
    CHECK(PathBarDotSegmentPolicyForHost(&native_host) == PathBarDotSegmentPolicy::PreserveForHost);

    const PolicyTestVFSHost sftp_host(nc::vfs::SFTPHost::UniqueTag, false, false);
    CHECK(PathBarDotSegmentPolicyForHost(&sftp_host) == PathBarDotSegmentPolicy::PreserveForHost);

    // SFTP check must take precedence even if a host reports immutable.
    const PolicyTestVFSHost immutable_sftp_host(nc::vfs::SFTPHost::UniqueTag, false, true);
    CHECK(PathBarDotSegmentPolicyForHost(&immutable_sftp_host) == PathBarDotSegmentPolicy::PreserveForHost);

    const PolicyTestVFSHost archive_host(nc::vfs::ArchiveHost::UniqueTag, false, false);
    CHECK(PathBarDotSegmentPolicyForHost(&archive_host) == PathBarDotSegmentPolicy::NormalizeLexically);

    const PolicyTestVFSHost archive_raw_host(nc::vfs::ArchiveRawHost::UniqueTag, false, false);
    CHECK(PathBarDotSegmentPolicyForHost(&archive_raw_host) == PathBarDotSegmentPolicy::NormalizeLexically);

    const std::string rar_tag{nc::vfs::rar::RarHelperHostTag()};
    const PolicyTestVFSHost rar_host(rar_tag.c_str(), false, false);
    CHECK(PathBarDotSegmentPolicyForHost(&rar_host) == PathBarDotSegmentPolicy::NormalizeLexically);

    const PolicyTestVFSHost ftp_host(nc::vfs::FTPHost::UniqueTag, false, false);
    CHECK(PathBarDotSegmentPolicyForHost(&ftp_host) == PathBarDotSegmentPolicy::NormalizeLexically);

    const PolicyTestVFSHost webdav_host(nc::vfs::WebDAVHost::UniqueTag, false, false);
    CHECK(PathBarDotSegmentPolicyForHost(&webdav_host) == PathBarDotSegmentPolicy::NormalizeLexically);

    const PolicyTestVFSHost ps_host(nc::vfs::PSHost::UniqueTag, false, false);
    CHECK(PathBarDotSegmentPolicyForHost(&ps_host) == PathBarDotSegmentPolicy::NormalizeLexically);

    const PolicyTestVFSHost xattr_host(nc::vfs::XAttrHost::UniqueTag, false, false);
    CHECK(PathBarDotSegmentPolicyForHost(&xattr_host) == PathBarDotSegmentPolicy::NormalizeLexically);

    const PolicyTestVFSHost unknown_immutable_host("custom_immutable", false, true);
    CHECK(PathBarDotSegmentPolicyForHost(&unknown_immutable_host) == PathBarDotSegmentPolicy::NormalizeLexically);

    const PolicyTestVFSHost unknown_writable_host("custom_writable", false, false);
    CHECK(PathBarDotSegmentPolicyForHost(&unknown_writable_host) == PathBarDotSegmentPolicy::PreserveForHost);
}

TEST_CASE(PREFIX "Preserves symlink/.. for SFTP while lexically normalizing archives")
{
    constexpr auto preserve = PathBarDotSegmentPolicy::PreserveForHost;
    constexpr auto lexical = PathBarDotSegmentPolicy::NormalizeLexically;

    // Native FS never lexically normalizes even if NormalizeLexically is passed.
    const auto native_guard = ResolvePathBarEditInput("..", "/Users/alice", "/dir", true, lexical);
    REQUIRE(native_guard.valid);
    CHECK(native_guard.resolved_path == "/dir/..");

    // SFTP preserves `..` so the remote POSIX server resolves symlinks.
    const auto abs_link_dotdot =
        ResolvePathBarEditInput("/home/me/link/..", "/Users/alice", "/home/me", false, preserve);
    REQUIRE(abs_link_dotdot.valid);
    CHECK(abs_link_dotdot.resolved_path == "/home/me/link/..");

    const auto rel_dotdot = ResolvePathBarEditInput("..", "/Users/alice", "/home/me/link/", false, preserve);
    REQUIRE(rel_dotdot.valid);
    CHECK(rel_dotdot.resolved_path == "/home/me/link/..");

    const auto sibling =
        ResolvePathBarEditInput("/home/me/link/../sibling", "/Users/alice", "/home/me", false, preserve);
    REQUIRE(sibling.valid);
    CHECK(sibling.resolved_path == "/home/me/link/../sibling");

    const auto target = ResolveNavigablePathBarTarget("/home/me/link/..", false);
    REQUIRE(target.has_value());
    CHECK(*target == "/home/me/link/..");

    std::string navigated_to;
    PathBarEditContext active_ctx;
    @autoreleasepool {
        [NSApplication sharedApplication];
        NCPanelPathBarController *const controller = [[NCPanelPathBarController alloc] init];
        NCPanelPathBarView *const bar_view = static_cast<NCPanelPathBarView *>(controller.view);
        controller.directoryContextProvider = [&]() -> std::optional<PanelPathContext> {
            return PanelPathContext{
                .verbose_full_path = active_ctx.cwd,
                .directory_path = active_ctx.cwd,
                .posix_path = active_ctx.cwd,
            };
        };
        controller.pathEditContextProvider = [&]() -> std::optional<PathBarEditContext> { return active_ctx; };
        controller.navigateToVFSPathCallback = [&](const std::string &path) { navigated_to = path; };

        auto submit = [&](NSString *input) {
            bar_view.editView.textField.stringValue = input;
            [bar_view.editView control:bar_view.editView.textField
                              textView:[[NSTextView alloc] init]
                   doCommandBySelector:@selector(insertNewline:)];
        };

        // 1. SFTP context delivers `/home/me/link/..` untouched.
        active_ctx = PathBarEditContext{
            .home = "/Users/alice",
            .cwd = "/home/me/link/",
            .is_native_fs = false,
            .dot_segment_policy = preserve,
        };
        [controller setDisplayPath:@"/home/me/link/"];
        [controller beginPathEditing];
        REQUIRE(controller.pathEditingActive);
        submit(@"/home/me/link/..");
        CHECK_FALSE(controller.pathEditingActive);
        CHECK(navigated_to == "/home/me/link/..");

        // 2. Archive context lexically resolves `..` from `/dir/` to `/`.
        navigated_to.clear();
        active_ctx = PathBarEditContext{
            .home = "/Users/alice",
            .cwd = "/dir/",
            .is_native_fs = false,
            .dot_segment_policy = lexical,
        };
        [controller setDisplayPath:@"/dir/"];
        [controller beginPathEditing];
        REQUIRE(controller.pathEditingActive);
        submit(@"..");
        CHECK_FALSE(controller.pathEditingActive);
        CHECK(navigated_to == "/");

        [controller invalidate];
    }
    DrainMainQueueForTest();
}

TEST_CASE(PREFIX "Validates native directory targets while allowing remote targets")
{
    const TempTestDir tmp;
    const auto dir = tmp.directory / "folder";
    const auto file = tmp.directory / "file.txt";
    const auto link = tmp.directory / "folder_link";
    std::filesystem::create_directory(dir);
    std::ofstream(file) << "data";
    std::filesystem::create_symlink(dir, link);

    CHECK(ShouldNavigateToPathBarTarget(dir.native(), true));
    CHECK(ShouldNavigateToPathBarTarget(link.native(), true));
    CHECK_FALSE(ShouldNavigateToPathBarTarget(file.native(), true));
    CHECK_FALSE(ShouldNavigateToPathBarTarget((tmp.directory / "missing").native(), true));

    CHECK(ShouldNavigateToPathBarTarget("/any/remote/path", false));
    CHECK_FALSE(ShouldNavigateToPathBarTarget("", false));
}

TEST_CASE(PREFIX "NCPanelPathBarController supports inline editing commit, escape, and focus loss")
{
    const TempTestDir tmp;
    const auto target_dir = tmp.directory / "dest";
    std::filesystem::create_directory(target_dir);
    std::string navigated_to;

    @autoreleasepool {
        [NSApplication sharedApplication];
        NCPanelPathBarController *const controller = [[NCPanelPathBarController alloc] init];
        controller.directoryContextProvider = [&]() -> std::optional<PanelPathContext> {
            return PanelPathContext{
                .verbose_full_path = tmp.directory.native() + "/",
                .directory_path = tmp.directory.native() + "/",
                .posix_path = tmp.directory.native(),
            };
        };
        controller.pathEditContextProvider = [&]() -> std::optional<PathBarEditContext> {
            return PathBarEditContext{
                .home = tmp.directory.native(),
                .cwd = tmp.directory.native(),
                .is_native_fs = true,
            };
        };
        controller.navigateToVFSPathCallback = [&](const std::string &path) { navigated_to = path; };

        [controller setDisplayPath:[NSString stringWithUTF8String:tmp.directory.c_str()]];
        CHECK_FALSE(controller.pathEditingActive);

        // Begin editing via empty-space click delegate hook.
        NCPanelPathBarView *const bar_view = static_cast<NCPanelPathBarView *>(controller.view);
        [controller breadcrumbsViewDidClickEmptySpace:bar_view.breadcrumbsView];
        CHECK(controller.pathEditingActive);
        CHECK_FALSE(bar_view.editView.hidden);
        CHECK(bar_view.breadcrumbsView.hidden);

        // Escape cancels cleanly back to breadcrumbs without navigating.
        [bar_view.editView control:bar_view.editView.textField
                          textView:[[NSTextView alloc] init]
               doCommandBySelector:@selector(cancelOperation:)];
        CHECK_FALSE(controller.pathEditingActive);
        CHECK(bar_view.editView.hidden);
        CHECK_FALSE(bar_view.breadcrumbsView.hidden);
        CHECK(navigated_to.empty());

        // Focus loss cancels cleanly back to breadcrumbs.
        [controller beginPathEditing];
        REQUIRE(controller.pathEditingActive);
        NSNotification *const note = [NSNotification notificationWithName:NSControlTextDidEndEditingNotification
                                                                   object:bar_view.editView.textField];
        [bar_view.editView controlTextDidEndEditing:note];
        CHECK_FALSE(controller.pathEditingActive);
        CHECK(bar_view.editView.hidden);
        CHECK_FALSE(bar_view.breadcrumbsView.hidden);
        CHECK(navigated_to.empty());

        // Invalid (missing) path keeps editing active and does not navigate.
        [controller beginPathEditing];
        REQUIRE(controller.pathEditingActive);
        bar_view.editView.textField.stringValue = [NSString stringWithUTF8String:(tmp.directory / "missing").c_str()];
        [bar_view.editView control:bar_view.editView.textField
                          textView:[[NSTextView alloc] init]
               doCommandBySelector:@selector(insertNewline:)];
        CHECK(controller.pathEditingActive);
        CHECK(navigated_to.empty());

        // Valid tilde path commits, expands, exits edit mode, and navigates.
        bar_view.editView.textField.stringValue = @"~/dest/";
        [bar_view.editView control:bar_view.editView.textField
                          textView:[[NSTextView alloc] init]
               doCommandBySelector:@selector(insertNewline:)];
        CHECK_FALSE(controller.pathEditingActive);
        CHECK(bar_view.editView.hidden);
        CHECK_FALSE(bar_view.breadcrumbsView.hidden);
        CHECK(navigated_to == target_dir.native());

        [controller invalidate];
    }
    DrainMainQueueForTest();
}

TEST_CASE(PREFIX "NCPanelPathBarController ignores beginPathEditing on non-directory plain paths")
{
    @autoreleasepool {
        [NSApplication sharedApplication];
        NCPanelPathBarController *const controller = [[NCPanelPathBarController alloc] init];
        [controller setDisplayPath:@"Temporary Panel"];
        [controller beginPathEditing];
        CHECK_FALSE(controller.pathEditingActive);
        [controller invalidate];
    }
    DrainMainQueueForTest();
}

TEST_CASE(PREFIX "Preserves symlink/.. kernel resolution, rejects missing/.., and keeps literal trailing space")
{
    const TempTestDir tmp;
    const auto dir_a = tmp.directory / "a";
    const auto dir_b = tmp.directory / "b";
    const auto dir_b_child = dir_b / "child";
    const auto dest = tmp.directory / "dest";
    const auto foo = tmp.directory / "foo";
    const auto foo_space = tmp.directory / "foo ";
    std::filesystem::create_directories(dir_a);
    std::filesystem::create_directories(dir_b_child);
    std::filesystem::create_directory(dest);
    std::filesystem::create_directory(foo);
    std::filesystem::create_directory(foo_space);
    const auto link_to_b_child = dir_a / "link";
    std::filesystem::create_symlink(dir_b_child, link_to_b_child);

    // Symlink + `..` must resolve via kernel to canonical(tmp/b), NOT tmp/a.
    const auto sym_dotdot_input = (link_to_b_child / "..").native();
    const auto sym_dotdot_parsed =
        ResolvePathBarEditInput(sym_dotdot_input, tmp.directory.native(), dir_a.native(), true);
    REQUIRE(sym_dotdot_parsed.valid);
    CHECK(sym_dotdot_parsed.resolved_path == sym_dotdot_input);
    const auto sym_dotdot_target = ResolveNavigablePathBarTarget(sym_dotdot_parsed.resolved_path, true);
    REQUIRE(sym_dotdot_target.has_value());
    CHECK(*sym_dotdot_target == std::filesystem::canonical(dir_b).native());

    // Plain symlink without `.` or `..` stays un-expanded.
    const auto plain_link_target = ResolveNavigablePathBarTarget(link_to_b_child.native(), true);
    REQUIRE(plain_link_target.has_value());
    CHECK(*plain_link_target == link_to_b_child.native());

    // Nonexistent intermediate component `missing/../dest` must be rejected.
    const auto missing_mid_input = (tmp.directory / "missing" / ".." / "dest").native();
    const auto missing_mid_parsed =
        ResolvePathBarEditInput(missing_mid_input, tmp.directory.native(), tmp.directory.native(), true);
    REQUIRE(missing_mid_parsed.valid);
    CHECK(missing_mid_parsed.resolved_path == missing_mid_input);
    CHECK_FALSE(ResolveNavigablePathBarTarget(missing_mid_parsed.resolved_path, true).has_value());
    CHECK_FALSE(ShouldNavigateToPathBarTarget(missing_mid_parsed.resolved_path, true));

    std::string navigated_to;
    @autoreleasepool {
        [NSApplication sharedApplication];
        NCPanelPathBarController *const controller = [[NCPanelPathBarController alloc] init];
        controller.directoryContextProvider = [&]() -> std::optional<PanelPathContext> {
            return PanelPathContext{
                .verbose_full_path = foo_space.native() + "/",
                .directory_path = foo_space.native() + "/",
                .posix_path = foo_space.native(),
            };
        };
        controller.pathEditContextProvider = [&]() -> std::optional<PathBarEditContext> {
            return PathBarEditContext{
                .home = tmp.directory.native(),
                .cwd = foo_space.native(),
                .is_native_fs = true,
            };
        };
        controller.navigateToVFSPathCallback = [&](const std::string &path) { navigated_to = path; };

        [controller setDisplayPath:[NSString stringWithUTF8String:foo_space.c_str()]];
        NCPanelPathBarView *const bar_view = static_cast<NCPanelPathBarView *>(controller.view);

        // Nonexistent intermediate component rejected at controller boundary.
        [controller beginPathEditing];
        REQUIRE(controller.pathEditingActive);
        bar_view.editView.textField.stringValue = [NSString stringWithUTF8String:missing_mid_input.c_str()];
        [bar_view.editView control:bar_view.editView.textField
                          textView:[[NSTextView alloc] init]
               doCommandBySelector:@selector(insertNewline:)];
        CHECK(controller.pathEditingActive);
        CHECK(navigated_to.empty());
        CHECK(bar_view.editView.lastErrorMessage.length > 0);

        // Embedded NUL at controller boundary is rejected without truncating to tmp.directory.
        NSString *const tmp_prefix = [NSString stringWithUTF8String:tmp.directory.c_str()];
        REQUIRE(tmp_prefix != nil);
        std::vector<unichar> bad_chars(tmp_prefix.length + 2);
        [tmp_prefix getCharacters:bad_chars.data() range:NSMakeRange(0, tmp_prefix.length)];
        bad_chars[tmp_prefix.length] = 0;
        bad_chars[tmp_prefix.length + 1] = 'b';
        NSString *const bad_ns = [NSString stringWithCharacters:bad_chars.data() length:bad_chars.size()];
        REQUIRE(bar_view.editView.onCommit != nil);
        bar_view.editView.onCommit(bad_ns);
        CHECK(controller.pathEditingActive);
        CHECK(navigated_to.empty());
        NSString *const nul_error = bar_view.editView.lastErrorMessage;
        CHECK(nul_error.length > 0);
        CHECK([nul_error localizedCaseInsensitiveContainsString:@"invalid control characters"]);

        // Accepting prefilled path ending in literal space navigates to "foo ", NOT "foo".
        bar_view.editView.textField.stringValue = [NSString stringWithUTF8String:foo_space.c_str()];
        [bar_view.editView control:bar_view.editView.textField
                          textView:[[NSTextView alloc] init]
               doCommandBySelector:@selector(insertNewline:)];
        CHECK_FALSE(controller.pathEditingActive);
        CHECK(navigated_to == foo_space.native());

        [controller invalidate];
    }
    DrainMainQueueForTest();
}

TEST_CASE(PREFIX "Preserves double-click full-path selection and delays empty-space editing")
{
    std::string navigated_to;
    @autoreleasepool {
        [NSApplication sharedApplication];
        NSWindow *const window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0., 0., 500., 200.)
                                                             styleMask:NSWindowStyleMaskBorderless
                                                               backing:NSBackingStoreBuffered
                                                                 defer:NO];
        window.releasedWhenClosed = NO;
        NSView *const container = [[NSView alloc] initWithFrame:NSMakeRect(0., 0., 500., 200.)];
        NSView *const sibling_view = [[NSView alloc] initWithFrame:NSMakeRect(0., 0., 500., 172.)];
        NCPanelPathBarController *const controller = [[NCPanelPathBarController alloc] init];
        NCPanelPathBarView *const bar_view = static_cast<NCPanelPathBarView *>(controller.view);
        bar_view.frame = NSMakeRect(0., 172., 500., 28.);
        bar_view.breadcrumbsView.emptySpaceClickDelayOverride = 0.03;
        [container addSubview:sibling_view];
        [container addSubview:bar_view];
        window.contentView = container;

        controller.directoryContextProvider = [&]() -> std::optional<PanelPathContext> {
            return PanelPathContext{
                .verbose_full_path = "/alpha/beta/gamma/",
                .directory_path = "/alpha/beta/gamma/",
                .posix_path = "/alpha/beta/gamma",
            };
        };
        controller.navigateToVFSPathCallback = [&](const std::string &path) { navigated_to = path; };

        [controller setDisplayPath:@"/alpha/beta/gamma"];
        [window layoutIfNeeded];
        [bar_view.breadcrumbsView rebuildLayout];

        // Locate an empty-space point and a parent-crumb point using real hit testing.
        NSPoint empty_pt = NSMakePoint(2., 14.);
        bool found_empty = false;
        NSPoint parent_pt = NSZeroPoint;
        bool found_parent = false;
        for( CGFloat x = 2.; x < 498.; x += 2. ) {
            const NSPoint candidate = NSMakePoint(x, 14.);
            NSString *const hit = [bar_view.breadcrumbsView posixPathAtViewPoint:candidate
                                                               fallbackPOSIXPath:@"__EMPTY__"
                                                                       plainPath:nil];
            if( !found_empty && [hit isEqualToString:@"__EMPTY__"] ) {
                empty_pt = candidate;
                found_empty = true;
            }
            if( !found_parent && hit != nil && ![hit isEqualToString:@"__EMPTY__"] &&
                ![hit isEqualToString:@"/alpha/beta/gamma"] ) {
                parent_pt = candidate;
                found_parent = true;
            }
        }
        REQUIRE(found_empty);
        REQUIRE(found_parent);

        auto make_mouse_down = [&](NSPoint view_pt, NSInteger clicks) -> NSEvent * {
            const NSPoint win_pt = [bar_view.breadcrumbsView convertPoint:view_pt toView:nil];
            return [NSEvent mouseEventWithType:NSEventTypeLeftMouseDown
                                      location:win_pt
                                 modifierFlags:0
                                     timestamp:0.
                                  windowNumber:window.windowNumber
                                       context:nil
                                   eventNumber:clicks
                                    clickCount:clicks
                                      pressure:1.0f];
        };

        // Single click on empty space enters editing after the delay.
        [bar_view.breadcrumbsView mouseDown:make_mouse_down(empty_pt, 1)];
        CHECK_FALSE(controller.pathEditingActive);
        REQUIRE(WaitForMainQueueCondition([&] { return controller.pathEditingActive; }));
        CHECK([controller cancelPathEditingIfActive]);

        // Double click on empty space cancels pending single-click edit and enters full-path selection.
        [bar_view.breadcrumbsView mouseDown:make_mouse_down(empty_pt, 1)];
        [bar_view.breadcrumbsView mouseDown:make_mouse_down(empty_pt, 2)];
        CHECK(controller.fullPathSelectionActive);
        CHECK_FALSE(controller.pathEditingActive);
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.12]];
        CHECK(controller.fullPathSelectionActive);
        CHECK_FALSE(controller.pathEditingActive);
        CHECK([controller cancelFullPathSelectionIfActive]);

        // Clicking a sibling view in the same window cancels the pending empty-space click via local event monitor.
        bar_view.breadcrumbsView.emptySpaceClickDelayOverride = 0.05;
        [bar_view.breadcrumbsView mouseDown:make_mouse_down(empty_pt, 1)];
        const NSPoint sibling_pt = [sibling_view convertPoint:NSMakePoint(20., 20.) toView:nil];
        NSEvent *const sibling_click = [NSEvent mouseEventWithType:NSEventTypeLeftMouseDown
                                                          location:sibling_pt
                                                     modifierFlags:0
                                                         timestamp:0.
                                                      windowNumber:window.windowNumber
                                                           context:nil
                                                       eventNumber:10
                                                        clickCount:1
                                                          pressure:1.0f];
        [NSApp postEvent:sibling_click atStart:NO];
        NSEvent *const dequeued_click = [NSApp nextEventMatchingMask:NSEventMaskLeftMouseDown
                                                           untilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]
                                                              inMode:NSDefaultRunLoopMode
                                                             dequeue:YES];
        REQUIRE(dequeued_click != nil);
        [NSApp sendEvent:dequeued_click];
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.12]];
        CHECK_FALSE(controller.pathEditingActive);
        CHECK(window.firstResponder != bar_view.editView.textField);

        // Pressing a key cancels the pending empty-space click via local event monitor.
        [bar_view.breadcrumbsView mouseDown:make_mouse_down(empty_pt, 1)];
        NSEvent *const key_down = [NSEvent keyEventWithType:NSEventTypeKeyDown
                                                   location:NSZeroPoint
                                              modifierFlags:0
                                                  timestamp:0.
                                               windowNumber:window.windowNumber
                                                    context:nil
                                                 characters:@"a"
                                charactersIgnoringModifiers:@"a"
                                                  isARepeat:NO
                                                    keyCode:0];
        [NSApp postEvent:key_down atStart:NO];
        NSEvent *const dequeued_key = [NSApp nextEventMatchingMask:NSEventMaskKeyDown
                                                         untilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]
                                                            inMode:NSDefaultRunLoopMode
                                                           dequeue:YES];
        REQUIRE(dequeued_key != nil);
        [NSApp sendEvent:dequeued_key];
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.12]];
        CHECK_FALSE(controller.pathEditingActive);
        CHECK(window.firstResponder != bar_view.editView.textField);

        // Single click on a parent crumb navigates immediately.
        [bar_view.breadcrumbsView mouseDown:make_mouse_down(parent_pt, 1)];
        CHECK_FALSE(navigated_to.empty());
        CHECK(navigated_to != "/alpha/beta/gamma");
        CHECK_FALSE(controller.pathEditingActive);

        [controller invalidate];
        window.contentView = nil;
        [window orderOut:nil];
        [window close];
        DrainMainQueueForTest();
    }
}

TEST_CASE(PREFIX "Surfaces async navigation errors, ignores cancellations/stale errors, and preserves draft")
{
    PathBarNavigationCompletion pending_completion;
    std::string last_requested;
    int cancel_count = 0;

    @autoreleasepool {
        [NSApplication sharedApplication];
        NCPanelPathBarController *const controller = [[NCPanelPathBarController alloc] init];
        NCPanelPathBarView *const bar_view = static_cast<NCPanelPathBarView *>(controller.view);
        controller.directoryContextProvider = [&]() -> std::optional<PanelPathContext> {
            return PanelPathContext{
                .verbose_full_path = "/remote/start/",
                .directory_path = "/remote/start/",
                .posix_path = "/remote/start",
            };
        };
        controller.pathEditContextProvider = [&]() -> std::optional<PathBarEditContext> {
            return PathBarEditContext{
                .home = "/Users/me",
                .cwd = "/remote/start",
                .is_native_fs = false,
            };
        };

        controller.navigateFromPathEditCallback =
            [&](const std::string &path, PathBarNavigationCompletion completion) -> PathBarNavigationCancel {
            last_requested = path;
            pending_completion = std::move(completion);
            return [&cancel_count] { ++cancel_count; };
        };

        [controller setDisplayPath:@"/remote/start"];

        // 1. Async remote error keeps editor open, preserves draft, records error message.
        [controller beginPathEditing];
        REQUIRE(controller.pathEditingActive);
        bar_view.editView.textField.stringValue = @"/remote/forbidden";
        [bar_view.editView control:bar_view.editView.textField
                          textView:[[NSTextView alloc] init]
               doCommandBySelector:@selector(insertNewline:)];
        CHECK(controller.pathEditingActive);
        CHECK(last_requested == "/remote/forbidden");
        REQUIRE(pending_completion != nullptr);

        pending_completion(std::unexpected(nc::Error{nc::Error::POSIX, EACCES}));
        CHECK(controller.pathEditingActive);
        CHECK([bar_view.editView.textField.stringValue isEqualToString:@"/remote/forbidden"]);
        CHECK(bar_view.editView.lastErrorMessage.length > 0);
        CHECK([bar_view.editView.lastErrorMessage containsString:@"/remote/forbidden"]);

        // 2. Subsequent valid retry succeeds and exits edit mode without cancelling the completed request.
        bar_view.editView.textField.stringValue = @"/remote/ok";
        [bar_view.editView control:bar_view.editView.textField
                          textView:[[NSTextView alloc] init]
               doCommandBySelector:@selector(insertNewline:)];
        CHECK(controller.pathEditingActive);
        CHECK(last_requested == "/remote/ok");
        pending_completion({});
        CHECK_FALSE(controller.pathEditingActive);
        CHECK(bar_view.editView.lastErrorMessage == nil);
        CHECK(cancel_count == 0);

        // 3. Cancellation (ECANCELED) is ignored silently while keeping editor open.
        [controller beginPathEditing];
        bar_view.editView.textField.stringValue = @"/remote/cancelled";
        [bar_view.editView control:bar_view.editView.textField
                          textView:[[NSTextView alloc] init]
               doCommandBySelector:@selector(insertNewline:)];
        REQUIRE(controller.pathEditingActive);
        pending_completion(std::unexpected(nc::Error{nc::Error::POSIX, ECANCELED}));
        CHECK(controller.pathEditingActive);
        CHECK(bar_view.editView.lastErrorMessage == nil);

        // 4. Stale error arriving after cancel is ignored and cancel callback runs once.
        PathBarNavigationCompletion stale_completion = std::move(pending_completion);
        CHECK([controller cancelPathEditingIfActive]);
        CHECK_FALSE(controller.pathEditingActive);
        CHECK(cancel_count == 0); // ECANCELED already terminated request 3.
        stale_completion(std::unexpected(nc::Error{nc::Error::POSIX, EIO}));
        CHECK_FALSE(controller.pathEditingActive);
        CHECK(bar_view.editView.lastErrorMessage == nil);

        [controller invalidate];
    }
    DrainMainQueueForTest();
}

TEST_CASE(PREFIX "Cancels pending remote navigation on Escape, Cancel button, focus loss, and supersede")
{
    std::string panel_path = "/remote/start";
    struct PendingCall {
        std::string path;
        PathBarNavigationCompletion completion;
        int cancels = 0;
    };
    std::vector<std::shared_ptr<PendingCall>> calls;

    @autoreleasepool {
        [NSApplication sharedApplication];
        NCPanelPathBarController *const controller = [[NCPanelPathBarController alloc] init];
        NCPanelPathBarView *const bar_view = static_cast<NCPanelPathBarView *>(controller.view);
        controller.directoryContextProvider = [&]() -> std::optional<PanelPathContext> {
            return PanelPathContext{
                .verbose_full_path = panel_path + "/",
                .directory_path = panel_path + "/",
                .posix_path = panel_path,
            };
        };
        controller.pathEditContextProvider = [&]() -> std::optional<PathBarEditContext> {
            return PathBarEditContext{
                .home = "/Users/me",
                .cwd = panel_path,
                .is_native_fs = false,
            };
        };

        controller.navigateFromPathEditCallback =
            [&](const std::string &path, PathBarNavigationCompletion completion) -> PathBarNavigationCancel {
            auto call = std::make_shared<PendingCall>();
            call->path = path;
            call->completion = std::move(completion);
            calls.push_back(call);
            return [call] { ++call->cancels; };
        };

        auto submit = [&](NSString *input) {
            bar_view.editView.textField.stringValue = input;
            [bar_view.editView control:bar_view.editView.textField
                              textView:[[NSTextView alloc] init]
                   doCommandBySelector:@selector(insertNewline:)];
        };

        [controller setDisplayPath:@"/remote/start"];

        // 1. Escape cancels in-flight request and ignores late success.
        [controller beginPathEditing];
        submit(@"/remote/escape");
        REQUIRE(calls.size() == 1);
        [bar_view.editView control:bar_view.editView.textField
                          textView:[[NSTextView alloc] init]
               doCommandBySelector:@selector(cancelOperation:)];
        CHECK(calls[0]->cancels == 1);
        CHECK_FALSE(controller.pathEditingActive);
        calls[0]->completion({});
        CHECK(panel_path == "/remote/start");

        // 2. Cancel button performClick: cancels in-flight request and ignores late success.
        [controller beginPathEditing];
        submit(@"/remote/button");
        REQUIRE(calls.size() == 2);
        [bar_view.editView.cancelButton performClick:nil];
        CHECK(calls[1]->cancels == 1);
        CHECK_FALSE(controller.pathEditingActive);
        calls[1]->completion({});
        CHECK(panel_path == "/remote/start");

        // 3. Focus loss cancels in-flight request and ignores late success.
        [controller beginPathEditing];
        submit(@"/remote/focus");
        REQUIRE(calls.size() == 3);
        NSNotification *const note = [NSNotification notificationWithName:NSControlTextDidEndEditingNotification
                                                                   object:bar_view.editView.textField];
        [bar_view.editView controlTextDidEndEditing:note];
        CHECK(calls[2]->cancels == 1);
        CHECK_FALSE(controller.pathEditingActive);
        calls[2]->completion({});
        CHECK(panel_path == "/remote/start");

        // 4. Superseded submission cancels the prior request while leaving the new one active.
        [controller beginPathEditing];
        submit(@"/remote/first");
        REQUIRE(calls.size() == 4);
        CHECK(calls[3]->cancels == 0);
        submit(@"/remote/second");
        REQUIRE(calls.size() == 5);
        CHECK(calls[3]->cancels == 1);
        CHECK(calls[4]->cancels == 0);
        CHECK(controller.pathEditingActive);
        calls[3]->completion({});
        CHECK(controller.pathEditingActive);
        CHECK(panel_path == "/remote/start");
        CHECK([controller cancelPathEditingIfActive]);
        CHECK(calls[4]->cancels == 1);

        [controller invalidate];
    }
    DrainMainQueueForTest();
}

@interface NCPathBarTestPanelControllerStub : NSObject
@property(nonatomic) uint64_t currentEpoch;
@property(nonatomic) uint64_t lastCancelledEpoch;
@property(nonatomic) int cancelCalls;
@property(nonatomic) bool rejectSync;
@property(nonatomic) std::string lastRequestedDirectory;
@property(nonatomic) std::shared_ptr<nc::panel::DirectoryChangeRequest> lastRequest;
@property(nonatomic, weak) id owningState;
- (const VFSHostPtr &)vfs;
- (void)setVfs:(VFSHostPtr)vfs;
- (std::expected<void, nc::Error>)GoToDirWithContext:(std::shared_ptr<nc::panel::DirectoryChangeRequest>)_context;
- (bool)cancelDirectoryChangeWithEpoch:(uint64_t)_epoch;
@end

@implementation NCPathBarTestPanelControllerStub {
    VFSHostPtr m_VFS;
}
@synthesize currentEpoch = _currentEpoch;
@synthesize lastCancelledEpoch = _lastCancelledEpoch;
@synthesize cancelCalls = _cancelCalls;
@synthesize rejectSync = _rejectSync;
@synthesize lastRequestedDirectory = _lastRequestedDirectory;
@synthesize lastRequest = _lastRequest;
@synthesize owningState = _owningState;

- (PanelController *)panelForEditedPath:(const DirectoryChangeRequest &)_request
{
    return reinterpret_cast<PanelController *>(self);
}

- (uint64_t)navigationEpoch
{
    return _currentEpoch;
}

- (id)state
{
    return _owningState;
}

- (const VFSHostPtr &)vfs
{
    return m_VFS;
}

- (void)setVfs:(VFSHostPtr)vfs
{
    m_VFS = std::move(vfs);
}

- (std::expected<void, nc::Error>)GoToDirWithContext:(std::shared_ptr<nc::panel::DirectoryChangeRequest>)_context
{
    const uint64_t epoch = ++_currentEpoch;
    if( _context && _context->LoadingResultEpoch )
        *_context->LoadingResultEpoch = epoch;
    if( _rejectSync )
        return std::unexpected(nc::Error{nc::Error::POSIX, EINVAL});
    _lastRequestedDirectory = _context ? _context->RequestedDirectory : std::string{};
    _lastRequest = std::move(_context);
    return {};
}

- (bool)cancelDirectoryChangeWithEpoch:(uint64_t)_epoch
{
    ++_cancelCalls;
    _lastCancelledEpoch = _epoch;
    if( _epoch == 0 || _currentEpoch != _epoch )
        return false;
    ++_currentEpoch;
    _lastRequest.reset();
    return true;
}
@end

TEST_CASE(PREFIX "StartPathBarDirectoryChange cancels only its submitted epoch and handles sync rejection")
{
    bool got_error = false;
    int64_t error_code = 0;
    @autoreleasepool {
        NCPathBarTestPanelControllerStub *const stub = [[NCPathBarTestPanelControllerStub alloc] init];
        const VFSHostPtr &dummy_host = VFSHost::DummyHost();
        [stub setVfs:dummy_host];
        PanelController *const panel = reinterpret_cast<PanelController *>(stub);

        // 1. Cancel cancels the exact submitted epoch and prevents a late listing install.
        auto cancel_first = StartPathBarDirectoryChange(panel, "/remote/slow", nullptr);
        REQUIRE(cancel_first != nullptr);
        REQUIRE(stub.lastRequest != nullptr);
        CHECK(stub.lastRequest->RequestedDirectory == "/remote/slow");
        CHECK(stub.lastRequest->VFS == dummy_host);
        CHECK(stub.lastRequest->PerformAsynchronous);
        CHECK(stub.lastRequest->InitiatedByUser);
        REQUIRE(stub.lastRequest->LoadingResultEpoch != nullptr);
        const uint64_t first_epoch = *stub.lastRequest->LoadingResultEpoch;
        CHECK(first_epoch == stub.currentEpoch);

        cancel_first();
        CHECK(stub.cancelCalls == 1);
        CHECK(stub.lastCancelledEpoch == first_epoch);
        CHECK(stub.currentEpoch != first_epoch);
        CHECK(stub.lastRequest == nullptr);

        // 2. Old cancel closure does not cancel a newer epoch.
        auto cancel_one = StartPathBarDirectoryChange(panel, "/remote/one", nullptr);
        REQUIRE(cancel_one != nullptr);
        auto cancel_two = StartPathBarDirectoryChange(panel, "/remote/two", nullptr);
        REQUIRE(cancel_two != nullptr);
        REQUIRE(stub.lastRequest != nullptr);
        const uint64_t second_epoch = *stub.lastRequest->LoadingResultEpoch;
        CHECK(second_epoch == stub.currentEpoch);

        cancel_one();
        CHECK(stub.currentEpoch == second_epoch);
        REQUIRE(stub.lastRequest != nullptr);
        CHECK(stub.lastRequest->RequestedDirectory == "/remote/two");

        cancel_two();
        CHECK(stub.currentEpoch != second_epoch);
        CHECK(stub.lastRequest == nullptr);

        // 3. Synchronous rejection notifies completion and returns an empty cancel closure.
        stub.rejectSync = true;
        auto cancel_bad =
            StartPathBarDirectoryChange(panel, "/remote/bad", [&](const std::expected<void, nc::Error> &result) {
                got_error = !result.has_value();
                if( !result )
                    error_code = result.error().Code();
            });
        CHECK(got_error);
        CHECK(error_code == EINVAL);
        CHECK(cancel_bad == nullptr);
    }
    DrainMainQueueForTest();
}

@interface NCPathEditTabStateStub : NSObject
@property(nonatomic, weak) PanelController *activePanelController;
@property(nonatomic, weak) PanelController *replacement;
@property(nonatomic) int activatedTabs;
@property(nonatomic) int closedTabs;
@end

@implementation NCPathEditTabStateStub
@synthesize activePanelController;
@synthesize replacement;
@synthesize activatedTabs;
@synthesize closedTabs;

- (PanelController *)openUnlockedTabFromController:(PanelController *) [[maybe_unused]] _original
                                          activate:(bool)_activate
{
    if( _activate )
        [self ActivatePanelByController:self.replacement];
    return self.replacement;
}

- (PanelController *)leftPanelController
{
    return self.activePanelController;
}

- (PanelController *)rightPanelController
{
    return nil;
}

- (bool)isLeftController:(PanelController *)_panel
{
    return _panel == self.activePanelController || _panel == self.replacement;
}

- (bool)isRightController:(PanelController *) [[maybe_unused]] _panel
{
    return false;
}

- (void)ActivatePanelByController:(PanelController *)_panel
{
    self.activePanelController = _panel;
    ++activatedTabs;
}

- (void)closeTabForController:(PanelController *)_panel
{
    if( _panel == self.replacement )
        ++closedTabs;
}
@end

@interface NCPathEditLockedPanel : PanelController
@property(nonatomic, weak) NCPathEditTabStateStub *mockState;
@end

@implementation NCPathEditLockedPanel
@synthesize mockState;

- (MainWindowFilePanelState *)state
{
    return reinterpret_cast<MainWindowFilePanelState *>(self.mockState);
}
@end

TEST_CASE(PREFIX "an unavailable path on a locked tab keeps its editor and draft")
{
    RaceTestDirectoryAccessProvider access;
    const auto host = std::make_shared<RaceTestVFSHost>();
    @autoreleasepool {
        [NSApplication sharedApplication];
        NCPathEditLockedPanel *const original = [[NCPathEditLockedPanel alloc] initWithDirectoryAccessProvider:access];
        REQUIRE(LoadInitialSyncDirectory(original, host, "/remote/original").has_value());
        original.locationLocked = true;
        NCPathBarTestPanelControllerStub *const tab = [[NCPathBarTestPanelControllerStub alloc] init];
        NCPathEditTabStateStub *const state = [[NCPathEditTabStateStub alloc] init];
        state.activePanelController = original;
        state.replacement = reinterpret_cast<PanelController *>(tab);
        original.mockState = state;
        tab.owningState = state;

        NCPanelPathBarController *const editor = [[NCPanelPathBarController alloc] init];
        NCPanelPathBarView *const bar = static_cast<NCPanelPathBarView *>(editor.view);
        editor.directoryContextProvider = [] {
            return std::optional{PanelPathContext{
                .verbose_full_path = "/remote/original/",
                .directory_path = "/remote/original/",
                .posix_path = "/remote/original",
            }};
        };
        editor.pathEditContextProvider = [] {
            return std::optional{PathBarEditContext{.home = "/", .cwd = "/remote/original", .is_native_fs = false}};
        };
        editor.navigateFromPathEditCallback = [original](const std::string &_path, PathBarNavigationCompletion _done) {
            return StartPathBarDirectoryChange(original, _path, std::move(_done));
        };
        [editor setDisplayPath:@"/remote/original"];
        [editor beginPathEditing];
        REQUIRE(editor.pathEditingActive);
        bar.editView.textField.stringValue = @"/remote/missing";
        const auto commit = [&] {
            [bar.editView control:bar.editView.textField
                           textView:[[NSTextView alloc] init]
                doCommandBySelector:@selector(insertNewline:)];
        };
        commit();
        REQUIRE(tab.lastRequest);
        CHECK(state.activePanelController == original);
        CHECK(state.activatedTabs == 0);
        tab.lastRequest->LoadingResultCallback(std::unexpected(nc::Error{nc::Error::POSIX, ENOENT}));
        CHECK(state.closedTabs == 1);
        CHECK(editor.pathEditingActive);
        CHECK([bar.editView.textField.stringValue isEqualToString:@"/remote/missing"]);
        CHECK([bar.editView.lastErrorMessage containsString:@"/remote/missing"]);

        bar.editView.textField.stringValue = @"/remote/available";
        commit();
        REQUIRE(tab.lastRequest->RequestedDirectory == "/remote/available");
        tab.lastRequest->LoadingResultCallback({});
        CHECK_FALSE(editor.pathEditingActive);
        CHECK(state.activatedTabs == 1);
        CHECK(state.activePanelController == state.replacement);
        CHECK(original.currentDirectoryPath == "/remote/original/");
    }
}

TEST_CASE(PREFIX "an archive password prompt checks cancellation on the main queue")
{
    const auto checked = std::make_shared<std::atomic<bool>>(false);
    const auto completed = std::make_shared<std::atomic<bool>>(false);
    const auto prompt_accepted = std::make_shared<std::atomic<bool>>(true);
    // Not the background queue: on a busy machine its work can start later than the wait below allows.
    dispatch_to_default([checked, completed, prompt_accepted] {
        std::string password;
        prompt_accepted->store(RunAskForPasswordModalWindow("cancelled archive", password, [checked] {
            checked->store(nc::dispatch_is_main_queue());
            return true;
        }));
        completed->store(true);
    });
    REQUIRE(WaitForMainQueueCondition([&] { return completed->load(); }, std::chrono::seconds(10)));
    CHECK(checked->load());
    CHECK_FALSE(prompt_accepted->load());
}

TEST_CASE(PREFIX "keeps a locked tab in place if navigation cannot open a new tab")
{
    const bool loaded = GENERATE(true, false);
    RaceTestDirectoryAccessProvider access;
    const auto host = std::make_shared<RaceTestVFSHost>();
    @autoreleasepool {
        PanelController *const panel = [[PanelController alloc] initWithDirectoryAccessProvider:access];
        if( loaded )
            REQUIRE(LoadInitialSyncDirectory(panel, host, "/remote/original").has_value());
        const auto initial_path = panel.currentDirectoryPath;
        const auto epoch = panel.navigationEpoch;
        panel.locationLocked = true;
        CHECK([panel panelForUserListingReplacement] == nil);
        nc::panel::actions::GoToApplicationsFolder{}.Perform(panel, nil);
        nc::panel::actions::GoToUtilitiesFolder{}.Perform(panel, nil);

        const auto request = std::make_shared<DirectoryChangeRequest>();
        request->RequestedDirectory = "/remote/other";
        request->VFS = host;
        request->InitiatedByUser = true;
        request->PerformAsynchronous = false;
        int callback_count = 0;
        request->LoadingResultCallback = [&](const std::expected<void, nc::Error> &_result) {
            ++callback_count;
            CHECK(_result == std::unexpected(nc::Error{nc::Error::POSIX, ECANCELED}));
        };
        CHECK([panel GoToDirWithContext:request] == std::unexpected(nc::Error{nc::Error::POSIX, ECANCELED}));
        CHECK(callback_count == 1);
        CHECK(panel.navigationEpoch == epoch);
        CHECK(panel.currentDirectoryPath == initial_path);
    }
    DrainMainQueueForTest();
}

TEST_CASE(PREFIX "a background load can use the main queue after its tab releases the panel")
{
    RaceTestDirectoryAccessProvider access;
    auto gate = std::make_shared<SyncGate>();
    auto ran_on_main = std::make_shared<std::atomic<bool>>(false);
    @autoreleasepool {
        PanelController *panel = [[PanelController alloc] initWithDirectoryAccessProvider:access];
        __weak PanelController *const weak_panel = panel;
        [panel commitCancelableLoadingTask:[gate, ran_on_main](const std::function<bool()> &) {
            gate->MarkEntered();
            if( gate->WaitUntilReleased() )
                dispatch_sync(dispatch_get_main_queue(), [ran_on_main] { ran_on_main->store(true); });
        }];
        REQUIRE(gate->WaitUntilEntered());
        panel = nil;
        CHECK(weak_panel != nil);
        gate->Release();
        REQUIRE(WaitForMainQueueCondition([&] { return weak_panel == nil; }));
        CHECK(ran_on_main->load());
    }
}

@interface NCDirectoryFocusTestPanel : PanelController
@property(nonatomic) bool fulfilledFocusRequest;
@end

@implementation NCDirectoryFocusTestPanel
@synthesize fulfilledFocusRequest;

- (bool)checkAgainstRequestedFocusing
{
    const bool fulfilled = [super checkAgainstRequestedFocusing];
    if( fulfilled )
        self.fulfilledFocusRequest = true;
    return fulfilled;
}
@end

TEST_CASE(PREFIX "Refresh retries an unavailable saved locked folder in its tab")
{
    RaceTestDirectoryAccessProvider access;
    auto host = std::make_shared<RaceTestVFSHost>();
    auto record = std::make_shared<CompletionRecord>();
    std::atomic<bool> available = false;
    const PersistentLocation saved{.hosts = {}, .path = "/remote/locked"};
    @autoreleasepool {
        PanelController *const panel = [[PanelController alloc] initWithDirectoryAccessProvider:access];
        const auto cleanup = at_scope_end([&] {
            [panel CancelBackgroundOperations];
            [panel waitForBackgroundLoading];
            DrainMainQueueForTest();
        });
        const std::weak_ptr<RaceTestVFSHost> weak_host = host;
        host->on_fetch = [&available, weak_host](std::string_view _path,
                                                 unsigned long,
                                                 const VFSCancelChecker &) -> std::expected<VFSListingPtr, nc::Error> {
            if( !available.load() )
                return std::unexpected(nc::Error{nc::Error::POSIX, ENOENT});
            return BuildTestListing(weak_host.lock(), _path);
        };
        __weak PanelController *const weak_panel = panel;
        const auto load = [weak_panel, host, saved, record] {
            const auto request = std::make_shared<DirectoryChangeRequest>();
            request->VFS = host;
            request->RequestedDirectory = saved.path;
            request->LoadingResultCallback = CompletionRecord::MakeCallback(record);
            [weak_panel GoToDirWithContext:request];
        };
        panel.locationLocked = true;
        [panel setDeferredInitialLoad:load location:saved];
        [panel setInitialLocationRetry:load];
        [panel triggerDeferredInitialLoadIfNeeded];
        REQUIRE(WaitForMainQueueCondition([&] { return record->called.load() && !panel.isLoadingListing; }));
        CHECK(record->error_code.load() == ENOENT);
        REQUIRE(panel.locationLocked);
        REQUIRE_FALSE(panel.data.IsLoaded());
        REQUIRE(panel.pendingInitialLocation);
        CHECK(panel.pendingInitialLocation->path == saved.path);

        available.store(true);
        [panel forceRefreshPanel];
        REQUIRE(WaitForMainQueueCondition([&] { return panel.data.IsLoaded(); }));
        CHECK(panel.currentDirectoryPath == saved.path + "/");
        CHECK(panel.locationLocked);
        CHECK_FALSE(panel.pendingInitialLocation);
    }
}

TEST_CASE(PREFIX "Directory navigation focuses a requested file in a later listing chunk")
{
    RaceTestDirectoryAccessProvider access;
    auto host = std::make_shared<RaceTestVFSHost>();
    auto gate = std::make_shared<SyncGate>();
    @autoreleasepool {
        NCDirectoryFocusTestPanel *const panel =
            [[NCDirectoryFocusTestPanel alloc] initWithDirectoryAccessProvider:access];
        const auto cleanup = at_scope_end([&] {
            gate->Release();
            [panel CancelBackgroundOperations];
            [panel waitForBackgroundLoading];
            DrainMainQueueForTest();
        });
        const std::weak_ptr<RaceTestVFSHost> weak_host = host;
        host->on_incremental =
            [gate,
             weak_host](std::string_view _path,
                        unsigned long,
                        const VFSCancelChecker &,
                        const VFSHost::DirectoryListingChunkHandler &_on_chunk) -> std::expected<void, nc::Error> {
            const auto vfs = weak_host.lock();
            if( !_on_chunk(BuildTestListing(vfs, _path)) )
                return std::unexpected(nc::Error{nc::Error::POSIX, ECANCELED});
            gate->MarkEntered();
            if( gate->WaitUntilReleased() && _on_chunk(BuildTestListing(vfs, _path, "reveal.txt")) )
                return {};
            return std::unexpected(nc::Error{nc::Error::POSIX, ECANCELED});
        };
        auto request = std::make_shared<DirectoryChangeRequest>();
        request->VFS = host;
        request->RequestedDirectory = "/remote/chunked";
        request->RequestFocusedEntry = "reveal.txt";
        request->InitiatedByUser = true;
        REQUIRE([panel GoToDirWithContext:request]);
        REQUIRE(gate->WaitUntilEntered());
        REQUIRE(WaitForMainQueueCondition([&] { return panel.data.IsLoaded(); }));
        CHECK(panel.data.RawIndexForName("reveal.txt") < 0);
        gate->Release();
        REQUIRE(WaitForMainQueueCondition([&] { return !panel.isLoadingListing; }));
        REQUIRE(panel.data.SortedIndexForName("reveal.txt") >= 0);
        CHECK(panel.fulfilledFocusRequest);
    }
}

TEST_CASE(PREFIX "PanelController cancel prevents late install after blocking fetch ignoring canceller")
{
    RaceTestDirectoryAccessProvider access;
    auto host = std::make_shared<RaceTestVFSHost>();
    auto gate = std::make_shared<SyncGate>();
    auto record = std::make_shared<CompletionRecord>();

    @autoreleasepool {
        PanelController *const panel = [[PanelController alloc] initWithDirectoryAccessProvider:access];
        const auto cleanup = at_scope_end([&] {
            gate->Release();
            [panel CancelBackgroundOperations];
            [panel waitForBackgroundLoading];
            host->on_fetch = nullptr;
            host->on_incremental = nullptr;
            access.on_has_access = nullptr;
            access.on_request_access = nullptr;
            DrainMainQueueForTest();
        });

        REQUIRE(LoadInitialSyncDirectory(panel, host, "/remote/start").has_value());
        REQUIRE(panel.currentDirectoryPath == "/remote/start/");
        REQUIRE(panel.dataGeneration == 1);

        const std::weak_ptr<RaceTestVFSHost> weak_host = host;
        host->on_fetch =
            [gate, weak_host](std::string_view _path,
                              unsigned long /*_flags*/,
                              const VFSCancelChecker & /*_cancel_checker*/) -> std::expected<VFSListingPtr, nc::Error> {
            gate->MarkEntered();
            (void)gate->WaitUntilReleased();
            return BuildTestListing(weak_host.lock(), _path);
        };

        auto cancel = StartPathBarDirectoryChange(panel, "/remote/slow", CompletionRecord::MakeCallback(record));
        REQUIRE(cancel != nullptr);
        REQUIRE(gate->WaitUntilEntered());

        cancel();
        gate->Release();

        REQUIRE(WaitForMainQueueCondition([&] { return !panel.isDoingBackgroundLoading && record->called.load(); }));
        DrainMainQueueForTest();

        CHECK(panel.currentDirectoryPath == "/remote/start/");
        CHECK(panel.dataGeneration == 1);
        CHECK_FALSE(record->ok.load());
        CHECK(record->error_code.load() == ECANCELED);
    }
}

TEST_CASE(PREFIX "PanelController cancel prevents already-queued first chunk from installing")
{
    RaceTestDirectoryAccessProvider access;
    auto host = std::make_shared<RaceTestVFSHost>();
    auto gate = std::make_shared<SyncGate>();
    auto chunk_accepted = std::make_shared<std::atomic<bool>>(false);
    auto record = std::make_shared<CompletionRecord>();

    @autoreleasepool {
        PanelController *const panel = [[PanelController alloc] initWithDirectoryAccessProvider:access];
        const auto cleanup = at_scope_end([&] {
            gate->Release();
            [panel CancelBackgroundOperations];
            [panel waitForBackgroundLoading];
            host->on_fetch = nullptr;
            host->on_incremental = nullptr;
            access.on_has_access = nullptr;
            access.on_request_access = nullptr;
            DrainMainQueueForTest();
        });

        REQUIRE(LoadInitialSyncDirectory(panel, host, "/remote/start").has_value());
        REQUIRE(panel.currentDirectoryPath == "/remote/start/");
        REQUIRE(panel.dataGeneration == 1);

        const std::weak_ptr<RaceTestVFSHost> weak_host = host;
        host->on_incremental =
            [gate, weak_host, chunk_accepted](
                std::string_view _path,
                unsigned long /*_flags*/,
                const VFSCancelChecker & /*_cancel_checker*/,
                const VFSHost::DirectoryListingChunkHandler &_on_chunk) -> std::expected<void, nc::Error> {
            chunk_accepted->store(_on_chunk(BuildTestListing(weak_host.lock(), _path)));
            gate->MarkEntered();
            (void)gate->WaitUntilReleased();
            return {};
        };

        auto cancel = StartPathBarDirectoryChange(panel, "/remote/chunked", CompletionRecord::MakeCallback(record));
        REQUIRE(cancel != nullptr);
        REQUIRE(gate->WaitUntilEntered());

        // Cancel on the main thread before draining the already-queued first-chunk install block.
        cancel();
        gate->Release();

        REQUIRE(WaitForMainQueueCondition([&] { return !panel.isDoingBackgroundLoading && record->called.load(); }));
        DrainMainQueueForTest();

        CHECK(chunk_accepted->load());
        CHECK(panel.currentDirectoryPath == "/remote/start/");
        CHECK(panel.dataGeneration == 1);
        CHECK_FALSE(record->ok.load());
        CHECK(record->error_code.load() == ECANCELED);
    }
}

TEST_CASE(PREFIX "PanelController cancel after worker queued both first chunk and success reports ECANCELED")
{
    RaceTestDirectoryAccessProvider access;
    auto host = std::make_shared<RaceTestVFSHost>();
    auto record = std::make_shared<CompletionRecord>();

    @autoreleasepool {
        PanelController *const panel = [[PanelController alloc] initWithDirectoryAccessProvider:access];
        const auto cleanup = at_scope_end([&] {
            [panel CancelBackgroundOperations];
            [panel waitForBackgroundLoading];
            host->on_fetch = nullptr;
            host->on_incremental = nullptr;
            access.on_has_access = nullptr;
            access.on_request_access = nullptr;
            DrainMainQueueForTest();
        });

        REQUIRE(LoadInitialSyncDirectory(panel, host, "/remote/start").has_value());
        REQUIRE(panel.currentDirectoryPath == "/remote/start/");
        REQUIRE(panel.dataGeneration == 1);

        auto cancel = StartPathBarDirectoryChange(panel, "/remote/finished", CompletionRecord::MakeCallback(record));
        REQUIRE(cancel != nullptr);

        // Wait without pumping CFRunLoop so both the first-chunk install and success callback remain queued.
        const auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(2);
        while( panel.isDoingBackgroundLoading && std::chrono::steady_clock::now() < deadline )
            std::this_thread::sleep_for(std::chrono::milliseconds(1));
        REQUIRE_FALSE(panel.isDoingBackgroundLoading);

        cancel();
        DrainMainQueueForTest();

        CHECK(panel.currentDirectoryPath == "/remote/start/");
        CHECK(panel.dataGeneration == 1);
        CHECK(record->called.load());
        CHECK_FALSE(record->ok.load());
        CHECK(record->error_code.load() == ECANCELED);
    }
}

TEST_CASE(PREFIX "PanelController cancel during access probe skips fetch and reports ECANCELED")
{
    RaceTestDirectoryAccessProvider access;
    auto host = std::make_shared<RaceTestVFSHost>();
    auto gate = std::make_shared<SyncGate>();
    auto record = std::make_shared<CompletionRecord>();

    @autoreleasepool {
        PanelController *const panel = [[PanelController alloc] initWithDirectoryAccessProvider:access];
        const auto cleanup = at_scope_end([&] {
            gate->Release();
            [panel CancelBackgroundOperations];
            [panel waitForBackgroundLoading];
            host->on_fetch = nullptr;
            host->on_incremental = nullptr;
            access.on_has_access = nullptr;
            access.on_request_access = nullptr;
            DrainMainQueueForTest();
        });

        REQUIRE(LoadInitialSyncDirectory(panel, host, "/remote/start").has_value());
        REQUIRE(panel.currentDirectoryPath == "/remote/start/");
        REQUIRE(panel.dataGeneration == 1);
        host->fetch_calls.store(0);

        access.on_has_access =
            [gate](PanelController * /*_panel*/, const std::string &_directory_path, VFSHost & /*_host*/) {
                if( _directory_path == "/remote/gated" ) {
                    gate->MarkEntered();
                    (void)gate->WaitUntilReleased();
                }
                return true;
            };

        auto cancel = StartPathBarDirectoryChange(panel, "/remote/gated", CompletionRecord::MakeCallback(record));
        REQUIRE(cancel != nullptr);
        REQUIRE(gate->WaitUntilEntered());

        cancel();
        gate->Release();

        REQUIRE(WaitForMainQueueCondition([&] { return !panel.isDoingBackgroundLoading && record->called.load(); }));
        DrainMainQueueForTest();

        CHECK(host->fetch_calls.load() == 0);
        CHECK(panel.currentDirectoryPath == "/remote/start/");
        CHECK(panel.dataGeneration == 1);
        CHECK_FALSE(record->ok.load());
        CHECK(record->error_code.load() == ECANCELED);
    }
}

TEST_CASE(PREFIX "PanelController access probe denial reports ECANCELED when cancelled and EPERM otherwise")
{
    RaceTestDirectoryAccessProvider access;
    auto host = std::make_shared<RaceTestVFSHost>();
    auto gate = std::make_shared<SyncGate>();
    auto cancelled_record = std::make_shared<CompletionRecord>();
    auto denied_record = std::make_shared<CompletionRecord>();
    auto post_cancel_bg_record = std::make_shared<CompletionRecord>();
    auto post_cancel_epoch_record = std::make_shared<CompletionRecord>();

    @autoreleasepool {
        PanelController *const panel = [[PanelController alloc] initWithDirectoryAccessProvider:access];
        const auto cleanup = at_scope_end([&] {
            gate->Release();
            [panel CancelBackgroundOperations];
            [panel waitForBackgroundLoading];
            host->on_fetch = nullptr;
            host->on_incremental = nullptr;
            access.on_has_access = nullptr;
            access.on_request_access = nullptr;
            DrainMainQueueForTest();
        });

        REQUIRE(LoadInitialSyncDirectory(panel, host, "/remote/start").has_value());
        REQUIRE(panel.currentDirectoryPath == "/remote/start/");
        REQUIRE(panel.dataGeneration == 1);
        host->fetch_calls.store(0);

        access.on_has_access =
            [gate](PanelController * /*_panel*/, const std::string &_directory_path, VFSHost & /*_host*/) {
                if( _directory_path == "/remote/denied_cancelled" ) {
                    gate->MarkEntered();
                    (void)gate->WaitUntilReleased();
                    return false;
                }
                if( _directory_path == "/remote/denied" )
                    return false;
                return true;
            };
        access.on_request_access = [](PanelController * /*_panel*/,
                                      const std::string & /*_directory_path*/,
                                      VFSHost & /*_host*/) { return false; };

        auto cancel = StartPathBarDirectoryChange(
            panel, "/remote/denied_cancelled", CompletionRecord::MakeCallback(cancelled_record));
        REQUIRE(cancel != nullptr);
        REQUIRE(gate->WaitUntilEntered());

        cancel();
        gate->Release();
        [panel waitForBackgroundLoading];
        DrainMainQueueForTest();

        CHECK(host->fetch_calls.load() == 0);
        CHECK(panel.currentDirectoryPath == "/remote/start/");
        CHECK(cancelled_record->called.load());
        CHECK_FALSE(cancelled_record->ok.load());
        CHECK(cancelled_record->error_code.load() == ECANCELED);

        auto denied_cancel =
            StartPathBarDirectoryChange(panel, "/remote/denied", CompletionRecord::MakeCallback(denied_record));
        REQUIRE(denied_cancel != nullptr);
        [panel waitForBackgroundLoading];
        DrainMainQueueForTest();

        CHECK(host->fetch_calls.load() == 0);
        CHECK(panel.currentDirectoryPath == "/remote/start/");
        CHECK(denied_record->called.load());
        CHECK_FALSE(denied_record->ok.load());
        CHECK(denied_record->error_code.load() == EPERM);

        // CancelBackgroundOperations after denial is queued (before main-queue delivery) delivers ECANCELED.
        auto wait_worker_done = [&] {
            const auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(2);
            while( panel.isDoingBackgroundLoading && std::chrono::steady_clock::now() < deadline )
                std::this_thread::sleep_for(std::chrono::milliseconds(1));
            return !panel.isDoingBackgroundLoading;
        };

        auto bg_cancel =
            StartPathBarDirectoryChange(panel, "/remote/denied", CompletionRecord::MakeCallback(post_cancel_bg_record));
        REQUIRE(bg_cancel != nullptr);
        REQUIRE(wait_worker_done());
        [panel CancelBackgroundOperations];
        DrainMainQueueForTest();

        CHECK(host->fetch_calls.load() == 0);
        CHECK(panel.currentDirectoryPath == "/remote/start/");
        CHECK(post_cancel_bg_record->called.load());
        CHECK_FALSE(post_cancel_bg_record->ok.load());
        CHECK(post_cancel_bg_record->error_code.load() == ECANCELED);

        // cancelDirectoryChangeWithEpoch: after denial is queued (before main-queue delivery) delivers ECANCELED.
        auto epoch_cancel = StartPathBarDirectoryChange(
            panel, "/remote/denied", CompletionRecord::MakeCallback(post_cancel_epoch_record));
        REQUIRE(epoch_cancel != nullptr);
        REQUIRE(wait_worker_done());
        epoch_cancel();
        DrainMainQueueForTest();

        CHECK(host->fetch_calls.load() == 0);
        CHECK(panel.currentDirectoryPath == "/remote/start/");
        CHECK(post_cancel_epoch_record->called.load());
        CHECK_FALSE(post_cancel_epoch_record->ok.load());
        CHECK(post_cancel_epoch_record->error_code.load() == ECANCELED);
    }
}

TEST_CASE(PREFIX "PanelController rejects stale navigationEpoch even when loading queue is not stopped")
{
    RaceTestDirectoryAccessProvider access;
    auto host = std::make_shared<RaceTestVFSHost>();
    auto record = std::make_shared<CompletionRecord>();

    @autoreleasepool {
        PanelController *const panel = [[PanelController alloc] initWithDirectoryAccessProvider:access];
        const auto cleanup = at_scope_end([&] {
            [panel CancelBackgroundOperations];
            [panel waitForBackgroundLoading];
            host->on_fetch = nullptr;
            host->on_incremental = nullptr;
            access.on_has_access = nullptr;
            access.on_request_access = nullptr;
            DrainMainQueueForTest();
        });

        REQUIRE(LoadInitialSyncDirectory(panel, host, "/remote/start").has_value());
        REQUIRE(panel.currentDirectoryPath == "/remote/start/");
        REQUIRE(panel.dataGeneration == 1);
        host->fetch_calls.store(0);

        const uint64_t stale_epoch = [panel beginNavigationEpoch];
        const uint64_t newer_epoch = [panel beginNavigationEpoch];
        REQUIRE(newer_epoch != stale_epoch);

        auto req = std::make_shared<DirectoryChangeRequest>();
        req->RequestedDirectory = "/remote/stale";
        req->VFS = host;
        req->PerformAsynchronous = false;
        req->InitiatedByUser = true;
        req->LoadingResultCallback = CompletionRecord::MakeCallback(record);

        const auto rc = [panel doGoToDirWithContext:req
            sortMode:nc::panel::data::SortMode {}
            hardFilter:nc::panel::data::HardFilter {}
            softFilter:nc::panel::data::TextualFilter::NoFilter()
            previousListing:nullptr
            navigationEpoch:stale_epoch
            cancelEpoch:[panel currentDirectoryLoadCancelEpoch]];
        DrainMainQueueForTest();

        CHECK_FALSE(rc.has_value());
        if( !rc )
            CHECK(rc.error().Code() == ECANCELED);
        CHECK(host->fetch_calls.load() == 0);
        CHECK(panel.currentDirectoryPath == "/remote/start/");
        CHECK(panel.dataGeneration == 1);
        CHECK(record->called.load());
        CHECK_FALSE(record->ok.load());
        CHECK(record->error_code.load() == ECANCELED);
    }
}

TEST_CASE(PREFIX "PanelController cancels pending request before and after it starts behind active load")
{
    SECTION("Cancelled while still pending behind active slow load")
    {
        RaceTestDirectoryAccessProvider access;
        auto host = std::make_shared<RaceTestVFSHost>();
        auto gate_a = std::make_shared<SyncGate>();
        auto b_fetch_calls = std::make_shared<std::atomic<int>>(0);
        auto record_a = std::make_shared<CompletionRecord>();
        auto record_b = std::make_shared<CompletionRecord>();

        @autoreleasepool {
            PanelController *const panel = [[PanelController alloc] initWithDirectoryAccessProvider:access];
            const auto cleanup = at_scope_end([&] {
                gate_a->Release();
                [panel CancelBackgroundOperations];
                [panel waitForBackgroundLoading];
                host->on_fetch = nullptr;
                host->on_incremental = nullptr;
                access.on_has_access = nullptr;
                access.on_request_access = nullptr;
                DrainMainQueueForTest();
            });

            REQUIRE(LoadInitialSyncDirectory(panel, host, "/remote/start").has_value());
            REQUIRE(panel.currentDirectoryPath == "/remote/start/");
            REQUIRE(panel.dataGeneration == 1);

            const std::weak_ptr<RaceTestVFSHost> weak_host = host;
            host->on_fetch =
                [gate_a, weak_host, b_fetch_calls](
                    std::string_view _path,
                    unsigned long /*_flags*/,
                    const VFSCancelChecker & /*_cancel_checker*/) -> std::expected<VFSListingPtr, nc::Error> {
                if( _path == "/remote/a" ) {
                    gate_a->MarkEntered();
                    (void)gate_a->WaitUntilReleased();
                }
                else if( _path == "/remote/b" ) {
                    b_fetch_calls->fetch_add(1);
                }
                return BuildTestListing(weak_host.lock(), _path);
            };

            auto cancel_a = StartPathBarDirectoryChange(panel, "/remote/a", CompletionRecord::MakeCallback(record_a));
            REQUIRE(cancel_a != nullptr);
            REQUIRE(gate_a->WaitUntilEntered());

            auto cancel_b = StartPathBarDirectoryChange(panel, "/remote/b", CompletionRecord::MakeCallback(record_b));
            REQUIRE(cancel_b != nullptr);
            cancel_b();

            CHECK(record_b->called.load());
            CHECK_FALSE(record_b->ok.load());
            CHECK(record_b->error_code.load() == ECANCELED);

            gate_a->Release();
            REQUIRE(
                WaitForMainQueueCondition([&] { return !panel.isDoingBackgroundLoading && record_a->called.load(); }));
            DrainMainQueueForTest();

            CHECK(b_fetch_calls->load() == 0);
            CHECK(panel.currentDirectoryPath == "/remote/start/");
            CHECK(panel.dataGeneration == 1);
            CHECK_FALSE(record_a->ok.load());
            CHECK(record_a->error_code.load() == ECANCELED);
        }
    }

    SECTION("Original cancel closure cancels pending request after it launches")
    {
        RaceTestDirectoryAccessProvider access;
        auto host = std::make_shared<RaceTestVFSHost>();
        auto gate_a = std::make_shared<SyncGate>();
        auto gate_b = std::make_shared<SyncGate>();
        auto record_a = std::make_shared<CompletionRecord>();
        auto record_b = std::make_shared<CompletionRecord>();

        @autoreleasepool {
            PanelController *const panel = [[PanelController alloc] initWithDirectoryAccessProvider:access];
            const auto cleanup = at_scope_end([&] {
                gate_a->Release();
                gate_b->Release();
                [panel CancelBackgroundOperations];
                [panel waitForBackgroundLoading];
                host->on_fetch = nullptr;
                host->on_incremental = nullptr;
                access.on_has_access = nullptr;
                access.on_request_access = nullptr;
                DrainMainQueueForTest();
            });

            REQUIRE(LoadInitialSyncDirectory(panel, host, "/remote/start").has_value());
            REQUIRE(panel.currentDirectoryPath == "/remote/start/");
            REQUIRE(panel.dataGeneration == 1);

            const std::weak_ptr<RaceTestVFSHost> weak_host = host;
            host->on_fetch =
                [gate_a, gate_b, weak_host](
                    std::string_view _path,
                    unsigned long /*_flags*/,
                    const VFSCancelChecker & /*_cancel_checker*/) -> std::expected<VFSListingPtr, nc::Error> {
                if( _path == "/remote/a" ) {
                    gate_a->MarkEntered();
                    (void)gate_a->WaitUntilReleased();
                }
                else if( _path == "/remote/b" ) {
                    gate_b->MarkEntered();
                    (void)gate_b->WaitUntilReleased();
                }
                return BuildTestListing(weak_host.lock(), _path);
            };

            auto cancel_a = StartPathBarDirectoryChange(panel, "/remote/a", CompletionRecord::MakeCallback(record_a));
            REQUIRE(cancel_a != nullptr);
            REQUIRE(gate_a->WaitUntilEntered());

            auto cancel_b = StartPathBarDirectoryChange(panel, "/remote/b", CompletionRecord::MakeCallback(record_b));
            REQUIRE(cancel_b != nullptr);

            // Let A finish so startPendingDirectoryLoadIfPossible launches B and updates *req_epoch.
            gate_a->Release();
            REQUIRE(WaitForMainQueueCondition([&] { return gate_b->IsEntered(); }));

            cancel_b();
            gate_b->Release();

            REQUIRE(WaitForMainQueueCondition(
                [&] { return !panel.isDoingBackgroundLoading && record_a->called.load() && record_b->called.load(); }));
            DrainMainQueueForTest();

            CHECK(panel.currentDirectoryPath == "/remote/start/");
            CHECK(panel.dataGeneration == 1);
            CHECK_FALSE(record_a->ok.load());
            CHECK(record_a->error_code.load() == ECANCELED);
            CHECK_FALSE(record_b->ok.load());
            CHECK(record_b->error_code.load() == ECANCELED);
        }
    }
}

TEST_CASE(PREFIX "SFTPHost canonicalizes dot segments via RealPath and keeps Go Up consistent")
{
    RaceTestDirectoryAccessProvider access;
    auto session = std::make_shared<FakeSFTPSession>();
    auto sftp_host = std::make_shared<FakeSFTPHost>(session);

    @autoreleasepool {
        PanelController *const panel = [[PanelController alloc] initWithDirectoryAccessProvider:access];
        const auto cleanup = at_scope_end([&] {
            [panel CancelBackgroundOperations];
            [panel waitForBackgroundLoading];
            session->SetRealPathHandler(nullptr);
            access.on_has_access = nullptr;
            access.on_request_access = nullptr;
            DrainMainQueueForTest();
        });

        const auto policy = PathBarDotSegmentPolicyForHost(sftp_host.get());
        REQUIRE(policy == PathBarDotSegmentPolicy::PreserveForHost);

        session->SetRealPathHandler([](std::string_view _path) -> std::expected<std::string, nc::Error> {
            if( _path == "/home/me/child/.." )
                return std::string{"/home/me"};
            if( _path == "/home/me/link/.." )
                return std::string{"/srv/team"};
            if( _path == "/dir/.." )
                return std::string{"/"};
            return std::unexpected(nc::Error{nc::Error::POSIX, ENOENT});
        });

        // 1. Absolute `..` resolves to `/home/me/` so Go Up goes to `/home/`, not `/home/me/child/`.
        REQUIRE(LoadInitialSyncDirectory(panel, sftp_host, "/home/me/child/").has_value());
        REQUIRE(panel.currentDirectoryPath == "/home/me/child/");
        const auto abs_parsed =
            ResolvePathBarEditInput("/home/me/child/..", "/Users/alice", panel.currentDirectoryPath, false, policy);
        REQUIRE(abs_parsed.valid);
        const auto abs_target = ResolveNavigablePathBarTarget(abs_parsed.resolved_path, false);
        REQUIRE(abs_target.has_value());
        CHECK(*abs_target == "/home/me/child/..");

        REQUIRE(LoadInitialSyncDirectory(panel, sftp_host, *abs_target).has_value());
        CHECK(panel.currentDirectoryPath == "/home/me/");
        CHECK(session->OpenedDirs().back() == "/home/me");
        CHECK(ListingHasEntry(panel.data.Listing(), ".."));
        CHECK(session->real_path_calls.load() == 1);
        REQUIRE(nc::panel::actions::GoToEnclosingFolder{}.Predicate(panel));
        nc::panel::actions::GoToEnclosingFolder{}.Perform(panel, nil);
        [panel waitForBackgroundLoading];
        DrainMainQueueForTest();
        CHECK(panel.currentDirectoryPath == "/home/");

        // 2. Relative `..` from symlinked directory resolves via server to `/srv/team/`, then Go Up goes to `/srv/`.
        REQUIRE(LoadInitialSyncDirectory(panel, sftp_host, "/home/me/link/").has_value());
        const auto rel_parsed =
            ResolvePathBarEditInput("..", "/Users/alice", panel.currentDirectoryPath, false, policy);
        REQUIRE(rel_parsed.valid);
        const auto rel_target = ResolveNavigablePathBarTarget(rel_parsed.resolved_path, false);
        REQUIRE(rel_target.has_value());
        CHECK(*rel_target == "/home/me/link/..");

        REQUIRE(LoadInitialSyncDirectory(panel, sftp_host, *rel_target).has_value());
        CHECK(panel.currentDirectoryPath == "/srv/team/");
        CHECK(session->OpenedDirs().back() == "/srv/team");
        nc::panel::actions::GoToEnclosingFolder{}.Perform(panel, nil);
        [panel waitForBackgroundLoading];
        DrainMainQueueForTest();
        CHECK(panel.currentDirectoryPath == "/srv/");

        // 3. `/dir/..` resolving to `/` suppresses `..` and disables Go Up.
        const auto root_parsed =
            ResolvePathBarEditInput("/dir/..", "/Users/alice", panel.currentDirectoryPath, false, policy);
        REQUIRE(root_parsed.valid);
        const auto root_target = ResolveNavigablePathBarTarget(root_parsed.resolved_path, false);
        REQUIRE(root_target.has_value());
        CHECK(*root_target == "/dir/..");

        REQUIRE(LoadInitialSyncDirectory(panel, sftp_host, *root_target).has_value());
        CHECK(panel.currentDirectoryPath == "/");
        CHECK(session->OpenedDirs().back() == "/");
        CHECK_FALSE(ListingHasEntry(panel.data.Listing(), ".."));
        CHECK_FALSE(nc::panel::actions::GoToEnclosingFolder{}.Predicate(panel));

        // 4. Plain symlink without `.` or `..` skips RealPath and keeps its un-expanded path.
        session->real_path_calls.store(0);
        const auto link_parsed =
            ResolvePathBarEditInput("/home/me/link", "/Users/alice", panel.currentDirectoryPath, false, policy);
        REQUIRE(link_parsed.valid);
        const auto link_target = ResolveNavigablePathBarTarget(link_parsed.resolved_path, false);
        REQUIRE(link_target.has_value());
        CHECK(*link_target == "/home/me/link");

        REQUIRE(LoadInitialSyncDirectory(panel, sftp_host, *link_target).has_value());
        CHECK(session->real_path_calls.load() == 0);
        CHECK(session->OpenedDirs().back() == "/home/me/link");
        CHECK(panel.currentDirectoryPath == "/home/me/link/");
    }
}

TEST_CASE(PREFIX "PanelController listing refresh during access probe does not cancel navigation")
{
    RaceTestDirectoryAccessProvider access;
    auto host = std::make_shared<RaceTestVFSHost>();
    auto gate = std::make_shared<SyncGate>();
    auto record = std::make_shared<CompletionRecord>();

    @autoreleasepool {
        PanelController *const panel = [[PanelController alloc] initWithDirectoryAccessProvider:access];
        const auto cleanup = at_scope_end([&] {
            gate->Release();
            [panel CancelBackgroundOperations];
            [panel waitForBackgroundLoading];
            host->on_fetch = nullptr;
            host->on_incremental = nullptr;
            access.on_has_access = nullptr;
            access.on_request_access = nullptr;
            DrainMainQueueForTest();
        });

        REQUIRE(LoadInitialSyncDirectory(panel, host, "/remote/start").has_value());
        REQUIRE(panel.currentDirectoryPath == "/remote/start/");
        host->fetch_calls.store(0);

        access.on_has_access =
            [gate](PanelController * /*_panel*/, const std::string &_directory_path, VFSHost & /*_host*/) {
                if( _directory_path == "/remote/dest" ) {
                    gate->MarkEntered();
                    (void)gate->WaitUntilReleased();
                }
                return true;
            };

        auto cancel = StartPathBarDirectoryChange(panel, "/remote/dest", CompletionRecord::MakeCallback(record));
        REQUIRE(cancel != nullptr);
        REQUIRE(gate->WaitUntilEntered());

        // Simulate a rename callback refreshing the current listing while access probing is in flight.
        [panel reloadRefreshedListing:BuildTestListing(host, "/remote/start")];

        gate->Release();
        [panel waitForBackgroundLoading];
        DrainMainQueueForTest();

        CHECK(host->fetch_calls.load() == 1);
        CHECK(panel.currentDirectoryPath == "/remote/dest/");
        CHECK(record->called.load());
        CHECK(record->ok.load());
    }
}

TEST_CASE(PREFIX "PanelController listing refresh during active fetch cancels VFS checker before first chunk")
{
    RaceTestDirectoryAccessProvider access;
    auto host = std::make_shared<RaceTestVFSHost>();
    auto gate = std::make_shared<SyncGate>();
    auto cancelled_before_refresh = std::make_shared<std::atomic<bool>>(true);
    auto cancelled_after_refresh = std::make_shared<std::atomic<bool>>(false);
    auto record = std::make_shared<CompletionRecord>();

    @autoreleasepool {
        PanelController *const panel = [[PanelController alloc] initWithDirectoryAccessProvider:access];
        const auto cleanup = at_scope_end([&] {
            gate->Release();
            [panel CancelBackgroundOperations];
            [panel waitForBackgroundLoading];
            host->on_fetch = nullptr;
            host->on_incremental = nullptr;
            access.on_has_access = nullptr;
            access.on_request_access = nullptr;
            DrainMainQueueForTest();
        });

        REQUIRE(LoadInitialSyncDirectory(panel, host, "/remote/start").has_value());
        REQUIRE(panel.currentDirectoryPath == "/remote/start/");
        REQUIRE(panel.dataGeneration == 1);

        const std::weak_ptr<RaceTestVFSHost> weak_host = host;
        host->on_fetch = [gate, weak_host, cancelled_before_refresh, cancelled_after_refresh](
                             std::string_view _path,
                             unsigned long /*_flags*/,
                             const VFSCancelChecker &_cancel_checker) -> std::expected<VFSListingPtr, nc::Error> {
            if( _path == "/remote/downloading" ) {
                cancelled_before_refresh->store(_cancel_checker && _cancel_checker());
                gate->MarkEntered();
                (void)gate->WaitUntilReleased();
                const bool cancelled = _cancel_checker && _cancel_checker();
                cancelled_after_refresh->store(cancelled);
                if( cancelled )
                    return std::unexpected(nc::Error{nc::Error::POSIX, ECANCELED});
            }
            return BuildTestListing(weak_host.lock(), _path);
        };

        auto cancel = StartPathBarDirectoryChange(panel, "/remote/downloading", CompletionRecord::MakeCallback(record));
        REQUIRE(cancel != nullptr);
        REQUIRE(gate->WaitUntilEntered());

        // Simulate a rename refresh invalidating the active fetch before its first chunk arrives.
        [panel reloadRefreshedListing:BuildTestListing(host, "/remote/start")];

        gate->Release();
        [panel waitForBackgroundLoading];
        DrainMainQueueForTest();

        CHECK_FALSE(cancelled_before_refresh->load());
        CHECK(cancelled_after_refresh->load());
        CHECK(panel.currentDirectoryPath == "/remote/start/");
        CHECK(panel.dataGeneration == 1);
        CHECK(record->called.load());
        CHECK_FALSE(record->ok.load());
        CHECK(record->error_code.load() == ECANCELED);
    }
}
