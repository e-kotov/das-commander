// Copyright (C) 2026 Michael Kazakov. Subject to GNU General Public License version 3.
#include "Tests.h"
#include <Base/algo.h>
#include <NimbleCommander/States/FilePanels/Helpers/Pasteboard.h>
#include <Cocoa/Cocoa.h>
#include <Operations/Copying.h>
#include <Utility/FSEventsFileUpdateImpl.h>
#include <Utility/NativeFSManagerImpl.h>
#include <VFS/Native.h>
#include <memory>
#include <atomic>
#include <chrono>
#include <filesystem>
#include <functional>
#include <string_view>
#include <sys/stat.h>
#include <system_error>
#include <utility>
#include <string>
#include <vector>

#define PREFIX "nc::panel::PasteboardSupport "

using nc::panel::PasteboardSupport;
using namespace std::literals;

// Behaves like the apps which put empty placeholders onto the pasteboard and provide the actual contents only when
// asked for a coordinated read, e.g. the clipboard of RDP clients.
@interface NCPasteboardSupportUTPlaceholder : NSObject <NSFilePresenter>
- (instancetype)initWithURL:(NSURL *)_url contents:(NSData *)_contents;
@property(nonatomic) dispatch_semaphore_t gate;     // if set, the contents is provided only after it's signalled
@property(nonatomic) dispatch_semaphore_t provided; // if set, it's signalled once the contents is provided
@property(nonatomic, readonly) bool entered;        // true once relinquishPresentedItemToReader: has been entered
@end

@implementation NCPasteboardSupportUTPlaceholder {
    NSURL *m_URL;
    NSData *m_Contents;
    NSOperationQueue *m_Queue;
    std::atomic<bool> m_Entered;
}
@synthesize gate;
@synthesize provided;

- (bool)entered
{
    return m_Entered.load(std::memory_order_acquire);
}

- (instancetype)initWithURL:(NSURL *)_url contents:(NSData *)_contents
{
    self = [super init];
    if( self ) {
        m_Entered.store(false, std::memory_order_relaxed);
        m_URL = _url;
        m_Contents = _contents;
        m_Queue = [[NSOperationQueue alloc] init];
        m_Queue.maxConcurrentOperationCount = 1;
    }
    return self;
}

- (NSURL *)presentedItemURL
{
    return m_URL;
}

- (NSOperationQueue *)presentedItemOperationQueue
{
    return m_Queue;
}

- (void)relinquishPresentedItemToReader:(void (^)(void (^_Nullable)()))_reader
{
    m_Entered.store(true, std::memory_order_release);
    if( self.gate != nil )
        dispatch_semaphore_wait(self.gate, DISPATCH_TIME_FOREVER);
    [m_Contents writeToURL:m_URL atomically:false];
    _reader(nil);
    if( self.provided != nil )
        dispatch_semaphore_signal(self.provided);
}
@end

namespace {

NSURL *URLFor(const std::filesystem::path &_path)
{
    return [NSURL fileURLWithFileSystemRepresentation:_path.c_str()
                                          isDirectory:std::filesystem::is_directory(_path)
                                        relativeToURL:nil];
}

NCPasteboardSupportUTPlaceholder *MakePlaceholder(const std::filesystem::path &_path, NSData *_contents)
{
    [NSData.data writeToURL:URLFor(_path) atomically:false];
    NCPasteboardSupportUTPlaceholder *const placeholder =
        [[NCPasteboardSupportUTPlaceholder alloc] initWithURL:URLFor(_path) contents:_contents];
    [NSFileCoordinator addFilePresenter:placeholder];
    return placeholder;
}

} // namespace

TEST_CASE(PREFIX "CoordinateReading lets the presenters fill the placeholders before reading them")
{
    const TempTestDir dir;
    NSData *const contents = [@"Hello, World!" dataUsingEncoding:NSUTF8StringEncoding];
    NSArray *const placeholders = @[
        MakePlaceholder(dir.directory / "first.txt", contents),
        MakePlaceholder(dir.directory / "second.txt", contents)
    ];

    const bool done = PasteboardSupport::CoordinateReading(
        @[URLFor(dir.directory / "first.txt"), URLFor(dir.directory / "second.txt")], [] { return false; });
    for( NCPasteboardSupportUTPlaceholder *const placeholder in placeholders )
        [NSFileCoordinator removeFilePresenter:placeholder];

    CHECK(done);
    CHECK(std::filesystem::file_size(dir.directory / "first.txt") == contents.length);
    CHECK(std::filesystem::file_size(dir.directory / "second.txt") == contents.length);
}

TEST_CASE(PREFIX "CoordinateReading finds the placeholders inside the directories")
{
    const TempTestDir dir;
    const auto folder = dir.directory / "folder";
    std::filesystem::create_directories(folder / "subfolder");
    NSData *const contents = [@"Hello, World!" dataUsingEncoding:NSUTF8StringEncoding];
    std::vector<std::filesystem::path> paths;
    NSMutableArray *const placeholders = [NSMutableArray array];
    for( int i = 0; i < 20; ++i ) {
        paths.emplace_back((i % 2 == 0 ? folder : folder / "subfolder") / std::to_string(i));
        [placeholders addObject:MakePlaceholder(paths.back(), contents)];
    }

    const bool done = PasteboardSupport::CoordinateReading(@[URLFor(folder)], [] { return false; });
    for( NCPasteboardSupportUTPlaceholder *const placeholder in placeholders )
        [NSFileCoordinator removeFilePresenter:placeholder];

    CHECK(done);
    for( const auto &path : paths )
        CHECK(std::filesystem::file_size(path) == contents.length);
}

TEST_CASE(PREFIX "CoordinateReading skips unreadable nested subfolders and hydrates sibling placeholders")
{
    const TempTestDir dir;
    const auto folder = dir.directory / "folder";
    const auto readable = folder / "readable";
    const auto unreadable = folder / "unreadable";
    std::filesystem::create_directories(readable);
    std::filesystem::create_directories(unreadable);

    const auto hidden_file = unreadable / "secret.txt";
    REQUIRE([[@"secret" dataUsingEncoding:NSUTF8StringEncoding] writeToURL:URLFor(hidden_file) atomically:false]);

    NSData *const contents = [@"Hello, World!" dataUsingEncoding:NSUTF8StringEncoding];
    const auto placeholder_path = readable / "placeholder.txt";
    NCPasteboardSupportUTPlaceholder *const placeholder = MakePlaceholder(placeholder_path, contents);
    const auto remove_presenter = at_scope_end([&] { [NSFileCoordinator removeFilePresenter:placeholder]; });

    REQUIRE(chmod(unreadable.c_str(), 0) == 0);
    const auto restore_perms = at_scope_end([&] { chmod(unreadable.c_str(), 0700); });

    const bool done = PasteboardSupport::CoordinateReading(@[URLFor(folder)], [] { return false; });

    CHECK(done);
    CHECK(std::filesystem::file_size(placeholder_path) == contents.length);
}

TEST_CASE(PREFIX "CoordinateReading allows a top-level unreadable directory")
{
    const TempTestDir dir;
    const auto locked = dir.directory / "locked";
    std::filesystem::create_directories(locked);
    REQUIRE([[@"secret" dataUsingEncoding:NSUTF8StringEncoding] writeToURL:URLFor(locked / "file.txt")
                                                                atomically:false]);

    REQUIRE(chmod(locked.c_str(), 0) == 0);
    const auto restore_perms = at_scope_end([&] { chmod(locked.c_str(), 0700); });

    CHECK(PasteboardSupport::CoordinateReading(@[URLFor(locked)], [] { return false; }));
}

TEST_CASE(PREFIX "CoordinateReading does not skip sibling subfolders after symlinks")
{
    const TempTestDir dir;
    const auto folder = dir.directory / "folder";
    const auto outside = dir.directory / "outside";
    std::filesystem::create_directories(folder);
    std::filesystem::create_directories(outside);

    NSData *const contents = [@"Hello, World!" dataUsingEncoding:NSUTF8StringEncoding];
    REQUIRE([contents writeToURL:URLFor(outside / "file.txt") atomically:false]);

    NSMutableArray<NCPasteboardSupportUTPlaceholder *> *const presenters = [NSMutableArray array];
    const auto remove_presenters = at_scope_end([presenters] {
        for( NCPasteboardSupportUTPlaceholder *const presenter in presenters )
            [NSFileCoordinator removeFilePresenter:presenter];
    });

    const auto outside_placeholder = outside / "target.txt";
    [presenters addObject:MakePlaceholder(outside_placeholder, contents)];

    std::filesystem::create_symlink(outside / "file.txt", folder / "link0");
    std::filesystem::create_directory_symlink(outside, folder / "link1");
    std::filesystem::create_symlink(outside / "file.txt", folder / "link2");
    std::filesystem::create_directory_symlink(outside, folder / "link3");

    std::vector<std::filesystem::path> placeholder_paths;
    for( int i = 0; i < 6; ++i ) {
        const auto sub = folder / ("d" + std::to_string(i));
        std::filesystem::create_directories(sub);
        const auto placeholder_path = sub / "p.txt";
        [presenters addObject:MakePlaceholder(placeholder_path, contents)];
        placeholder_paths.push_back(placeholder_path);
    }

    const bool done = PasteboardSupport::CoordinateReading(@[URLFor(folder)], [] { return false; });

    CHECK(done);
    for( const auto &path : placeholder_paths ) {
        CAPTURE(path.string());
        CHECK(std::filesystem::file_size(path) == contents.length);
    }
    CHECK(std::filesystem::file_size(outside_placeholder) == 0);
}

TEST_CASE(PREFIX "CoordinateReading stops waiting once cancelled")
{
    const TempTestDir dir;
    NCPasteboardSupportUTPlaceholder *const placeholder =
        MakePlaceholder(dir.directory / "file.txt", [@"Hello, World!" dataUsingEncoding:NSUTF8StringEncoding]);
    placeholder.gate = dispatch_semaphore_create(0);
    placeholder.provided = dispatch_semaphore_create(0);

    const auto started = std::chrono::steady_clock::now();
    const bool done =
        PasteboardSupport::CoordinateReading(@[URLFor(dir.directory / "file.txt")], [placeholder, started] {
            return placeholder.entered || std::chrono::steady_clock::now() - started > 5s;
        });
    const auto elapsed = std::chrono::steady_clock::now() - started;

    dispatch_semaphore_signal(placeholder.gate);
    const auto provided = dispatch_semaphore_wait(
        placeholder.provided, dispatch_time(DISPATCH_TIME_NOW, static_cast<int64_t>(10 * NSEC_PER_SEC)));
    [NSFileCoordinator removeFilePresenter:placeholder];

    CHECK_FALSE(done);
    CHECK(elapsed < 5s);
    CHECK(provided == 0);
}

TEST_CASE(PREFIX "ordinary empty files remain empty and pre-cancelled work stops")
{
    const TempTestDir dir;
    NSURL *const url = URLFor(dir.directory / "empty");
    REQUIRE([NSData.data writeToURL:url atomically:false]);
    CHECK(PasteboardSupport::CoordinateReading(@[url], [] { return false; }));
    CHECK(std::filesystem::file_size(dir.directory / "empty") == 0);
    CHECK_FALSE(PasteboardSupport::CoordinateReading(@[url], [] { return true; }));
    CHECK_FALSE(PasteboardSupport::CoordinateReading(@[URLFor(dir.directory / "missing")], [] { return false; }));
}

TEST_CASE(PREFIX "preflight hydrates files before copying stale listings")
{
    const TempTestDir source;
    const TempTestDir destination;
    const auto path = source.directory / "file.txt";
    NSData *const contents = [@"clipboard payload" dataUsingEncoding:NSUTF8StringEncoding];
    NCPasteboardSupportUTPlaceholder *const placeholder = MakePlaceholder(path, contents);

    nc::utility::NativeFSManagerImpl fs_man;
    nc::utility::FSEventsFileUpdateImpl fsevents;
    const auto host = std::make_shared<nc::vfs::NativeHost>(fs_man, fsevents);
    const auto listing = host->FetchSingleItemListing(path.native(), 0);
    if( !listing ) {
        [NSFileCoordinator removeFilePresenter:placeholder];
        FAIL("Could not read the initial placeholder listing");
    }
    REQUIRE(listing);
    nc::ops::CopyingOptions opts;
    opts.docopy = true;
    nc::ops::Copying copy({(*listing)->Item(0)}, destination.directory.native() + "/", host, opts);
    copy.SetPreflight([url = URLFor(path)](const VFSCancelChecker &_cancel_checker) {
        return PasteboardSupport::CoordinateReading(@[url], _cancel_checker);
    });
    copy.Start();
    copy.Wait();
    [NSFileCoordinator removeFilePresenter:placeholder];

    CHECK(copy.State() == nc::ops::OperationState::Completed);
    CHECK([[NSData dataWithContentsOfURL:URLFor(destination.directory / "file.txt")] isEqualToData:contents]);
}

TEST_CASE(PREFIX "an external preparation retry rechecks the original source before copying")
{
    const TempTestDir source;
    const TempTestDir destination;
    const auto path = source.directory / "file";
    const auto away = source.directory / "temporarily-unavailable";
    NSData *const contents = [@"clipboard payload" dataUsingEncoding:NSUTF8StringEncoding];
    REQUIRE([contents writeToURL:URLFor(path) atomically:false]);

    nc::utility::NativeFSManagerImpl fs_man;
    nc::utility::FSEventsFileUpdateImpl fsevents;
    const auto host = std::make_shared<nc::vfs::NativeHost>(fs_man, fsevents);
    const auto listing = host->FetchSingleItemListing(path.native(), 0);
    REQUIRE(listing);
    NSURL *const url = URLFor(path);
    std::filesystem::rename(path, away);

    nc::ops::CopyingOptions opts;
    opts.docopy = true;
    const auto copy = std::make_shared<nc::ops::Copying>(
        std::vector<VFSListingItem>{(*listing)->Item(0)}, destination.directory.native() + "/", host, opts);
    int checks = 0;
    int decisions = 0;
    bool untouched = false;
    nc::ops::Copying::SetRetryablePreflight(
        copy,
        [url, &checks](const VFSCancelChecker &_cancel_checker) {
            ++checks;
            return PasteboardSupport::CoordinateReading(@[url], _cancel_checker);
        },
        [&] {
            ++decisions;
            untouched = !std::filesystem::exists(destination.directory / "file");
            std::error_code ec;
            std::filesystem::rename(away, path, ec);
            return !ec;
        });
    copy->Start();
    copy->Wait();

    CHECK(checks == 2);
    CHECK(decisions == 1);
    CHECK(untouched);
    CHECK(copy->State() == nc::ops::OperationState::Completed);
    CHECK([[NSData dataWithContentsOfURL:URLFor(destination.directory / "file")] isEqualToData:contents]);
}

TEST_CASE(PREFIX "stopping or cancelling external preparation never moves a file or creates the destination")
{
    const auto decision = GENERATE("stop"sv, "cancel"sv, "non-interactive"sv);
    const TempTestDir source;
    const TempTestDir destination;
    const auto path = source.directory / "file";
    const auto target = destination.directory / "not-created";
    NSData *const contents = [@"clipboard payload" dataUsingEncoding:NSUTF8StringEncoding];
    REQUIRE([contents writeToURL:URLFor(path) atomically:false]);

    nc::utility::NativeFSManagerImpl fs_man;
    nc::utility::FSEventsFileUpdateImpl fsevents;
    const auto host = std::make_shared<nc::vfs::NativeHost>(fs_man, fsevents);
    const auto listing = host->FetchSingleItemListing(path.native(), 0);
    REQUIRE(listing);

    nc::ops::CopyingOptions opts;
    opts.docopy = false;
    const auto copy = std::make_shared<nc::ops::Copying>(
        std::vector<VFSListingItem>{(*listing)->Item(0)}, target.native() + "/", host, opts);
    int checks = 0;
    int decisions = 0;
    std::function<bool()> retry;
    if( decision != "non-interactive"sv )
        retry = [&] {
            ++decisions;
            if( decision == "cancel"sv ) {
                copy->Stop();
                return true; // cancellation must take precedence over a Retry decision
            }
            return false;
        };
    nc::ops::Copying::SetRetryablePreflight(
        copy,
        [&](const VFSCancelChecker &) {
            ++checks;
            return false;
        },
        std::move(retry));
    copy->Start();
    copy->Wait();

    CHECK(checks == 1);
    CHECK(decisions == (decision == "non-interactive"sv ? 0 : 1));
    CHECK(copy->State() == nc::ops::OperationState::Stopped);
    CHECK_FALSE(std::filesystem::exists(target));
    CHECK([[NSData dataWithContentsOfURL:URLFor(path)] isEqualToData:contents]);
}

TEST_CASE(PREFIX "internal URL writes are recognised until another writer changes the board")
{
    const TempTestDir dir;
    NSURL *const url = URLFor(dir.directory / "file");
    REQUIRE([NSData.data writeToURL:url atomically:false]);
    nc::utility::NativeFSManagerImpl fs_man;
    nc::utility::FSEventsFileUpdateImpl fsevents;
    const auto host = std::make_shared<nc::vfs::NativeHost>(fs_man, fsevents);
    const auto listing = host->FetchSingleItemListing((dir.directory / "file").native(), 0);
    REQUIRE(listing);
    NSPasteboard *const board = [NSPasteboard pasteboardWithUniqueName];
    const bool written = PasteboardSupport::WriteURLSPBoard({(*listing)->Item(0)}, board);
    CHECK(written);
    CHECK(PasteboardSupport::HoldsWrittenURLs(board));
    [board clearContents];
    CHECK([board writeObjects:@[url]]);
    CHECK_FALSE(PasteboardSupport::HoldsWrittenURLs(board));
    [board releaseGlobally];
}
