// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
// The Table mode in an offscreen window. These cases start WebKit, so they are hidden: run them with
//   ViewerUT "[.tablemode]"
// and, to time the first rows and measure memory on large files,
//   DAS_TABLE_SAMPLES=<folder with .csv files> ViewerUT "[.tablemode-perf]"
#include "Tests.h"
#include "../source/TableModeHost.h"
#include <Viewer/TableModeView.h>
#include <Viewer/Theme.h>
#include <Cocoa/Cocoa.h>
#include <QuartzCore/QuartzCore.h>
#include <mach/mach.h>
#include <malloc/malloc.h>
#include <algorithm>
#include <chrono>
#include <cstdlib>
#include <filesystem>
#include <fmt/format.h>
#include <fstream>
#include <functional>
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
    [view attachToNewFilepath:small];
    WKWebView *const web = view.host.webView;
    REQUIRE(RunUntil([&] { return *painted > 0; }, std::chrono::seconds(20)));
    RunUntil([] { return false; }, std::chrono::milliseconds(300));
    CHECK(*painted == 1);
    CHECK([Evaluate(web, @"document.querySelector('#csv-thead th:nth-child(2)').textContent") isEqualToString:@"left"]);
    CHECK([Evaluate(web, @"fileRows") intValue] == 1);

    [view attachToNewFilepath:empty];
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

} // namespace ViewerTableModeViewTests
