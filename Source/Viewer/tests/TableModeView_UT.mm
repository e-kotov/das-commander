// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
// The Table mode in an offscreen window. These cases start WebKit, so they are hidden: run them with
//   ViewerUT "[.tablemode]"
// and, to time the first rows and measure memory on large files,
//   DAS_TABLE_SAMPLES=<folder with .csv files> ViewerUT "[.tablemode-perf]"
#include "Tests.h"
#include "../source/TableModeHost.h"
#include <Viewer/TableModeView.h>
#include <Viewer/FileTypeMode.h>
#include <Utility/ObjCpp.h>
#include <Viewer/Theme.h>
#include <Viewer/ViewerView.h>
#include <Viewer/ViewerViewController.h>
#include <Viewer/ViewerSearchView.h>
#include <Viewer/ViewerFooter.h>
#include <Viewer/History.h>
#include <Viewer/Highlighting/FileSettingsStorage.h>
#include <Config/ConfigImpl.h>
#include <Config/NonPersistentOverwritesStorage.h>
#include <Utility/ActionsShortcutsManager.h>
#include <Utility/FSEventsFileUpdateImpl.h>
#include <Utility/NativeFSManagerImpl.h>
#include <Utility/TemporaryFileStorageImpl.h>
#include <VFS/ArcLA.h>
#include "../../RoutedIO/source/RoutedIOInterfaces.h"
#include <VFS/Native.h>
#include <VFS/VFSSeqToRandomWrapper.h>
#include <VFS/FileWindow.h>
#include <Cocoa/Cocoa.h>
#include <QuartzCore/QuartzCore.h>
#include <mach/mach.h>
#include <fcntl.h>
#include <sys/param.h>
#include <unistd.h>
#include <malloc/malloc.h>
#include <algorithm>
#include <chrono>
#include <cstdlib>
#include <filesystem>
#include <fmt/format.h>
#include <fstream>
#include <functional>
#include <optional>
#include <tuple>
#include <vector>

@interface NCTableModeTestContainer : NSView
@property(nonatomic) NSMutableArray<NSString *> *received;
@end

@implementation NCTableModeTestContainer
@synthesize received;
- (void)keyDown:(NSEvent *)_event
{
    [self.received addObject:[@"key:" stringByAppendingString:_event.charactersIgnoringModifiers]];
}
- (void)cancelOperation:(id) [[maybe_unused]] _sender
{
    [self.received addObject:@"cancel"];
}
@end

// Records what reaches the window through the normal event dispatch.
@interface NCTableModeTestWindow : NSWindow
@property(nonatomic) NSMutableArray<NSString *> *received;
@end

@implementation NCTableModeTestWindow
@synthesize received;
- (void)keyDown:(NSEvent *)_event
{
    [self.received addObject:[@"key:" stringByAppendingString:_event.charactersIgnoringModifiers]];
    [super keyDown:_event];
}
- (void)cancelOperation:(id) [[maybe_unused]] _sender
{
    [self.received addObject:@"cancel"];
}
@end

// Passes keys on like the Text view does with keys it does not handle.
@interface NCTableModeTestPlainView : NSView
@end

@implementation NCTableModeTestPlainView
- (BOOL)acceptsFirstResponder
{
    return true;
}
@end

@interface NCViewerViewController (TableModeTests)
- (IBAction)onMainMenuPerformFindNextAction:(id)_sender;
- (IBAction)onMainMenuPerformFindAction:(id)_sender;
@end

namespace ViewerTableModeViewTests {

using Clock = std::chrono::steady_clock;

struct TestTheme : nc::viewer::Theme {
    [[nodiscard]] NSFont *Font() const override
    {
        return [NSFont monospacedSystemFontOfSize:12 weight:NSFontWeightRegular];
    }
    [[nodiscard]] NSColor *OverlayColor() const override { return NSColor.clearColor; }
    [[nodiscard]] NSColor *TextColor() const override { return NSColor.blackColor; }
    [[nodiscard]] NSColor *TextSyntaxCommentColor() const override { return NSColor.blackColor; }
    [[nodiscard]] NSColor *TextSyntaxPreprocessorColor() const override { return NSColor.blackColor; }
    [[nodiscard]] NSColor *TextSyntaxKeywordColor() const override { return NSColor.blackColor; }
    [[nodiscard]] NSColor *TextSyntaxOperatorColor() const override { return NSColor.blackColor; }
    [[nodiscard]] NSColor *TextSyntaxIdentifierColor() const override { return NSColor.blackColor; }
    [[nodiscard]] NSColor *TextSyntaxNumberColor() const override { return NSColor.blackColor; }
    [[nodiscard]] NSColor *TextSyntaxStringColor() const override { return NSColor.blackColor; }
    [[nodiscard]] NSColor *ViewerSelectionColor() const override { return NSColor.selectedTextBackgroundColor; }
    [[nodiscard]] NSColor *ViewerBackgroundColor() const override { return NSColor.whiteColor; }
    void ObserveChanges(std::function<void()> /*_callback*/) override {}
};

static void Setup()
{
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
    if( !NCViewerTableModeHost.resourceDirectory ) {
        const auto resources = std::filesystem::path(__FILE__).parent_path().parent_path() / "resources/TableMode";
        NCViewerTableModeHost.resourceDirectory = [NSURL fileURLWithPath:@(resources.c_str()) isDirectory:true];
    }
}

// WebKit treats the page in this offscreen window as hidden and draws no frames, so the page reports
// its first rows once they are laid out. Windows on screen but fully transparent count as hidden too.
static NSWindow *MakeWindow()
{
    NSWindow *const window = [[NSWindow alloc] initWithContentRect:NSMakeRect(-10000, -10000, 900, 600)
                                                         styleMask:NSWindowStyleMaskBorderless
                                                           backing:NSBackingStoreBuffered
                                                             defer:false];
    window.releasedWhenClosed = false;
    [window orderFrontRegardless];
    return window;
}

// Runs the main run loop until _done returns true or _timeout passes.
static bool RunUntil(const std::function<bool()> &_done, std::chrono::milliseconds _timeout)
{
    const auto deadline = Clock::now() + _timeout;
    while( !_done() ) {
        if( Clock::now() > deadline )
            return false;
        @autoreleasepool {
            [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode
                                   beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.005]];
        }
    }
    return true;
}

static id Evaluate(WKWebView *_web, NSString *_script)
{
    const auto done = std::make_shared<bool>(false);
    NSMutableArray *const result = [NSMutableArray new];
    [_web evaluateJavaScript:_script
           completionHandler:^(id _value, NSError *) {
             if( _value )
                 [result addObject:_value];
             *done = true;
           }];
    RunUntil([&] { return *done; }, std::chrono::seconds(5));
    return result.firstObject;
}

static NSEvent *
Key(NSString *_characters, unsigned short _code, NSEventModifierFlags _modifiers = 0, NSInteger _window_number = 0)
{
    return [NSEvent keyEventWithType:NSEventTypeKeyDown
                            location:NSZeroPoint
                       modifierFlags:_modifiers
                           timestamp:0
                        windowNumber:_window_number
                             context:nil
                          characters:_characters
         charactersIgnoringModifiers:_characters
                           isARepeat:false
                             keyCode:_code];
}

// The heap memory in use, without the free pages the allocator keeps after a big query.
static double HeapInUseMB()
{
    malloc_statistics_t stats{};
    malloc_zone_statistics(nullptr, &stats);
    return static_cast<double>(stats.size_in_use) / 1048576.;
}

static double PeakFootprintMB()
{
    task_vm_info_data_t info{};
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    if( task_info(mach_task_self(), TASK_VM_INFO, reinterpret_cast<task_info_t>(&info), &count) != KERN_SUCCESS )
        return 0;
    return static_cast<double>(info.ledger_phys_footprint_peak) / 1048576.;
}

static double FootprintMB()
{
    task_vm_info_data_t info{};
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    if( task_info(mach_task_self(), TASK_VM_INFO, reinterpret_cast<task_info_t>(&info), &count) != KERN_SUCCESS )
        return 0;
    return static_cast<double>(info.phys_footprint) / 1048576.;
}

TEST_CASE("Table mode shows rows, scrolls with keys, passes the Viewer's keys on and is freed", "[.tablemode]")
{
    Setup();
    // A web view parked by an earlier case may still be referenced from that case's autoreleased
    // objects, which the run loop of the app would have released; start with a new one.
    [NCViewerTableModeHost dropParkedWebView];
    TempTestDir dir;
    const auto path = dir.directory / "table.csv";
    {
        std::ofstream out(path);
        out << "id,name,value\n";
        for( int i = 1; i <= 5000; ++i )
            out << i << ",row " << i << ',' << (i * 7) % 1000 << '\n';
    }
    TestTheme theme;
    NSWindow *const window = MakeWindow();
    NCTableModeTestContainer *const container =
        [[NCTableModeTestContainer alloc] initWithFrame:NSMakeRect(0, 0, 900, 600)];
    container.received = [NSMutableArray new];
    window.contentView = container;

    __weak NCViewerTableModeView *weak_view = nil;
    __weak NCViewerTableModeHost *weak_host = nil;
    __weak WKWebView *weak_web = nil;
    @autoreleasepool {
        NCViewerTableModeView *const view = [[NCViewerTableModeView alloc] initWithFrame:container.bounds
                                                                                    path:path
                                                                                   theme:theme];
        view.translatesAutoresizingMaskIntoConstraints = true;
        view.frame = container.bounds;
        const auto painted_ms = std::make_shared<double>(-1);
        view.host.firstRowsPainted = ^(double _ms) {
          *painted_ms = _ms;
        };
        [container addSubview:view];
        weak_view = view;
        weak_host = view.host;
        weak_web = view.host.webView;

        const bool was_painted = RunUntil([&] { return *painted_ms >= 0; }, std::chrono::seconds(20));
        WKWebView *const web = view.host.webView;
        if( !was_painted )
            fmt::println("not painted: {}, url {}",
                         [Evaluate(web,
                                   @"JSON.stringify({g: generation, rows: fileRows, ready: document.readyState, "
                                   @"reported: paintedReported, trs: document.querySelectorAll('tr').length, "
                                   @"vis: document.visibilityState})") description]
                             .UTF8String,
                         web.URL.absoluteString.UTF8String ?: "none");
        REQUIRE(was_painted);
        CHECK([Evaluate(web, @"document.querySelectorAll('#csv-tbody tr[data-row]').length") intValue] > 10);
        CHECK([Evaluate(web, @"document.querySelector('#csv-tbody tr[data-row] td:nth-child(3)').textContent")
            isEqualToString:@"row 1"]);
        CHECK([Evaluate(web, @"document.querySelectorAll('#csv-thead th').length") intValue] == 4);
        REQUIRE(RunUntil([&] { return [Evaluate(web, @"indexComplete") boolValue]; }, std::chrono::seconds(10)));
        CHECK([Evaluate(web, @"document.getElementById('status-text').textContent")
            isEqualToString:@"5,000 rows · 3 columns"]);

        // Navigation keys scroll the table.
        [window makeFirstResponder:view.keyboardResponder];
        CHECK(window.firstResponder == web);
        [web keyDown:Key([NSString stringWithFormat:@"%C", static_cast<unichar>(NSPageDownFunctionKey)], 121)];
        RunUntil([&] { return [Evaluate(web, @"csvScrollTop()") doubleValue] > 0; }, std::chrono::seconds(2));
        CHECK([Evaluate(web, @"csvScrollTop()") doubleValue] > 100);
        [web keyDown:Key([NSString stringWithFormat:@"%C", static_cast<unichar>(NSEndFunctionKey)], 119)];
        RunUntil([&] { return [Evaluate(web, @"csvScrollTop()") doubleValue] > 100000; }, std::chrono::seconds(2));
        CHECK([Evaluate(web, @"csvScrollTop()") doubleValue] > 100000);
        RunUntil(
            [&] { return [Evaluate(web, @"!!document.querySelector('#csv-tbody tr[data-row=\"4999\"]')") boolValue]; },
            std::chrono::seconds(5));
        CHECK([Evaluate(web, @"!!document.querySelector('#csv-tbody tr[data-row=\"4999\"]')") boolValue]);
        [web keyDown:Key([NSString stringWithFormat:@"%C", static_cast<unichar>(NSHomeFunctionKey)], 115)];
        RunUntil([&] { return [Evaluate(web, @"csvScrollTop()") doubleValue] == 0; }, std::chrono::seconds(2));
        CHECK([Evaluate(web, @"csvScrollTop()") doubleValue] == 0);

        // Other keys go to the Viewer as from the Text view: Space, F3 and Esc.
        [web keyDown:Key(@" ", 49)];
        [web keyDown:Key([NSString stringWithFormat:@"%C", static_cast<unichar>(NSF3FunctionKey)], 99)];
        [web cancelOperation:nil];
        CHECK([container.received containsObject:@"key: "]);
        CHECK([container.received
            containsObject:[NSString stringWithFormat:@"key:%C", static_cast<unichar>(NSF3FunctionKey)]]);
        CHECK([container.received containsObject:@"cancel"]);

        // While the filter field has the focus, keys belong to it.
        [view focusFilter];
        REQUIRE(RunUntil([&] { return view.host.filterHasFocus; }, std::chrono::seconds(2)));
        [container.received removeAllObjects];
        [web cancelOperation:nil];
        CHECK(container.received.count == 0);
        Evaluate(web, @"setFilter('row 12')");
        REQUIRE(RunUntil([&] { return [Evaluate(web, @"viewId") intValue] != 0; }, std::chrono::seconds(5)));
        CHECK([Evaluate(web, @"viewCount") intValue] == 111); // 12, 120-129, 1200-1299
        Evaluate(web, @"searchInput.blur()");
        RunUntil([&] { return !view.host.filterHasFocus; }, std::chrono::seconds(2));
        CHECK(!view.host.filterHasFocus);

        // Sorting by a column.
        Evaluate(web, @"setFilter(''); sortBy(2); sortBy(2)");
        REQUIRE(RunUntil([&] { return [Evaluate(web, @"viewId !== 0 && !queryBusy") boolValue]; },
                         std::chrono::seconds(5)));
        RunUntil([&] { return [Evaluate(web, @"!!document.querySelector('#csv-tbody tr[data-row]')") boolValue]; },
                 std::chrono::seconds(5));
        CHECK([Evaluate(web, @"document.querySelector('#csv-tbody tr[data-row] td:nth-child(4)').textContent")
            isEqualToString:@"999"]);

        [view removeFromSuperview];
    }
    // The view and its host are freed; the web view waits, cleared, for the next file.
    RunUntil([&] { return weak_view == nil && weak_host == nil; }, std::chrono::seconds(5));
    CHECK(weak_view == nil);
    CHECK(weak_host == nil);
    CHECK(NCViewerTableModeHost.hasParkedWebView);
    REQUIRE(weak_web != nil);
    @autoreleasepool {
        WKWebView *const parked = weak_web;
        CHECK([Evaluate(parked, @"generation") intValue] == 0);
        CHECK([Evaluate(parked, @"document.querySelectorAll('#csv-tbody tr').length") intValue] == 0);
    }
    [NCViewerTableModeHost dropParkedWebView];
    RunUntil([&] { return weak_web == nil; }, std::chrono::seconds(5));
    CHECK(weak_web == nil);
    [window close];
}

TEST_CASE("Table mode replaces a file at once and shows empty files", "[.tablemode]")
{
    Setup();
    TempTestDir dir;
    const auto big = dir.directory / "big.csv";
    const auto small = dir.directory / "small.tsv";
    const auto empty = dir.directory / "empty.csv";
    {
        std::ofstream out(big);
        out << "a,b\n";
        for( int i = 0; i < 300000; ++i )
            out << i << ",x\n";
        std::ofstream(small) << "left\tright\n1\t2\n";
        std::ofstream(empty) << "only,a,header\n";
    }
    TestTheme theme;
    NSWindow *const window = MakeWindow();
    window.contentView = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 900, 600)];
    NCViewerTableModeView *const view = [[NCViewerTableModeView alloc] initWithFrame:window.contentView.bounds
                                                                                path:big
                                                                               theme:theme];
    view.translatesAutoresizingMaskIntoConstraints = true;
    view.frame = window.contentView.bounds;
    const auto painted = std::make_shared<int>(0);
    view.host.firstRowsPainted = ^(double) {
      ++*painted;
    };
    [window.contentView addSubview:view];
    // Replace the file before the first one is shown, as the Viewer does when a copy finishes.
    [view openPath:small];
    WKWebView *const web = view.host.webView;
    REQUIRE(RunUntil([&] { return *painted > 0; }, std::chrono::seconds(20)));
    RunUntil([] { return false; }, std::chrono::milliseconds(300));
    CHECK(*painted == 1);
    CHECK([Evaluate(web, @"document.querySelector('#csv-thead th:nth-child(2)').textContent") isEqualToString:@"left"]);
    CHECK([Evaluate(web, @"fileRows") intValue] == 1);

    [view openPath:empty];
    REQUIRE(RunUntil([&] { return *painted > 1; }, std::chrono::seconds(20)));
    CHECK([Evaluate(web, @"document.getElementById('message').textContent") isEqualToString:@"No rows"]);
    CHECK([Evaluate(web, @"document.getElementById('status-text').textContent") isEqualToString:@"0 rows · 3 columns"]);
    [view removeFromSuperview];
    [window close];
}

TEST_CASE("Table mode reads a file again when it shrinks while open", "[.tablemode]")
{
    Setup();
    TempTestDir dir;
    const auto path = dir.directory / "shrinking.csv";
    {
        std::ofstream out(path);
        out << "a,b,c\n";
        for( int i = 0; i < 2000000; ++i )
            out << i << ",some text," << i * 3 << '\n';
    }
    TestTheme theme;
    NSWindow *const window = MakeWindow();
    window.contentView = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 900, 600)];
    NCViewerTableModeView *const view = [[NCViewerTableModeView alloc] initWithFrame:window.contentView.bounds
                                                                                path:path
                                                                               theme:theme];
    view.translatesAutoresizingMaskIntoConstraints = true;
    view.frame = window.contentView.bounds;
    const auto painted = std::make_shared<int>(0);
    view.host.firstRowsPainted = ^(double) {
      ++*painted;
    };
    [window.contentView addSubview:view];
    REQUIRE(RunUntil([&] { return *painted > 0; }, std::chrono::seconds(20)));
    // Replace the content with a much shorter file while it is open, then read near the old end.
    {
        std::ofstream out(path, std::ios::trunc);
        out << "x,y\n1,2\n";
    }
    WKWebView *const web = view.host.webView;
    Evaluate(web, @"csvKey('end')");
    REQUIRE(RunUntil([&] { return *painted > 1; }, std::chrono::seconds(10)));
    RunUntil([&] { return [Evaluate(web, @"indexComplete") boolValue]; }, std::chrono::seconds(5));
    CHECK([Evaluate(web, @"document.querySelector('#csv-thead th:nth-child(2)').textContent") isEqualToString:@"x"]);
    CHECK([Evaluate(web, @"fileRows") intValue] == 1);
    [view removeFromSuperview];
    [window close];
}

TEST_CASE("Table mode leaves the Viewer's keys to the window's own dispatch", "[.tablemode]")
{
    Setup();
    TempTestDir dir;
    const auto path = dir.directory / "keys.csv";
    {
        std::ofstream out(path);
        out << "a,b\n";
        for( int i = 0; i < 1000; ++i )
            out << i << ",x\n";
    }
    TestTheme theme;
    NCTableModeTestWindow *const window =
        [[NCTableModeTestWindow alloc] initWithContentRect:NSMakeRect(-10000, -10000, 900, 600)
                                                 styleMask:NSWindowStyleMaskBorderless
                                                   backing:NSBackingStoreBuffered
                                                     defer:false];
    window.releasedWhenClosed = false;
    window.received = [NSMutableArray new];
    [window orderFrontRegardless];
    NCViewerTableModeView *const view = [[NCViewerTableModeView alloc] initWithFrame:NSMakeRect(0, 0, 900, 600)
                                                                                path:path
                                                                               theme:theme];
    view.translatesAutoresizingMaskIntoConstraints = true;
    window.contentView = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 900, 600)];
    [window.contentView addSubview:view];
    const auto painted = std::make_shared<bool>(false);
    view.host.firstRowsPainted = ^(double) {
      *painted = true;
    };
    REQUIRE(RunUntil([&] { return *painted; }, std::chrono::seconds(20)));
    WKWebView *const web = view.host.webView;
    [window makeFirstResponder:view.keyboardResponder];
    REQUIRE(window.firstResponder == web);
    Evaluate(web,
             @"window.pageKeys = 0; document.addEventListener('keydown', function() { window.pageKeys++; }, true)");

    const auto f3 = [NSString stringWithFormat:@"%C", static_cast<unichar>(NSF3FunctionKey)];
    const auto number = window.windowNumber;
    // Menu shortcuts such as F3 and Shift-F3 must stay available: the web view claims no key equivalent.
    CHECK_FALSE([window performKeyEquivalent:Key(f3, 99, NSEventModifierFlagFunction, number)]);
    CHECK_FALSE(
        [window performKeyEquivalent:Key(f3, 99, NSEventModifierFlagFunction | NSEventModifierFlagShift, number)]);
    CHECK_FALSE([window performKeyEquivalent:Key(@" ", 49, 0, number)]);
    CHECK_FALSE([window performKeyEquivalent:Key(@"\x1b", 53, 0, number)]);

    // Space and Esc reach the window exactly as from a view that passes them on, like the Text view.
    NCTableModeTestPlainView *const plain = [[NCTableModeTestPlainView alloc] initWithFrame:NSMakeRect(0, 0, 10, 10)];
    [window.contentView addSubview:plain];
    [window makeFirstResponder:plain];
    [window sendEvent:Key(@" ", 49, 0, number)];
    [window sendEvent:Key(@"\x1b", 53, 0, number)];
    NSArray<NSString *> *const expected = [window.received copy];
    [window.received removeAllObjects];
    [plain removeFromSuperview];
    [window makeFirstResponder:view.keyboardResponder];
    [window sendEvent:Key(@" ", 49, 0, number)];
    [window sendEvent:Key(@"\x1b", 53, 0, number)];
    RunUntil([] { return false; }, std::chrono::milliseconds(300));
    fmt::println("plain view: {}; table: {}",
                 [expected componentsJoinedByString:@" | "].UTF8String,
                 [window.received componentsJoinedByString:@" | "].UTF8String);
    CHECK(expected.count == 2);
    CHECK([window.received isEqualToArray:expected]);
    CHECK([Evaluate(web, @"window.pageKeys") intValue] == 0);
    CHECK([Evaluate(web, @"csvScrollTop()") doubleValue] == 0);

    // The navigation keys scroll the table through the same dispatch.
    [window sendEvent:Key([NSString stringWithFormat:@"%C", static_cast<unichar>(NSPageDownFunctionKey)],
                          121,
                          NSEventModifierFlagFunction,
                          number)];
    RunUntil([&] { return [Evaluate(web, @"csvScrollTop()") doubleValue] > 0; }, std::chrono::seconds(2));
    CHECK([Evaluate(web, @"csvScrollTop()") doubleValue] > 0);
    [view removeFromSuperview];
    [window close];
}

static std::shared_ptr<nc::vfs::NativeHost> NativeHost()
{
    [[clang::no_destroy]] static nc::utility::FSEventsFileUpdateImpl fsevents;
    [[clang::no_destroy]] static nc::utility::NativeFSManagerImpl fs_man;
    [[clang::no_destroy]] static const auto host = std::make_shared<nc::vfs::NativeHost>(fs_man, fsevents);
    return host;
}

static void WriteRows(const std::filesystem::path &_path, int _rows)
{
    std::ofstream out(_path);
    out << "id,name,value\n";
    for( int i = 1; i <= _rows; ++i )
        out << i << ",row " << i << ',' << (i * 7) % 1000 << '\n';
}

// A Table view on a local file in an offscreen window, waiting for its first rows.
struct TableOnScreen {
    TestTheme theme;
    NSWindow *window = MakeWindow();
    NCViewerTableModeView *view = nil;
    std::shared_ptr<int> painted = std::make_shared<int>(0);

    explicit TableOnScreen(const std::filesystem::path &_path)
    {
        window.contentView = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 900, 600)];
        view = [[NCViewerTableModeView alloc] initWithFrame:window.contentView.bounds path:_path theme:theme];
        view.translatesAutoresizingMaskIntoConstraints = true;
        view.frame = window.contentView.bounds;
        const auto counter = painted;
        view.host.firstRowsPainted = ^(double) {
          ++*counter;
        };
        [window.contentView addSubview:view];
    }
    ~TableOnScreen()
    {
        [view removeFromSuperview];
        [window close];
    }
    [[nodiscard]] WKWebView *Web() const { return view.host.webView; }
    [[nodiscard]] bool FirstRowShown() const
    {
        return [Evaluate(Web(), @"!!document.querySelector('#csv-tbody tr[data-row=\"0\"]')") boolValue];
    }
};

TEST_CASE("Table mode fetches its rows again after the page's process ends", "[.tablemode]")
{
    Setup();
    TempTestDir dir;
    WriteRows(dir.directory / "rows.csv", 5000);
    @autoreleasepool {
        TableOnScreen table(dir.directory / "rows.csv");
        REQUIRE(RunUntil([&] { return *table.painted > 0; }, std::chrono::seconds(20)));
        REQUIRE(table.FirstRowShown());
        // As WebKit reports it when the content process ends; the page is loaded again.
        WKWebView *const web = table.Web();
        Evaluate(web, @"window.beforeReload = true");
        [web.navigationDelegate webViewWebContentProcessDidTerminate:web];
        REQUIRE(RunUntil(
            [&] { return [Evaluate(web, @"window.beforeReload === undefined && generation !== 0") boolValue]; },
            std::chrono::seconds(10)));
        RunUntil([&] { return table.FirstRowShown(); }, std::chrono::seconds(10));
        CHECK([Evaluate(web, @"generation") intValue] != 0);
        CHECK(table.FirstRowShown());
        CHECK([Evaluate(web, @"document.querySelector('#csv-tbody tr[data-row] td:nth-child(3)').textContent")
            isEqualToString:@"row 1"]);
    }
}

TEST_CASE("Table mode puts the focus into the filter once its page has loaded", "[.tablemode]")
{
    Setup();
    TempTestDir dir;
    WriteRows(dir.directory / "rows.csv", 100);
    [NCViewerTableModeHost dropParkedWebView]; // a new web view, whose page is still loading
    @autoreleasepool {
        TableOnScreen table(dir.directory / "rows.csv");
        [table.view focusFilter];
        CHECK_FALSE(table.view.host.filterHasFocus); // nothing to type into yet
        REQUIRE(RunUntil([&] { return *table.painted > 0; }, std::chrono::seconds(20)));
        RunUntil([&] { return table.view.host.filterHasFocus; }, std::chrono::seconds(5));
        CHECK(table.view.host.filterHasFocus);
        CHECK([Evaluate(table.Web(), @"document.activeElement === searchInput") boolValue]);
    }
}

TEST_CASE("Table mode's Escape does not bring cleared filter text back", "[.tablemode]")
{
    Setup();
    TempTestDir dir;
    WriteRows(dir.directory / "rows.csv", 2000);
    @autoreleasepool {
        TableOnScreen table(dir.directory / "rows.csv");
        REQUIRE(RunUntil([&] { return *table.painted > 0; }, std::chrono::seconds(20)));
        WKWebView *const web = table.Web();
        // Typing starts a debounced search; Escape right after clears the field.
        Evaluate(web,
                 @"searchInput.focus(); searchInput.value = 'row 12'; onSearchInput({target: searchInput});"
                 @"searchInput.dispatchEvent(new KeyboardEvent('keydown', {key: 'Escape', bubbles: true}));");
        RunUntil([] { return false; }, std::chrono::milliseconds(600));
        CHECK([Evaluate(web, @"searchInput.value") isEqualToString:@""]);
        CHECK([Evaluate(web, @"filterText") isEqualToString:@""]);
        CHECK([Evaluate(web, @"viewId") intValue] == 0);
    }
}

TEST_CASE("Table mode runs one query at a time", "[.tablemode]")
{
    Setup();
    TempTestDir dir;
    WriteRows(dir.directory / "rows.csv", 1500000);
    @autoreleasepool {
        TableOnScreen table(dir.directory / "rows.csv");
        REQUIRE(RunUntil([&] { return *table.painted > 0; }, std::chrono::seconds(20)));
        WKWebView *const web = table.Web();
        REQUIRE(RunUntil([&] { return [Evaluate(web, @"indexComplete") boolValue]; }, std::chrono::seconds(20)));
        [NCViewerTableModeHost resetQueryStatistics];
        // Clicking headers quickly and typing: each query replaces the previous one.
        Evaluate(web, @"sortBy(1); sortBy(1); sortBy(2); sortBy(0); setFilter('77')");
        REQUIRE(RunUntil([&] { return [Evaluate(web, @"!queryBusy && viewId !== 0") boolValue]; },
                         std::chrono::seconds(30)));
        CHECK(NCViewerTableModeHost.maxConcurrentQueries == 1);
        CHECK([Evaluate(web, @"filterText") isEqualToString:@"77"]);
    }
}

// A Table view reading a local file through the virtual file system, as for SFTP.
struct VFSTableOnScreen {
    TestTheme theme;
    NSWindow *window = MakeWindow();
    NCViewerTableModeView *view = nil;
    std::shared_ptr<int> painted = std::make_shared<int>(0);

    explicit VFSTableOnScreen(const std::filesystem::path &_path)
    {
        auto file = NativeHost()->CreateFile(_path.native());
        REQUIRE(file);
        REQUIRE((*file)->Open(VFSFlags::OF_Read));
        NCViewerTableModeView.readsLocalFilesThroughVFS = true;
        window.contentView = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 900, 600)];
        view = [[NCViewerTableModeView alloc] initWithFrame:window.contentView.bounds file:*file theme:theme];
        view.translatesAutoresizingMaskIntoConstraints = true;
        view.frame = window.contentView.bounds;
        const auto counter = painted;
        view.host.firstRowsPainted = ^(double) {
          ++*counter;
        };
        [window.contentView addSubview:view];
    }
    ~VFSTableOnScreen()
    {
        [view removeFromSuperview];
        [window close];
        NCViewerTableModeView.readsLocalFilesThroughVFS = false;
        [NCViewerTableModeView setVFSReadLimit:0 delay:std::chrono::microseconds{0} failing:false];
    }
    [[nodiscard]] WKWebView *Web() const { return view.host.webView; }
};

TEST_CASE("Closing Table mode stops its reads of a file on a server", "[.tablemode]")
{
    Setup();
    TempTestDir dir;
    const auto path = dir.directory / "big.csv";
    WriteRows(path, 2000000); // about 40 MiB, read for over a second here
    // Small, slow reads as over SFTP: 64 KiB, 2 ms each.
    [NCViewerTableModeView setVFSReadLimit:64 << 10 delay:std::chrono::microseconds{2000} failing:false];
    @autoreleasepool {
        VFSTableOnScreen table(path);
        REQUIRE(RunUntil([&] { return *table.painted > 0; }, std::chrono::seconds(20)));
        const long at_paint = NCViewerTableModeView.vfsReads;
        RunUntil([&] { return NCViewerTableModeView.vfsReads > at_paint + 8; }, std::chrono::seconds(5));
        REQUIRE_FALSE([Evaluate(table.Web(), @"indexComplete") boolValue]); // still reading
        [table.view removeFromSuperview];
        const long at_close = NCViewerTableModeView.vfsReads;
        // Still with small, slow reads: count what happens after the view is gone.
        RunUntil([] { return false; }, std::chrono::seconds(1));
        const long after_close = NCViewerTableModeView.vfsReads - at_close;
        fmt::println("reads after closing: {}", after_close);
        CHECK(after_close <= 2); // at most the reads already under way
    }
}

TEST_CASE("Table mode shows a read error instead of reading the file again and again", "[.tablemode]")
{
    Setup();
    TempTestDir dir;
    const auto path = dir.directory / "unreadable.csv";
    WriteRows(path, 1000);
    // The file opens, but every read fails.
    [NCViewerTableModeView setVFSReadLimit:0 delay:std::chrono::microseconds{0} failing:true];
    @autoreleasepool {
        const long opens_before = NCViewerTableModeView.vfsOpens;
        VFSTableOnScreen table(path);
        const auto message = [&] {
            return std::string{
                [Evaluate(table.Web(), @"document.getElementById('message').textContent") ?: @"" UTF8String]};
        };
        RunUntil([&] { return !message().empty(); }, std::chrono::seconds(10));
        RunUntil([] { return false; }, std::chrono::milliseconds(2500)); // time for several reopens
        fmt::println("message: '{}', opens: {}", message(), NCViewerTableModeView.vfsOpens - opens_before);
        CHECK_FALSE(message().empty());
        CHECK(message().find("changing") == std::string::npos);
        CHECK(NCViewerTableModeView.vfsOpens - opens_before == 1);
    }
}

TEST_CASE("Table mode keeps text typed into the filter while the file opens", "[.tablemode]")
{
    Setup();
    TempTestDir dir;
    const auto path = dir.directory / "slow.csv";
    WriteRows(path, 400000);
    // Slow reads: the first rows take a few hundred milliseconds.
    [NCViewerTableModeView setVFSReadLimit:64 << 10 delay:std::chrono::microseconds{5000} failing:false];
    @autoreleasepool {
        VFSTableOnScreen table(path);
        REQUIRE(
            RunUntil([&] { return table.Web() && [Evaluate(table.Web(), @"typeof csvInit === 'function'") boolValue]; },
                     std::chrono::seconds(20)));
        REQUIRE([Evaluate(table.Web(), @"generation") intValue] == 0); // the rows have not arrived yet
        Evaluate(table.Web(),
                 @"searchInput.focus(); searchInput.value = 'row 12'; onSearchInput({target: searchInput});");
        [NCViewerTableModeView setVFSReadLimit:0 delay:std::chrono::microseconds{0} failing:false];
        REQUIRE(RunUntil([&] { return *table.painted > 0; }, std::chrono::seconds(20)));
        RunUntil([&] { return [Evaluate(table.Web(), @"viewId !== 0 && !queryBusy") boolValue]; },
                 std::chrono::seconds(20));
        CHECK([Evaluate(table.Web(), @"searchInput.value") isEqualToString:@"row 12"]);
        CHECK([Evaluate(table.Web(), @"filterText") isEqualToString:@"row 12"]);
        CHECK([Evaluate(table.Web(), @"viewId") intValue] != 0);
    }
}

TEST_CASE("Table mode's Escape clears a filter whose text was deleted", "[.tablemode]")
{
    Setup();
    TempTestDir dir;
    WriteRows(dir.directory / "rows.csv", 2000);
    @autoreleasepool {
        TableOnScreen table(dir.directory / "rows.csv");
        REQUIRE(RunUntil([&] { return *table.painted > 0; }, std::chrono::seconds(20)));
        WKWebView *const web = table.Web();
        Evaluate(web, @"searchInput.focus(); setFilter('row 12')");
        REQUIRE(RunUntil([&] { return [Evaluate(web, @"viewId !== 0 && !queryBusy") boolValue]; },
                         std::chrono::seconds(10)));
        // Delete the text and press Escape before the debounced update.
        Evaluate(web,
                 @"searchInput.value = ''; onSearchInput({target: searchInput});"
                 @"searchInput.dispatchEvent(new KeyboardEvent('keydown', {key: 'Escape', bubbles: true}));");
        RunUntil([] { return false; }, std::chrono::milliseconds(600));
        CHECK([Evaluate(web, @"filterText") isEqualToString:@""]);
        CHECK([Evaluate(web, @"viewId") intValue] == 0);
    }
}

TEST_CASE("Table mode keeps a read error on screen when it redraws", "[.tablemode]")
{
    Setup();
    TempTestDir dir;
    const auto path = dir.directory / "unreadable.csv";
    WriteRows(path, 1000);
    [NCViewerTableModeView setVFSReadLimit:0 delay:std::chrono::microseconds{0} failing:true];
    @autoreleasepool {
        VFSTableOnScreen table(path);
        const auto message = [&] {
            return std::string{
                [Evaluate(table.Web(), @"document.getElementById('message').textContent") ?: @"" UTF8String]};
        };
        REQUIRE(RunUntil([&] { return !message().empty(); }, std::chrono::seconds(10)));
        const auto shown = message();
        // Keys, a resize and scrolling redraw the table.
        Evaluate(table.Web(), @"csvKey('down'); window.dispatchEvent(new Event('resize')); render();");
        RunUntil([] { return false; }, std::chrono::milliseconds(300));
        CHECK(message() == shown);
    }
}

TEST_CASE("Table mode drops a reopening asked for by a file it no longer shows", "[.tablemode]")
{
    Setup();
    TempTestDir dir;
    WriteRows(dir.directory / "first.csv", 100);
    WriteRows(dir.directory / "second.csv", 100);
    @autoreleasepool {
        TableOnScreen table(dir.directory / "first.csv");
        REQUIRE(RunUntil([&] { return *table.painted == 1; }, std::chrono::seconds(20)));
        // The first file asks to be read again; before that happens, the Viewer shows another one.
        [table.view.host simulateFileChangeForTests];
        [table.view openPath:dir.directory / "second.csv"];
        REQUIRE(RunUntil([&] { return *table.painted == 2; }, std::chrono::seconds(20)));
        RunUntil([] { return false; }, std::chrono::milliseconds(1500));
        CHECK(*table.painted == 2); // the second file was not opened again
    }
}

// The I/O route of the app's local files, counting its opens.
struct CountingIO : nc::routedio::PosixIOInterfaceNative {
    std::atomic<int> opens{0};
    std::string last_path;
    int open(const char *_path, int _flags, int _mode) noexcept override
    {
        ++opens;
        last_path = _path;
        return PosixIOInterfaceNative::open(_path, _flags, _mode);
    }
};

// How many of this process's file descriptors refer to _path.
static int OpenDescriptors(const std::filesystem::path &_path)
{
    const auto target = std::filesystem::canonical(_path);
    int count = 0;
    for( int fd = 0; fd < getdtablesize(); ++fd ) {
        char buffer[MAXPATHLEN];
        if( fcntl(fd, F_GETPATH, buffer) == 0 && std::filesystem::path(buffer) == target )
            ++count;
    }
    return count;
}

TEST_CASE("Table mode closes the file of every reading, also after reading it again", "[.tablemode]")
{
    Setup();
    TempTestDir dir;
    const auto path = dir.directory / "reread.csv";
    WriteRows(path, 1000);
    @autoreleasepool {
        TableOnScreen table(path);
        REQUIRE(RunUntil([&] { return *table.painted == 1; }, std::chrono::seconds(20)));
        CHECK(OpenDescriptors(path) == 1);
        [table.view.host simulateFileChangeForTests]; // read again from the start, with a new handle
        REQUIRE(RunUntil([&] { return *table.painted == 2; }, std::chrono::seconds(20)));
        RunUntil([&] { return OpenDescriptors(path) == 1; }, std::chrono::seconds(3));
        CHECK(OpenDescriptors(path) == 1); // the first reading's file is closed
        [table.view removeFromSuperview];
    }
    RunUntil([&] { return OpenDescriptors(path) == 0; }, std::chrono::seconds(3));
    CHECK(OpenDescriptors(path) == 0);
}

TEST_CASE("Table mode shows the first 1,000 of 25,000 columns without stalling", "[.tablemode]")
{
    Setup();
    TempTestDir dir;
    const auto path = dir.directory / "wide.csv";
    {
        std::ofstream out(path);
        for( int c = 0; c < 25000; ++c )
            out << (c ? "," : "") << "c" << c;
        out << '\n';
        for( int r = 0; r < 300; ++r ) {
            for( int c = 0; c < 25000; ++c )
                out << (c ? "," : "") << r;
            out << '\n';
        }
    }
    // The longest gap between ticks of a 5 ms main-thread timer while the table opens.
    __block double last_tick = CACurrentMediaTime();
    __block double longest_stall = 0;
    NSTimer *const ticker = [NSTimer scheduledTimerWithTimeInterval:0.005
                                                            repeats:true
                                                              block:^(NSTimer *) {
                                                                const double now = CACurrentMediaTime();
                                                                longest_stall =
                                                                    std::max(longest_stall, now - last_tick);
                                                                last_tick = now;
                                                              }];
    @autoreleasepool {
        TableOnScreen table(path);
        // Measured from the loaded page on: creating the process's first web view is no part of it.
        RunUntil([&] { return table.Web() && [Evaluate(table.Web(), @"typeof csvInit === 'function'") boolValue]; },
                 std::chrono::seconds(20));
        longest_stall = 0;
        last_tick = CACurrentMediaTime();
        // The rows themselves, not the painted report: offscreen, the first web view of the process may get
        // no animation frames.
        REQUIRE(RunUntil([&] { return table.Web() && table.FirstRowShown(); }, std::chrono::seconds(30)));
        WKWebView *const web = table.Web();
        RunUntil([&] { return [Evaluate(web, @"indexComplete") boolValue]; }, std::chrono::seconds(10));
        // Scroll to load the second page of 200 rows too.
        Evaluate(web, @"csvKey('end')");
        RunUntil(
            [&] { return [Evaluate(web, @"!!document.querySelector('#csv-tbody tr[data-row=\"299\"]')") boolValue]; },
            std::chrono::seconds(10));
        [ticker invalidate];
        fmt::println("25,000 columns: longest main-thread stall {:.0f} ms, status '{}'",
                     longest_stall * 1000.,
                     [Evaluate(web, @"document.getElementById('status-text').textContent") UTF8String]);
        CHECK([Evaluate(web, @"document.querySelectorAll('#csv-thead th').length") intValue] == 1001);
        CHECK([Evaluate(web, @"document.querySelector('#csv-tbody tr[data-row]').children.length") intValue] == 1001);
        CHECK([Evaluate(web, @"document.getElementById('status-text').textContent")
            isEqualToString:@"300 rows · 1,000 of 25,000 columns"]);
        CHECK([Evaluate(web, @"document.getElementById('truncation-notice').textContent")
            isEqualToString:@"Showing first 1,000 of 25,000 columns"]);
        CHECK([Evaluate(web, @"getComputedStyle(document.getElementById('truncation-notice')).display")
            isEqualToString:@"block"]);
        CHECK(longest_stall < 0.1);
    }
}

// A file with 1,000 columns of 1,000 characters: about 1 MB per row.
static void WriteDenseRows(const std::filesystem::path &_path, int _rows)
{
    std::ofstream out(_path);
    for( int c = 0; c < 1000; ++c )
        out << (c ? "," : "") << "c" << c;
    out << '\n';
    const std::string filler(990, 'x');
    for( int r = 0; r < _rows; ++r ) {
        for( int c = 0; c < 1000; ++c )
            out << (c ? "," : "") << "r" << r << "c" << c << filler;
        out << '\n';
    }
}

TEST_CASE("Table mode keeps pages of a dense file small and shows all its rows in order", "[.tablemode]")
{
    Setup();
    TempTestDir dir;
    const auto path = dir.directory / "dense.csv";
    WriteDenseRows(path, 100); // about 100 MB
    @autoreleasepool {
        TableOnScreen table(path);
        REQUIRE(RunUntil([&] { return table.Web() && table.FirstRowShown(); }, std::chrono::seconds(30)));
        WKWebView *const web = table.Web();
        RunUntil([&] { return [Evaluate(web, @"indexComplete") boolValue]; }, std::chrono::seconds(10));
        const int page_size = [Evaluate(web, @"pageSize") intValue];
        fmt::println("dense file: {} rows per page", page_size);
        // Sized from the first rows as sent: 200 characters per cell. Each reply is also limited by the
        // bytes of the file behind it (CSVDocument.maxPageBytes), checked below.
        CHECK(page_size < 200);
        for( int row = 0; row < 100; ++row ) {
            NSString *const scroll = [NSString
                stringWithFormat:@"container.scrollTop = %d * ROW_H; render(); "
                                 @"(function() { var tr = document.querySelector('#csv-tbody tr[data-row=\"%d\"]');"
                                 @" return tr ? tr.children[0].textContent + ' ' + tr.children[1].textContent.slice(0, "
                                 @"12) : ''; })()",
                                 row,
                                 row];
            const std::string expected = fmt::format("{} r{}c0x", row + 1, row);
            std::string shown;
            RunUntil(
                [&] {
                    shown = [Evaluate(web, scroll) ?: @"" UTF8String];
                    return shown.starts_with(expected);
                },
                std::chrono::seconds(10));
            INFO("row " << row);
            CHECK(shown.starts_with(expected));
            if( !shown.starts_with(expected) )
                break;
        }
        const double largest_reply = [Evaluate(web, @"largestReply") doubleValue];
        const double outside = [Evaluate(web, @"cachedCharsOutsideWindow()") doubleValue];
        fmt::println("dense file: largest page received {:.1f} M characters, cached outside the shown rows {:.1f} M, "
                     "footprint {:.0f} MB",
                     largest_reply / 1e6,
                     outside / 1e6,
                     FootprintMB());
        CHECK(largest_reply <= (4 << 20) + 1e6); // the budget, or a single longer row
        CHECK(outside <= 32e6);                  // CACHE_CHARS
    }
}

TEST_CASE("Table mode fetches the rest of rows cut short by long rows", "[.tablemode]")
{
    Setup();
    TempTestDir dir;
    const auto path = dir.directory / "mixed.csv";
    {
        // 50 short rows, then 60 rows of about 1 MB: pages sized for the short rows come back cut.
        std::ofstream out(path);
        for( int c = 0; c < 1000; ++c )
            out << (c ? "," : "") << "c" << c;
        out << '\n';
        for( int r = 0; r < 50; ++r )
            out << "r" << r << "c0\n";
        const std::string filler(990, 'x');
        for( int r = 50; r < 110; ++r ) {
            for( int c = 0; c < 1000; ++c )
                out << (c ? "," : "") << "r" << r << "c" << c << filler;
            out << '\n';
        }
    }
    @autoreleasepool {
        TableOnScreen table(path);
        REQUIRE(RunUntil([&] { return table.Web() && table.FirstRowShown(); }, std::chrono::seconds(30)));
        WKWebView *const web = table.Web();
        RunUntil([&] { return [Evaluate(web, @"indexComplete") boolValue]; }, std::chrono::seconds(10));
        fmt::println("mixed file: {} rows per page", [Evaluate(web, @"pageSize") intValue]);
        CHECK([Evaluate(web, @"pageSize") intValue] > 10); // sized for the short rows
        bool any_partial = false;
        for( int row = 0; row < 110; ++row ) {
            NSString *const scroll =
                [NSString stringWithFormat:
                              @"container.scrollTop = %d * ROW_H; render(); (function() { var tr = "
                              @"document.querySelector('#csv-tbody tr[data-row=\"%d\"]'); return tr ? "
                              @"tr.children[0].textContent + ' ' + tr.children[1].textContent.slice(0, 12) : ''; })()",
                              row,
                              row];
            const std::string expected = fmt::format("{} r{}c0", row + 1, row);
            std::string shown;
            RunUntil(
                [&] {
                    any_partial = any_partial || [Evaluate(web, @"shortReplies > 0") boolValue];
                    shown = [Evaluate(web, scroll) ?: @"" UTF8String];
                    return shown.starts_with(expected);
                },
                std::chrono::seconds(10));
            INFO("row " << row);
            CHECK(shown.starts_with(expected));
            if( !shown.starts_with(expected) )
                break; // the rows after it would only wait in vain
        }
        CHECK(any_partial); // some replies came back with fewer rows than asked for
        CHECK([Evaluate(web, @"largestReply") doubleValue] <= (4 << 20) + 1e6);
    }
}

TEST_CASE("Table mode sends short cells and the whole cell for a tooltip", "[.tablemode]")
{
    Setup();
    TempTestDir dir;
    const auto path = dir.directory / "long-cells.csv";
    {
        std::ofstream out(path);
        out << "name,text\n";
        for( int r = 0; r < 50; ++r )
            out << "row" << r << ',' << (r == 3 ? std::string(5000, 'z') : std::string("short")) << '\n';
    }
    @autoreleasepool {
        TableOnScreen table(path);
        REQUIRE(RunUntil([&] { return table.Web() && table.FirstRowShown(); }, std::chrono::seconds(20)));
        WKWebView *const web = table.Web();
        // The rows carry the first 200 characters of a long cell, and "…".
        CHECK([Evaluate(web, @"getRow(3).cells[1].length") intValue] == 201);
        const auto cell = [&](NSString *_message) {
            Evaluate(web,
                     [NSString stringWithFormat:@"window.cellReply = undefined; post(%@).then(function(r) { "
                                                @"window.cellReply = typeof r === 'string' ? JSON.parse(r) : r; })",
                                                _message]);
            RunUntil([&] { return [Evaluate(web, @"window.cellReply !== undefined") boolValue]; },
                     std::chrono::seconds(5));
            return std::string{[Evaluate(web, @"JSON.stringify(window.cellReply)") ?: @"" UTF8String]};
        };
        // The whole cell, up to the document's 2,000 characters and "…".
        cell(@"{op: 'cell', view: 0, row: 3, column: 1}");
        CHECK([Evaluate(web, @"window.cellReply.text.length") intValue] == 2001);
        // A column out of range has no text.
        CHECK(cell(@"{op: 'cell', view: 0, row: 3, column: 7}").find("text") == std::string::npos);
        // In a filtered view, rows are counted in the view.
        Evaluate(web, @"setFilter('zzzz')");
        REQUIRE(RunUntil([&] { return [Evaluate(web, @"viewId !== 0 && !queryBusy") boolValue]; },
                         std::chrono::seconds(10)));
        cell(@"{op: 'cell', view: viewId, row: 0, column: 0}");
        CHECK([Evaluate(web, @"window.cellReply.text") isEqualToString:@"row3"]);
        // A view that is gone is stale.
        CHECK(cell(@"{op: 'cell', view: 999, row: 0, column: 0}").find("stale") != std::string::npos);
    }
}

TEST_CASE("Table mode's row-number column fits six-digit row numbers", "[.tablemode]")
{
    Setup();
    TempTestDir dir;
    WriteRows(dir.directory / "rows.csv", 150000);
    @autoreleasepool {
        TableOnScreen table(dir.directory / "rows.csv");
        REQUIRE(RunUntil([&] { return table.Web() && table.FirstRowShown(); }, std::chrono::seconds(20)));
        WKWebView *const web = table.Web();
        REQUIRE(RunUntil([&] { return [Evaluate(web, @"indexComplete") boolValue]; }, std::chrono::seconds(10)));
        NSString *const width =
            @"document.querySelector('#csv-tbody tr[data-row] td.row-num-col').getBoundingClientRect().width";
        // The last rows: "150000" must fit.
        Evaluate(web, @"csvKey('end')");
        RunUntil(
            [&] {
                return [Evaluate(web, @"!!document.querySelector('#csv-tbody tr[data-row=\"149999\"]')") boolValue];
            },
            std::chrono::seconds(10));
        fmt::println("row-number column: {:.0f} px", [Evaluate(web, width) doubleValue]);
        CHECK([Evaluate(web, width) doubleValue] >= (6 * 7) + 24);
        // A filtered view numbers its rows by their file rows: the same width.
        Evaluate(web, @"setFilter('row 14999')");
        REQUIRE(RunUntil([&] { return [Evaluate(web, @"viewId !== 0 && !queryBusy") boolValue]; },
                         std::chrono::seconds(10)));
        RunUntil([&] { return [Evaluate(web, @"!!document.querySelector('#csv-tbody tr[data-row]')") boolValue]; },
                 std::chrono::seconds(10));
        CHECK([Evaluate(web, width) doubleValue] >= (6 * 7) + 24);
    }
}

TEST_CASE("Table mode closes the file when it shows a read error", "[.tablemode]")
{
    Setup();
    TempTestDir dir;
    const auto path = dir.directory / "unreadable.csv";
    WriteRows(path, 1000);
    [NCViewerTableModeView setVFSReadLimit:0 delay:std::chrono::microseconds{0} failing:true];
    @autoreleasepool {
        TableOnScreen table(path);
        const auto message = [&] {
            return std::string{
                [Evaluate(table.Web(), @"document.getElementById('message').textContent") ?: @"" UTF8String]};
        };
        REQUIRE(RunUntil([&] { return table.Web() && !message().empty(); }, std::chrono::seconds(10)));
        RunUntil([&] { return OpenDescriptors(path) == 0; }, std::chrono::seconds(3));
        CHECK(OpenDescriptors(path) == 0); // while the error is still shown
        CHECK_FALSE(message().empty());
    }
    [NCViewerTableModeView setVFSReadLimit:0 delay:std::chrono::microseconds{0} failing:false];
}

// The peak memory of showing a dense file:
//   DAS_TABLE_DENSE_FILE=<csv> ViewerUT "[.tablemode-pagepeak]"
TEST_CASE("Table mode's peak memory with a dense file", "[.tablemode-pagepeak]")
{
    Setup();
    const char *const file = std::getenv("DAS_TABLE_DENSE_FILE");
    REQUIRE(file);
    @autoreleasepool {
        TableOnScreen table{std::filesystem::path{file}};
        REQUIRE(RunUntil([&] { return table.Web() && table.FirstRowShown(); }, std::chrono::seconds(120)));
        WKWebView *const web = table.Web();
        RunUntil([&] { return [Evaluate(web, @"indexComplete") boolValue]; }, std::chrono::seconds(60));
        const int rows = [Evaluate(web, @"fileRows") intValue];
        for( const int row : {rows / 2, rows - 1} ) {
            Evaluate(web, [NSString stringWithFormat:@"container.scrollTop = %d * ROW_H; render();", row]);
            RunUntil(
                [&] {
                    return [Evaluate(
                        web,
                        [NSString stringWithFormat:@"!!document.querySelector('#csv-tbody tr[data-row=\"%d\"]')", row])
                        boolValue];
                },
                std::chrono::seconds(60));
        }
        // The web content process while the middle of the file is shown (a private WKWebView property,
        // used by this measurement only).
        Evaluate(web, [NSString stringWithFormat:@"container.scrollTop = %d * ROW_H; render();", rows / 2]);
        RunUntil(
            [&] {
                return
                    [Evaluate(web,
                              [NSString stringWithFormat:@"!!document.querySelector('#csv-tbody tr[data-row=\"%d\"]')",
                                                         rows / 2]) boolValue];
            },
            std::chrono::seconds(60));
        const int web_pid = [[web valueForKey:@"_webProcessIdentifier"] intValue];
        fmt::println("shown table: {} cells, {:.1f} M characters of HTML; row cache {:.1f} M (cost, of which "
                     "{:.1f} M characters of text)",
                     [Evaluate(web, @"document.querySelectorAll('#csv-tbody td').length") intValue],
                     [Evaluate(web, @"document.getElementById('csv-tbody').innerHTML.length") doubleValue] / 1e6,
                     [Evaluate(web, @"cachedChars()") doubleValue] / 1e6,
                     [Evaluate(web, @"chunks.reduce(function(n, c) { return n + rowChars(c.rows); }, 0)") doubleValue] /
                         1e6);
        fmt::println("web content process {} with the middle rows shown:", web_pid);
        std::fflush(stdout);
        const auto footprint =
            fmt::format("/usr/bin/footprint -p {} 2>/dev/null | grep -E 'Footprint|phys_footprint'", web_pid);
        std::system(footprint.c_str());
        fmt::println(
            "dense {}: {} rows, {} rows per page, peak footprint {:.0f} MB, now {:.0f} MB, heap in use {:.0f} MB",
            std::filesystem::path{file}.filename().string(),
            rows,
            [Evaluate(web, @"pageSize") intValue],
            PeakFootprintMB(),
            FootprintMB(),
            HeapInUseMB());
    }
}

// The Viewer's shortcuts as the app defines them.
struct TestShortcuts : nc::utility::ActionsShortcutsManager {
    std::vector<std::tuple<std::string, int, Shortcut>> actions{
        {"viewer.toggle_text", 101'000, Shortcut{"⌥⌘1"}},
        {"viewer.toggle_hex", 101'001, Shortcut{"⌥⌘2"}},
        {"viewer.toggle_preview", 101'002, Shortcut{"⌥⌘3"}},
        {"viewer.show_goto", 101'004, Shortcut{"⌘l"}},
        {"viewer.refresh", 101'005, Shortcut{"⌘r"}},
        {"viewer.toggle_table", 101'006, Shortcut{"⌥⌘4"}},
        {"viewer.toggle_archive", 101'007, Shortcut{"⌥⌘5"}},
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

constexpr auto g_ViewerDefaults = R"({"viewer":{
    "typeDefaults":{"text":0,"pdfAndImage":2,"documentAndMedia":2,"table":3,"other":-1},
    "rememberTypeModes":true,"rememberedTypeModes":{},"forceMode":-1,
    "defaultEncoding":"UTF-8","autoDetectEncoding":true,"enableHighlighting":false,"fileWindowSize":0,
    "automaticRefresh":false,"respectComAppleTextEncoding":false,"searchCaseSensitive":false,
    "searchForWholePhrase":false,"stickToBottomOnRefresh":false,"maximumHistoryEntries":100,
    "saveFileMode":true,"saveFilePosition":true
}})";

// The Viewer as the app builds it: a controller with its view in a window.
struct ViewerOnScreen {
    TempTestDir dir;
    // One configuration for the process, as in the app: the shared preview pool keeps observing it.
    nc::config::ConfigImpl &config = [] -> nc::config::ConfigImpl & {
        [[clang::no_destroy]] static nc::config::ConfigImpl shared{
            g_ViewerDefaults, std::make_shared<nc::config::NonPersistentOverwritesStorage>("{}")};
        nc::viewer::ResetViewerModeSettings(shared);
        return shared;
    }();
    nc::config::ConfigImpl state{R"({"viewer":{"history":[]}})",
                                 std::make_shared<nc::config::NonPersistentOverwritesStorage>("{}")};
    nc::viewer::History history{config, state, "viewer.history"};
    std::filesystem::path temp_dir = [](const std::filesystem::path &_dir) {
        std::filesystem::create_directories(_dir);
        return _dir;
    }(dir.directory / "temp");
    nc::utility::TemporaryFileStorageImpl temp{temp_dir.native(), "viewer"};
    std::filesystem::path highlighting_dir = [](const std::filesystem::path &_dir) {
        std::filesystem::create_directories(_dir);
        std::ofstream{_dir / "Main.json"} << R"({"langs": []})"; // no syntax highlighting
        return _dir;
    }(dir.directory / "hl");
    nc::viewer::hl::FileSettingsStorage highlighting{highlighting_dir, dir.directory / "hl-overrides"};
    TestShortcuts shortcuts;
    NSWindow *window = MakeWindow();
    NCViewerViewController *controller = nil;
    NCViewerView *view = nil;

    ~ViewerOnScreen()
    {
        [view removeFromSuperview];
        [window close];
    }

    bool Open(const std::string &_path, const VFSHostPtr &_host)
    {
        controller = [[NCViewerViewController alloc] initWithHistory:history config:config shortcuts:shortcuts];
        [controller setFile:_path at:_host];
        // On a background queue, as the app does; dispatch_sync could run it on the main thread.
        NCViewerViewController *const opening = controller;
        const auto opened = std::make_shared<std::optional<bool>>();
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
          const bool result = [opening performBackgroundOpening];
          dispatch_async(dispatch_get_main_queue(), ^{
            *opened = result;
          });
        });
        if( !RunUntil([&] { return opened->has_value(); }, std::chrono::seconds(20)) || !**opened )
            return false;
        MakeView();
        controller.view = view;
        [controller show];
        return true;
    }

    void MakeView()
    {
        view = [[NCViewerView alloc] initWithFrame:NSMakeRect(0, 0, 900, 600)
                                       tempStorage:temp
                                            config:config
                                             theme:std::make_unique<TestTheme>()
                              highlightingSettings:highlighting];
        window.contentView = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 900, 600)];
        [window.contentView addSubview:view];
    }

    [[nodiscard]] NCViewerTableModeView *Table() const
    {
        for( NSView *subview in view.subviews )
            if( auto table = nc::objc_cast<NCViewerTableModeView>(subview) )
                return table;
        return nil;
    }

    [[nodiscard]] bool TableShowsRow(NSString *_text) const
    {
        NCViewerTableModeView *const table = Table();
        if( !table || !table.host.webView )
            return false;
        NSString *const script = [NSString
            stringWithFormat:
                @"Array.from(document.querySelectorAll('#csv-tbody td')).some(td => td.textContent === '%@')", _text];
        return [Evaluate(table.host.webView, script) boolValue];
    }

    [[nodiscard]] bool Key(NSString *_characters,
                           NSEventModifierFlags _flags = NSEventModifierFlagOption | NSEventModifierFlagCommand) const
    {
        NSEvent *const event = [NSEvent keyEventWithType:NSEventTypeKeyDown
                                                location:NSZeroPoint
                                           modifierFlags:_flags
                                               timestamp:0
                                            windowNumber:window.windowNumber
                                                 context:nil
                                              characters:_characters
                             charactersIgnoringModifiers:_characters
                                               isARepeat:false
                                                 keyCode:0];
        return [controller performKeyEquivalent:event];
    }
};

TEST_CASE("A match from Find Files opens a table file as Text, and Find Next filters a table", "[.tablemode]")
{
    Setup();
    @autoreleasepool {
        ViewerOnScreen viewer;
        const auto path = viewer.dir.directory / "found.csv";
        WriteRows(path, 1000);
        REQUIRE(viewer.Open(path.native(), NativeHost()));
        CHECK(viewer.view.mode == nc::viewer::ViewMode::Table);

        // As Find Files does after "View" on a content match: "row 3" starts at byte 37.
        [viewer.controller markSelection:CFRangeMake(37, 5) forSearchTerm:"row 3"];
        CHECK(viewer.view.mode == nc::viewer::ViewMode::Text);
        CHECK(viewer.view.selectionInFile.location == 37);
        CHECK(viewer.view.selectionInFile.length == 5);
        CHECK(nc::viewer::ExtensionModes(viewer.config).empty()); // Text is not remembered for .csv
    }
    @autoreleasepool {
        ViewerOnScreen viewer;
        const auto path = viewer.dir.directory / "rows.csv";
        WriteRows(path, 1000);
        REQUIRE(viewer.Open(path.native(), NativeHost()));
        REQUIRE(RunUntil([&] { return viewer.TableShowsRow(@"row 1"); }, std::chrono::seconds(20)));
        [viewer.controller onMainMenuPerformFindNextAction:nil];
        RunUntil([&] { return viewer.Table().host.filterHasFocus; }, std::chrono::seconds(5));
        CHECK(viewer.Table().host.filterHasFocus);
        CHECK(viewer.view.searchView.hidden); // the byte search stays closed
    }
}

TEST_CASE("A match from Find Files shows a table file as Text also when it opens in Preview", "[.tablemode]")
{
    Setup();
    @autoreleasepool {
        ViewerOnScreen viewer;
        const auto preset = nc::viewer::FileTypePresets[std::to_underlying(nc::viewer::FileTypeGroup::Table)].key;
        viewer.config.Set(preset, static_cast<int>(nc::viewer::ViewMode::Preview));
        const auto path = viewer.dir.directory / "found.csv";
        WriteRows(path, 1000);
        REQUIRE(viewer.Open(path.native(), NativeHost()));
        CHECK(viewer.view.mode == nc::viewer::ViewMode::Preview);
        [viewer.controller markSelection:CFRangeMake(37, 5) forSearchTerm:"row 3"];
        CHECK(viewer.view.mode == nc::viewer::ViewMode::Text);
        CHECK(viewer.view.selectionInFile.location == 37);
        CHECK(nc::viewer::ExtensionModes(viewer.config).empty());
        nc::viewer::ResetViewerModeSettings(viewer.config);
    }
}

TEST_CASE("Showing a Find Files match as Text keeps the file's own mode in the history", "[.tablemode]")
{
    Setup();
    @autoreleasepool {
        ViewerOnScreen viewer;
        const auto preset = nc::viewer::FileTypePresets[std::to_underlying(nc::viewer::FileTypeGroup::Table)].key;
        viewer.config.Set(preset, nc::viewer::AutomaticFileTypeMode); // the history decides
        const auto path = viewer.dir.directory / "kept.csv";
        WriteRows(path, 1000);
        viewer.history.AddEntry({.path = path.native(), .view_mode = nc::viewer::ViewMode::Table});
        REQUIRE(viewer.Open(path.native(), NativeHost()));
        REQUIRE(viewer.view.mode == nc::viewer::ViewMode::Table);
        [viewer.controller markSelection:CFRangeMake(37, 5) forSearchTerm:"row 3"];
        CHECK(viewer.view.mode == nc::viewer::ViewMode::Text);
        [viewer.controller saveFileState];
        const auto entry = viewer.history.EntryByPath(path.native());
        REQUIRE(entry);
        CHECK(entry->view_mode == nc::viewer::ViewMode::Table);
        nc::viewer::ResetViewerModeSettings(viewer.config);
    }
}

TEST_CASE("Entering Table mode closes the byte search", "[.tablemode]")
{
    Setup();
    @autoreleasepool {
        ViewerOnScreen viewer;
        const auto path = viewer.dir.directory / "rows.csv";
        WriteRows(path, 100);
        REQUIRE(viewer.Open(path.native(), NativeHost()));
        CHECK(viewer.Key(@"1"));
        [viewer.controller onMainMenuPerformFindAction:nil];
        REQUIRE_FALSE(viewer.view.searchView.hidden);
        viewer.view.footer.mode = nc::viewer::ViewMode::Table; // picked in the footer's mode menu
        CHECK(viewer.view.mode == nc::viewer::ViewMode::Table);
        CHECK(viewer.view.searchView.hidden);
    }
}

TEST_CASE("Table mode opens local files through the Viewer's privileged I/O route", "[.tablemode]")
{
    Setup();
    CountingIO io;
    [NCViewerTableModeView setLocalFileIOForTests:&io];
    @autoreleasepool {
        ViewerOnScreen viewer;
        const auto path = viewer.dir.directory / "routed.csv";
        WriteRows(path, 100);
        REQUIRE(viewer.Open(path.native(), NativeHost()));
        REQUIRE(RunUntil([&] { return viewer.TableShowsRow(@"row 1"); }, std::chrono::seconds(20)));
        CHECK(io.opens >= 1);
        CHECK(io.last_path == path.native());
    }
    [NCViewerTableModeView setLocalFileIOForTests:nullptr];
}

TEST_CASE("A UTF-16 file too large for the table opens as Text", "[.tablemode]")
{
    Setup();
    @autoreleasepool {
        ViewerOnScreen viewer;
        const auto path = viewer.dir.directory / "huge.csv";
        {
            std::ofstream out(path, std::ios::binary);
            out << "\xFF\xFE" << std::string("a\0,\0b\0\n\0", 8);
        }
        std::filesystem::resize_file(path, (256 << 20) + 4096); // sparse: takes no disk space
        REQUIRE(viewer.Open(path.native(), NativeHost()));
        RunUntil([&] { return viewer.view.mode == nc::viewer::ViewMode::Text; }, std::chrono::seconds(10));
        CHECK(viewer.view.mode == nc::viewer::ViewMode::Text);
        CHECK(nc::viewer::ExtensionModes(viewer.config).empty()); // Text is not remembered for .csv
    }
}

TEST_CASE("Returning to Table from a forced mode closes the byte search", "[.tablemode]")
{
    Setup();
    @autoreleasepool {
        ViewerOnScreen viewer;
        const auto path = viewer.dir.directory / "rows.csv";
        WriteRows(path, 100);
        REQUIRE(viewer.Open(path.native(), NativeHost()));
        REQUIRE(viewer.view.mode == nc::viewer::ViewMode::Table);
        viewer.config.Set(nc::viewer::ForcedViewerModeKey, static_cast<int>(nc::viewer::ViewMode::Text));
        REQUIRE(RunUntil([&] { return viewer.view.mode == nc::viewer::ViewMode::Text; }, std::chrono::seconds(5)));
        [viewer.controller onMainMenuPerformFindAction:nil];
        REQUIRE_FALSE(viewer.view.searchView.hidden);
        viewer.config.Set(nc::viewer::ForcedViewerModeKey, nc::viewer::AutomaticFileTypeMode);
        REQUIRE(RunUntil([&] { return viewer.view.mode == nc::viewer::ViewMode::Table; }, std::chrono::seconds(5)));
        CHECK(viewer.view.searchView.hidden);
    }
}

TEST_CASE("A UTF-16 file shown as Text because it is too large keeps Table in the history", "[.tablemode]")
{
    Setup();
    @autoreleasepool {
        ViewerOnScreen viewer;
        const auto preset = nc::viewer::FileTypePresets[std::to_underlying(nc::viewer::FileTypeGroup::Table)].key;
        viewer.config.Set(preset, nc::viewer::AutomaticFileTypeMode); // the history decides
        viewer.config.Set(nc::viewer::RememberFileTypeModesKey, false);
        const auto path = viewer.dir.directory / "huge.csv";
        {
            std::ofstream out(path, std::ios::binary);
            out << "\xFF\xFE" << std::string("a\0,\0b\0\n\0", 8);
        }
        std::filesystem::resize_file(path, (256 << 20) + 4096);
        viewer.history.AddEntry({.path = path.native(), .view_mode = nc::viewer::ViewMode::Table});
        REQUIRE(viewer.Open(path.native(), NativeHost()));
        REQUIRE(RunUntil([&] { return viewer.view.mode == nc::viewer::ViewMode::Text; }, std::chrono::seconds(10)));
        [viewer.controller saveFileState];
        const auto entry = viewer.history.EntryByPath(path.native());
        REQUIRE(entry);
        CHECK(entry->view_mode == nc::viewer::ViewMode::Table);
        nc::viewer::ResetViewerModeSettings(viewer.config);
    }
}

TEST_CASE("A large UTF-16 file shown as Text keeps Table in the history when a mode is forced", "[.tablemode]")
{
    Setup();
    @autoreleasepool {
        ViewerOnScreen viewer;
        const auto preset = nc::viewer::FileTypePresets[std::to_underlying(nc::viewer::FileTypeGroup::Table)].key;
        viewer.config.Set(preset, nc::viewer::AutomaticFileTypeMode);
        const auto path = viewer.dir.directory / "huge.csv";
        {
            std::ofstream out(path, std::ios::binary);
            out << "\xFF\xFE" << std::string("a\0,\0b\0\n\0", 8);
        }
        std::filesystem::resize_file(path, (256 << 20) + 4096);
        viewer.history.AddEntry({.path = path.native(), .view_mode = nc::viewer::ViewMode::Table});
        REQUIRE(viewer.Open(path.native(), NativeHost()));
        REQUIRE(RunUntil([&] { return viewer.view.mode == nc::viewer::ViewMode::Text; }, std::chrono::seconds(10)));
        viewer.config.Set(nc::viewer::ForcedViewerModeKey, static_cast<int>(nc::viewer::ViewMode::Preview));
        REQUIRE(RunUntil([&] { return viewer.view.mode == nc::viewer::ViewMode::Preview; }, std::chrono::seconds(5)));
        [viewer.controller saveFileState];
        CHECK(viewer.history.EntryByPath(path.native())->view_mode == nc::viewer::ViewMode::Table);
        nc::viewer::ResetViewerModeSettings(viewer.config);
        RunUntil([] { return false; }, std::chrono::milliseconds(300));
    }
}

TEST_CASE("Picking Text for a large UTF-16 file shown as Text keeps Text in the history", "[.tablemode]")
{
    Setup();
    @autoreleasepool {
        ViewerOnScreen viewer;
        const auto preset = nc::viewer::FileTypePresets[std::to_underlying(nc::viewer::FileTypeGroup::Table)].key;
        viewer.config.Set(preset, nc::viewer::AutomaticFileTypeMode);
        viewer.config.Set(nc::viewer::RememberFileTypeModesKey, false);
        const auto path = viewer.dir.directory / "huge.csv";
        {
            std::ofstream out(path, std::ios::binary);
            out << "\xFF\xFE" << std::string("a\0,\0b\0\n\0", 8);
        }
        std::filesystem::resize_file(path, (256 << 20) + 4096);
        viewer.history.AddEntry({.path = path.native(), .view_mode = nc::viewer::ViewMode::Table});
        REQUIRE(viewer.Open(path.native(), NativeHost()));
        REQUIRE(RunUntil([&] { return viewer.view.mode == nc::viewer::ViewMode::Text; }, std::chrono::seconds(10)));
        CHECK(viewer.Key(@"1")); // Text, chosen by the user
        [viewer.controller saveFileState];
        CHECK(viewer.history.EntryByPath(path.native())->view_mode == nc::viewer::ViewMode::Text);
        nc::viewer::ResetViewerModeSettings(viewer.config);
    }
}

TEST_CASE("Cmd-4 switches only a table file to Table and leaves the key free otherwise", "[.tablemode]")
{
    Setup();
    @autoreleasepool {
        ViewerOnScreen viewer;
        const auto path = viewer.dir.directory / "notes.txt";
        std::ofstream(path) << "plain text\n";
        REQUIRE(viewer.Open(path.native(), NativeHost()));
        CHECK(viewer.view.mode == nc::viewer::ViewMode::Text);
        CHECK_FALSE(viewer.Key(@"4")); // left to Go > Volumes
        CHECK(viewer.view.mode == nc::viewer::ViewMode::Text);
        CHECK(viewer.Key(@"2"));
        CHECK(viewer.view.mode == nc::viewer::ViewMode::Hex);
    }
    @autoreleasepool {
        ViewerOnScreen viewer;
        const auto path = viewer.dir.directory / "rows.csv";
        WriteRows(path, 10);
        REQUIRE(viewer.Open(path.native(), NativeHost()));
        CHECK(viewer.Key(@"1"));
        CHECK(viewer.view.mode == nc::viewer::ViewMode::Text);
        CHECK(viewer.Key(@"4"));
        CHECK(viewer.view.mode == nc::viewer::ViewMode::Table);
    }
}

TEST_CASE("Table mode reads a CSV file in an archive from the Viewer's staged data", "[.tablemode]")
{
    Setup();
    @autoreleasepool {
        ViewerOnScreen viewer;
        const auto csv = viewer.dir.directory / "inside.csv";
        WriteRows(csv, 3000);
        const auto zip = viewer.dir.directory / "data.zip";
        const auto command =
            fmt::format("cd '{}' && /usr/bin/zip -q data.zip inside.csv", viewer.dir.directory.native());
        REQUIRE(std::system(command.c_str()) == 0);
        std::filesystem::remove(csv);
        const auto archive = std::make_shared<nc::vfs::ArchiveHost>(zip.native(), NativeHost());
        // Staged for random access as the Viewer's opener does for archives (without its progress sheet).
        const auto original = archive->CreateFile("/inside.csv");
        REQUIRE(original);
        const auto staged = std::make_shared<VFSSeqToRandomROWrapperFile>(*original);
        REQUIRE(staged->Open(VFSFlags::OF_Read | VFSFlags::OF_ShLock, nullptr, nullptr));
        const auto file_window = std::make_shared<nc::vfs::FileWindow>();
        REQUIRE(file_window->Attach(staged));
        viewer.MakeView();
        [viewer.view setFile:file_window
                    encoding:nc::utility::Encoding::ENCODING_UTF8
                        mode:nc::viewer::ViewMode::Table
                    language:std::nullopt];
        CHECK(viewer.view.mode == nc::viewer::ViewMode::Table);
        REQUIRE(RunUntil([&] { return viewer.TableShowsRow(@"row 1"); }, std::chrono::seconds(20)));
        NCViewerTableModeView *const table = viewer.Table();
        RunUntil([&] { return [Evaluate(table.host.webView, @"indexComplete") boolValue]; }, std::chrono::seconds(10));
        CHECK([Evaluate(table.host.webView, @"fileRows") intValue] == 3000);
        // No temporary copy was made.
        std::size_t temporary_files = 0;
        for( const auto &entry : std::filesystem::recursive_directory_iterator(viewer.dir.directory / "temp") )
            temporary_files += entry.is_regular_file() ? 1 : 0;
        CHECK(temporary_files == 0);
    }
}

TEST_CASE("Table mode reads a file through its own handle of the virtual file system", "[.tablemode]")
{
    Setup();
    NCViewerTableModeView.readsLocalFilesThroughVFS = true; // the route of SFTP and similar files
    @autoreleasepool {
        ViewerOnScreen viewer;
        const auto path = viewer.dir.directory / "remote.tsv";
        {
            std::ofstream out(path);
            out << "a\tb\n";
            for( int i = 0; i < 5000; ++i )
                out << i << "\tvalue " << i << '\n';
        }
        REQUIRE(viewer.Open(path.native(), NativeHost()));
        REQUIRE(RunUntil([&] { return viewer.TableShowsRow(@"value 0"); }, std::chrono::seconds(20)));
        NCViewerTableModeView *const table = viewer.Table();
        RunUntil([&] { return [Evaluate(table.host.webView, @"indexComplete") boolValue]; }, std::chrono::seconds(10));
        CHECK([Evaluate(table.host.webView, @"fileRows") intValue] == 5000);
        CHECK([Evaluate(table.host.webView, @"colCount") intValue] == 2);
    }
    NCViewerTableModeView.readsLocalFilesThroughVFS = false;
}

// One scenario per process, as the peak cannot be reset:
//   DAS_TABLE_SORT_FILE=<csv> DAS_TABLE_SORT_SCENARIO=sort|reverse|leave|clicks ViewerUT "[.tablemode-sortpeak]"
TEST_CASE("Table mode's peak memory while sorting", "[.tablemode-sortpeak]")
{
    Setup();
    const char *const file = std::getenv("DAS_TABLE_SORT_FILE");
    const std::string scenario =
        std::getenv("DAS_TABLE_SORT_SCENARIO") ? std::getenv("DAS_TABLE_SORT_SCENARIO") : "sort";
    REQUIRE(file);
    @autoreleasepool {
        TableOnScreen table{std::filesystem::path{file}};
        REQUIRE(RunUntil([&] { return *table.painted > 0; }, std::chrono::seconds(20)));
        WKWebView *const web = table.Web();
        REQUIRE(RunUntil([&] { return [Evaluate(web, @"indexComplete") boolValue]; }, std::chrono::seconds(60)));
        const double before = PeakFootprintMB();
        const auto wait_done = [&] {
            RunUntil([&] { return [Evaluate(web, @"!queryBusy") boolValue]; }, std::chrono::seconds(60));
        };
        const double started = CACurrentMediaTime();
        if( scenario == "sort" ) {
            Evaluate(web, @"sortBy(0)");
            wait_done();
        }
        else if( scenario == "reverse" ) {
            Evaluate(web, @"sortBy(0)");
            wait_done();
            Evaluate(web, @"sortBy(0)"); // the same column again: descending
            wait_done();
        }
        else if( scenario == "clicks" ) {
            Evaluate(web, @"sortBy(0); sortBy(0); sortBy(1); sortBy(2); sortBy(0)");
            wait_done();
        }
        else if( scenario == "leave" ) {
            Evaluate(web, @"sortBy(0)");
            RunUntil([] { return false; }, std::chrono::milliseconds(100));
            [table.view removeFromSuperview]; // the Viewer moves on mid-sort
        }
        const double elapsed = (CACurrentMediaTime() - started) * 1000.;
        RunUntil([] { return false; }, std::chrono::seconds(2));
        fmt::println("{}: {} rows, peak footprint {:.0f} MB before, {:.0f} MB after ({:.0f} ms); now {:.0f} MB, "
                     "heap in use {:.0f} MB, at most {} queries at once",
                     scenario,
                     [Evaluate(web, @"fileRows") intValue],
                     before,
                     PeakFootprintMB(),
                     elapsed,
                     FootprintMB(),
                     HeapInUseMB(),
                     NCViewerTableModeHost.maxConcurrentQueries);
    }
}

static std::vector<std::filesystem::path> Samples()
{
    std::vector<std::filesystem::path> files;
    if( const char *dir = std::getenv("DAS_TABLE_SAMPLES") )
        for( const auto &entry : std::filesystem::directory_iterator(dir) )
            if( entry.path().extension() == ".csv" )
                files.push_back(entry.path());
    std::ranges::sort(files);
    return files;
}

TEST_CASE("Table mode timing, memory and rapid switching on large files", "[.tablemode-perf]")
{
    Setup();
    const auto files = Samples();
    REQUIRE(!files.empty());
    TestTheme theme;
    NSWindow *const window = MakeWindow();
    NSView *const container = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 900, 600)];
    window.contentView = container;

    // The longest gap between ticks of a 5 ms main-thread timer: how long the UI could freeze.
    __block double last_tick = CACurrentMediaTime();
    __block double longest_stall = 0;
    NSTimer *const ticker = [NSTimer scheduledTimerWithTimeInterval:0.005
                                                            repeats:true
                                                              block:^(NSTimer *) {
                                                                const double now = CACurrentMediaTime();
                                                                longest_stall =
                                                                    std::max(longest_stall, now - last_tick);
                                                                last_tick = now;
                                                              }];

    const auto open = [&](const std::filesystem::path &_path, bool _wait_for_index) {
        const auto painted = std::make_shared<double>(-1);
        const auto complete = std::make_shared<bool>(false);
        const double started = CACurrentMediaTime();
        double wall = -1;
        double index_ms = -1;
        @autoreleasepool {
            NCViewerTableModeView *const view = [[NCViewerTableModeView alloc] initWithFrame:container.bounds
                                                                                        path:_path
                                                                                       theme:theme];
            view.translatesAutoresizingMaskIntoConstraints = true;
            view.frame = container.bounds;
            view.host.firstRowsPainted = ^(double _ms) {
              *painted = _ms;
            };
            view.host.indexProgressed = ^(NSInteger, BOOL _complete) {
              *complete = _complete;
            };
            [container addSubview:view];
            RunUntil([&] { return *painted >= 0; }, std::chrono::seconds(20));
            wall = (CACurrentMediaTime() - started) * 1000.;
            if( _wait_for_index ) {
                RunUntil([&] { return *complete; }, std::chrono::seconds(60));
                index_ms = (CACurrentMediaTime() - started) * 1000.;
            }
            const std::string footprint =
                fmt::format("{:.0f} MB (heap in use {:.0f} MB)", FootprintMB(), HeapInUseMB());
            if( _wait_for_index ) {
                // Sort by the first column, then filter, over the whole file.
                WKWebView *const web = view.host.webView;
                for( NSString *query : @[@"sortBy(0)", @"setFilter('1')"] ) {
                    const double query_started = CACurrentMediaTime();
                    Evaluate(web, [query stringByAppendingString:@"; queryBusy = 'waiting'"]);
                    RunUntil([&] { return [Evaluate(web, @"!queryBusy") boolValue]; }, std::chrono::seconds(60));
                    fmt::println("  {} {} {} took {:.0f} ms for {} rows, footprint {:.0f} MB, heap in use {:.0f} MB",
                                 _path.filename().string().substr(0, 2),
                                 query.UTF8String,
                                 "query",
                                 (CACurrentMediaTime() - query_started) * 1000.,
                                 [Evaluate(web, @"viewCount") intValue],
                                 FootprintMB(),
                                 HeapInUseMB());
                }
            }
            const char *const what = view.host.lastPaintWasLayoutOnly ? "laid out" : "painted";
            [view removeFromSuperview];
            return std::tuple{*painted, wall, index_ms, footprint, what};
        }
    };

    // Warm WebKit up once, as the app has after its first web page.
    const double before = FootprintMB();
    {
        const auto [painted, wall, index_ms, footprint, what] = open(files.front(), false);
        fmt::println("cold start (first web view in the process): {} first rows {} after {:.0f} ms ({:.0f} ms wall)",
                     files.front().filename().string(),
                     what,
                     painted,
                     wall);
    }
    for( const auto &file : files ) {
        longest_stall = 0;
        last_tick = CACurrentMediaTime();
        const auto [painted, wall, index_ms, footprint, what] = open(file, true);
        fmt::println("{}: {:.0f} MB, first rows {} after {:.0f} ms ({:.0f} ms wall), index complete after "
                     "{:.0f} ms, footprint {} with the file open, longest main-thread stall {:.0f} ms",
                     file.filename().string(),
                     static_cast<double>(std::filesystem::file_size(file)) / 1048576.,
                     what,
                     painted,
                     wall,
                     index_ms,
                     footprint,
                     longest_stall * 1000.);
        CHECK(painted >= 0);
    }
    RunUntil([] { return false; }, std::chrono::milliseconds(500));
    fmt::println("footprint before the first file {:.0f} MB, after closing all {:.0f} MB, heap in use {:.0f} MB",
                 before,
                 FootprintMB(),
                 HeapInUseMB());

    // Rapid switching: a new view per step, as the opposite-panel Viewer does, every 30 ms.
    std::vector<__weak NCViewerTableModeHost *> hosts;
    std::vector<__weak WKWebView *> webs;
    longest_stall = 0;
    last_tick = CACurrentMediaTime();
    const double started = CACurrentMediaTime();
    for( int step = 0; step < 60; ++step ) {
        double t0 = 0;
        double t1 = 0;
        double t2 = 0;
        double t3 = 0;
        double t4 = 0;
        @autoreleasepool {
            t0 = CACurrentMediaTime();
            NCViewerTableModeView *const view = [[NCViewerTableModeView alloc] initWithFrame:container.bounds
                                                                                        path:files[step % files.size()]
                                                                                       theme:theme];
            view.translatesAutoresizingMaskIntoConstraints = true;
            view.frame = container.bounds;
            t1 = CACurrentMediaTime();
            [container addSubview:view];
            hosts.push_back(view.host);
            webs.push_back(view.host.webView);
            t2 = CACurrentMediaTime();
            RunUntil([] { return false; }, std::chrono::milliseconds(30));
            t3 = CACurrentMediaTime();
            [view removeFromSuperview];
        }
        t4 = CACurrentMediaTime();
        if( t4 - t0 > 0.2 )
            fmt::println("  slow step {}: create {:.0f} ms, add {:.0f} ms, run {:.0f} ms, remove and release {:.0f} ms",
                         step,
                         (t1 - t0) * 1000.,
                         (t2 - t1) * 1000.,
                         (t3 - t2) * 1000.,
                         (t4 - t3) * 1000.);
    }
    const double switching_ms = (CACurrentMediaTime() - started) * 1000.;
    RunUntil([&] { return std::ranges::all_of(hosts, [](NCViewerTableModeHost *_h) { return _h == nil; }); },
             std::chrono::seconds(10));
    const auto alive = std::ranges::count_if(hosts, [](NCViewerTableModeHost *_h) { return _h != nil; });
    RunUntil([] { return false; }, std::chrono::seconds(2));
    fmt::println("rapid switching: 60 steps in {:.0f} ms, longest main-thread stall {:.0f} ms, hosts still alive {}, "
                 "footprint afterwards {:.0f} MB, heap in use {:.0f} MB",
                 switching_ms,
                 longest_stall * 1000.,
                 alive,
                 FootprintMB(),
                 HeapInUseMB());
    CHECK(alive == 0);
    // All steps shared the parked web view, which is released when dropped.
    std::vector<WKWebView *> distinct;
    for( WKWebView *web : webs )
        if( web && std::ranges::find(distinct, web) == distinct.end() )
            distinct.push_back(web);
    fmt::println("web views used by the 60 steps: {}", distinct.size());
    distinct.clear();
    [NCViewerTableModeHost dropParkedWebView];
    RunUntil([&] { return std::ranges::all_of(webs, [](WKWebView *_w) { return _w == nil; }); },
             std::chrono::seconds(10));
    CHECK(std::ranges::all_of(webs, [](WKWebView *_w) { return _w == nil; }));

    [ticker invalidate];
    [window close];
}

TEST_CASE("Viewer footer displays live mode shortcuts and focus-scoped keys ignore unfocused viewers")
{
    Setup();
    @autoreleasepool {
        ViewerOnScreen viewer;
        const auto txt_path = viewer.dir.directory / "note.txt";
        {
            std::ofstream out(txt_path);
            out << "hello world\n";
        }
        REQUIRE(viewer.Open(txt_path.native(), NativeHost()));

        // Locate the mode popup button inside the footer.
        NSPopUpButton *mode_button = nil;
        for( NSView *sub in viewer.view.footer.subviews ) {
            if( NSPopUpButton *const btn = nc::objc_cast<NSPopUpButton>(sub) ) {
                if( [btn.menu itemWithTag:static_cast<int>(nc::viewer::ViewMode::Text)] != nil ) {
                    mode_button = btn;
                    break;
                }
            }
        }
        REQUIRE(mode_button != nil);

        NSMenuItem *const text_item = [mode_button.menu itemWithTag:static_cast<int>(nc::viewer::ViewMode::Text)];
        NSMenuItem *const hex_item = [mode_button.menu itemWithTag:static_cast<int>(nc::viewer::ViewMode::Hex)];
        NSMenuItem *const ql_item = [mode_button.menu itemWithTag:static_cast<int>(nc::viewer::ViewMode::Preview)];
        NSMenuItem *const table_item = [mode_button.menu itemWithTag:static_cast<int>(nc::viewer::ViewMode::Table)];
        REQUIRE(text_item != nil);
        REQUIRE(hex_item != nil);
        REQUIRE(ql_item != nil);
        REQUIRE(table_item != nil);

        CHECK([ql_item.title isEqualToString:@"Quick Look"]);
        CHECK([text_item.keyEquivalent isEqualToString:@"1"]);
        CHECK(text_item.keyEquivalentModifierMask == (NSEventModifierFlagOption | NSEventModifierFlagCommand));
        CHECK([hex_item.keyEquivalent isEqualToString:@"2"]);
        CHECK([ql_item.keyEquivalent isEqualToString:@"3"]);
        // Non-table file hides Table and clears its key equivalent.
        CHECK(table_item.hidden);
        CHECK_FALSE(table_item.enabled);
        CHECK([table_item.keyEquivalent isEqualToString:@""]);

        // Put keyboard focus on a sibling view outside the Viewer (as in opposite-panel mode).
        NSTextField *const outside = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 50, 20)];
        [viewer.window.contentView addSubview:outside];
        [viewer.window makeFirstResponder:outside];

        // ViewerVisible shortcuts (Opt-Cmd-1/2/3) still switch modes while visible.
        CHECK(viewer.Key(@"2"));
        CHECK(viewer.view.mode == nc::viewer::ViewMode::Hex);
        CHECK(viewer.Key(@"1"));
        CHECK(viewer.view.mode == nc::viewer::ViewMode::Text);

        // ViewerFocused shortcuts (Cmd-R, Cmd-L) do NOT steal keys while focus is outside the Viewer.
        CHECK_FALSE(viewer.Key(@"r", NSEventModifierFlagCommand));
        CHECK_FALSE(viewer.Key(@"l", NSEventModifierFlagCommand));

        // When window itself is firstResponder (e.g. Quick Look mode or newly opened floating Viewer),
        // dedicated Viewer hosts set window.nextResponder = controller so Cmd-R still works, while
        // opposite-panel windows do not.
        [viewer.window makeFirstResponder:viewer.window];
        CHECK_FALSE(viewer.Key(@"r", NSEventModifierFlagCommand));
        NSResponder *const prev_next = viewer.window.nextResponder;
        viewer.window.nextResponder = viewer.controller;
        CHECK(viewer.Key(@"r", NSEventModifierFlagCommand));
        viewer.window.nextResponder = prev_next;

        // When focus is inside the Viewer, Cmd-R is handled.
        [viewer.window makeFirstResponder:viewer.view.keyboardResponder];
        CHECK(viewer.Key(@"r", NSEventModifierFlagCommand));

        // Hidden Viewer consumes no shortcuts at all.
        viewer.view.hidden = true;
        CHECK_FALSE(viewer.Key(@"2"));
        CHECK_FALSE(viewer.Key(@"r", NSEventModifierFlagCommand));
        viewer.view.hidden = false;
    }
}

} // namespace ViewerTableModeViewTests
