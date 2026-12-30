// Copyright (C) 2026 Michael Kazakov and Nimble Commander-Fork contributors. Subject to GNU General Public License
// version 3.
#include "Tests.h"
#include "HexModeView.h"
#include "Highlighting/SettingsStorage.h"
#include "Localizable.h"
#include "Theme.h"
#include "ViewerView.h"

#include <Base/algo.h>
#include <Config/ConfigImpl.h>
#include <Config/NonPersistentOverwritesStorage.h>
#include <Utility/FontExtras.h>
#include <Utility/ObjCpp.h>
#include <Utility/TemporaryFileStorageImpl.h>
#include <VFS/FileWindow.h>
#include <VFS/Host.h>
#include <VFS/VFSGenericMemReadOnlyFile.h>

#include <cmath>
#include <string>

#define PREFIX "NCViewerHexModeView "

@interface NCViewerHexModeView (HexViewerTests)
- (BOOL)validateUserInterfaceItem:(id<NSValidatedUserInterfaceItem>)_item;
@end

@interface HexTestWindow : NSWindow
@property(nonatomic, copy) NSArray<NSEvent *> *hexDragEvents;
@end

@implementation HexTestWindow
@synthesize hexDragEvents;

- (NSEvent *)nextEventMatchingMask:(NSEventMask)_mask
{
    if( _mask != (NSEventMaskLeftMouseDragged | NSEventMaskLeftMouseUp) )
        return [super nextEventMatchingMask:_mask];
    // Feed the real mouseDown: tracking loop without posting app-wide events or blocking.
    NSEvent *const event = self.hexDragEvents.firstObject;
    if( event )
        self.hexDragEvents = [self.hexDragEvents subarrayWithRange:NSMakeRange(1, self.hexDragEvents.count - 1)];
    return event;
}
@end

using namespace nc::viewer;

namespace {

struct DummyHexTheme : Theme {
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

struct HexContext {
    explicit HexContext(std::string_view _bytes, int _window_size = nc::vfs::FileWindow::DefaultWindowSize)
    {
        file = std::make_shared<nc::vfs::GenericMemReadOnlyFile>("/sample.bin", nc::vfs::Host::DummyHost(), _bytes);
        REQUIRE(file->Open(nc::vfs::Flags::OF_Read));
        window = std::make_shared<nc::vfs::FileWindow>(file, _window_size);
        backend = std::make_shared<DataBackend>(window, nc::utility::Encoding::ENCODING_UTF8);
    }
    std::shared_ptr<nc::vfs::GenericMemReadOnlyFile> file;
    std::shared_ptr<nc::vfs::FileWindow> window;
    std::shared_ptr<DataBackend> backend;
};

void RenderOffscreen(NCViewerHexModeView *_view)
{
    [_view layoutSubtreeIfNeeded];
    NSBitmapImageRep *const rep = [_view bitmapImageRepForCachingDisplayInRect:_view.bounds];
    REQUIRE(rep != nil);
    [_view cacheDisplayInRect:_view.bounds toBitmapImageRep:rep];
}

[[clang::no_destroy]] DummyHexTheme g_Theme;

struct ViewerFixture {
    explicit ViewerFixture(NSSize _size = NSMakeSize(420., 300.))
    {
        [NSApplication sharedApplication];
        // The shared preview pool retains observers after each fixture is destroyed.
        [[clang::no_destroy]] static nc::config::ConfigImpl config{
            R"({"viewer":{"enableHighlighting":false,"ultraViewer":{"keptPreviews":0,"inLowPowerMode":false}}})",
            std::make_shared<nc::config::NonPersistentOverwritesStorage>("{}")};
        const auto rect = NSMakeRect(0., 0., _size.width, _size.height);
        window = [[HexTestWindow alloc] initWithContentRect:rect
                                                  styleMask:NSWindowStyleMaskBorderless
                                                    backing:NSBackingStoreBuffered
                                                      defer:false];
        window.releasedWhenClosed = false;
        view = [[NCViewerView alloc] initWithFrame:rect
                                       tempStorage:temp
                                            config:config
                                             theme:std::make_unique<DummyHexTheme>()
                              highlightingSettings:highlighting];
        window.contentView = view;
    }

    ~ViewerFixture()
    {
        [view detachFromFile];
        [window close];
    }

    void Attach(const HexContext &_ctx, ViewMode _mode = ViewMode::Hex)
    {
        [view setKnownFile:_ctx.window encoding:nc::utility::Encoding::ENCODING_UTF8 mode:_mode language:std::nullopt];
        [view layoutSubtreeIfNeeded];
    }

    void Resize(NSSize _size)
    {
        [window setContentSize:_size];
        [view layoutSubtreeIfNeeded];
    }

    [[nodiscard]] NCViewerHexModeView *Hex() const
    {
        for( NSView *subview in view.subviews )
            if( auto *hex = nc::objc_cast<NCViewerHexModeView>(subview) )
                return hex;
        return nil;
    }

    nc::utility::TemporaryFileStorageImpl temp{NSTemporaryDirectory().fileSystemRepresentation, "viewer-ut"};
    hl::DummySettingsStorage highlighting;
    NCViewerView *view = nil;
    HexTestWindow *window = nil;
};

NSSize ViewerSizeForRows(int _rows)
{
    const double lh = nc::utility::FontGeometryInfo{g_Theme.Font()}.LineHeight();
    // Wide enough for 32 B without a horizontal scroller, inspector hidden.
    return NSMakeSize(1400., 20. + std::ceil(lh) + 8. + 2. + (_rows * lh));
}

NSEvent *HexMouseEventAt(NCViewerHexModeView *_hex, NSEventType _type, NSPoint _point, int _clicks = 1)
{
    return [NSEvent mouseEventWithType:_type
                              location:[_hex convertPoint:_point toView:nil]
                         modifierFlags:0
                             timestamp:0.
                          windowNumber:_hex.window.windowNumber
                               context:nil
                           eventNumber:0
                            clickCount:_clicks
                              pressure:0.];
}

NSEvent *HexMouseEvent(NCViewerHexModeView *_hex, NSEventType _type, int _byte_slot, int _visible_row, int _clicks = 1)
{
    const nc::utility::FontGeometryInfo font{g_Theme.Font()};
    const double width = font.PreciseMonospaceWidth();
    const int column = _byte_slot / 8;
    const double column_x = std::floor(8. + (8. * width) + 24. + (column * ((23. * width) + 14.)));
    const double x = column_x + ((_byte_slot % 8) * (3. * width)) + 1.;
    const double y = std::ceil(font.LineHeight()) + 8. + 2. + ((_visible_row + 0.5) * font.LineHeight());
    return HexMouseEventAt(_hex, _type, NSMakePoint(x, y), _clicks);
}

} // namespace

TEST_CASE(PREFIX "Adaptive bytes per row and manual overrides")
{
    const std::string data(128, 'M');
    HexContext ctx{data};
    auto *const view = [[NCViewerHexModeView alloc] initWithFrame:NSMakeRect(0., 0., 420., 300.)
                                                          backend:ctx.backend
                                                            theme:g_Theme];
    CHECK(view.bytesPerRowMode == HexBytesPerRowMode::Auto);
    CHECK(view.effectiveBytesPerRow == 8);

    view.frame = NSMakeRect(0., 0., 760., 300.);
    CHECK(view.effectiveBytesPerRow == 16);

    view.frame = NSMakeRect(0., 0., 1400., 300.);
    CHECK(view.effectiveBytesPerRow == 32);

    view.bytesPerRowMode = HexBytesPerRowMode::Bytes8;
    CHECK(view.effectiveBytesPerRow == 8);
    view.bytesPerRowMode = HexBytesPerRowMode::Bytes16;
    CHECK(view.effectiveBytesPerRow == 16);
    view.bytesPerRowMode = HexBytesPerRowMode::Bytes32;
    CHECK(view.effectiveBytesPerRow == 32);

    view.inspectorBigEndian = true;
    CHECK(view.inspectorBigEndian);
    view.inspectorVisible = false;
    CHECK_FALSE(view.inspectorVisible);
    RenderOffscreen(view);
    view.inspectorVisible = true;
    CHECK(view.inspectorVisible);
    RenderOffscreen(view);
}

TEST_CASE(PREFIX "Changing the first byte changes the visible hex digits")
{
    [NSApplication sharedApplication];
    const nc::utility::FontGeometryInfo font{g_Theme.Font()};
    const double width = font.PreciseMonospaceWidth();
    const double first_column = std::floor(8. + (8. * width) + 24.);
    const double first_row = std::ceil(font.LineHeight()) + 8. + 2.;
    const auto rectangle = NSMakeRect(first_column, first_row, std::ceil(2. * width), std::ceil(font.LineHeight()));
    const auto pixels = [&](const char *_bytes) {
        HexContext ctx{_bytes};
        auto *const hex = [[NCViewerHexModeView alloc] initWithFrame:NSMakeRect(0., 0., 700., 260.)
                                                             backend:ctx.backend
                                                               theme:g_Theme];
        hex.inspectorVisible = false;
        [hex layoutSubtreeIfNeeded];
        NSBitmapImageRep *const rep = [hex bitmapImageRepForCachingDisplayInRect:rectangle];
        REQUIRE(rep != nil);
        [hex cacheDisplayInRect:rectangle toBitmapImageRep:rep];
        REQUIRE(rep.bitmapData != nullptr);
        return [NSData dataWithBytes:rep.bitmapData length:static_cast<NSUInteger>(rep.bytesPerPlane)];
    };

    CHECK_FALSE([pixels("a") isEqualToData:pixels("f")]);
}

TEST_CASE(PREFIX "Offscreen render succeeds for empty and mixed binary files")
{
    SECTION("Empty file")
    {
        HexContext ctx{""};
        auto *const view = [[NCViewerHexModeView alloc] initWithFrame:NSMakeRect(0., 0., 700., 260.)
                                                              backend:ctx.backend
                                                                theme:g_Theme];
        RenderOffscreen(view);
    }
    SECTION("PNG header plus UTF-8 text")
    {
        const std::string payload = std::string{"\x89PNG\r\n\x1A\n\x00\x00\x00\rIHDR", 16} +
                                    std::string{reinterpret_cast<const char *>(u8"你好世界!")};
        HexContext ctx{payload};
        auto *const view = [[NCViewerHexModeView alloc] initWithFrame:NSMakeRect(0., 0., 700., 260.)
                                                              backend:ctx.backend
                                                                theme:g_Theme];
        RenderOffscreen(view);
    }
}

TEST_CASE(PREFIX "Double-clicking a UTF-8 continuation byte selects only that raw byte")
{
    HexContext ctx{"\xC3\xA9"};
    ViewerFixture viewer;
    viewer.Attach(ctx);
    NCViewerHexModeView *const hex = viewer.Hex();
    REQUIRE(hex != nil);
    [hex mouseDown:HexMouseEvent(hex, NSEventTypeLeftMouseDown, 1, 0, 2)];

    CHECK(viewer.view.selectionInFile.location == 1);
    CHECK(viewer.view.selectionInFile.length == 1);
    CHECK([viewer.view SelectionWithinWindow].location == 1);
    CHECK([viewer.view SelectionWithinWindow].length == 1);
    CHECK([viewer.view SelectionWithinWindowUnichars].location == 1);
    CHECK([viewer.view SelectionWithinWindowUnichars].length == 0);
}

TEST_CASE(PREFIX "Text-to-Hex switching with a nondefault row width keeps the byte offset")
{
    std::string bytes;
    for( int i = 0; i < 128; ++i )
        bytes += "0123456789ABCDE\n";
    HexContext ctx{bytes};
    ViewerFixture viewer;
    viewer.Attach(ctx, ViewMode::Text);
    viewer.view.hexBytesPerRowMode = HexBytesPerRowMode::Bytes32;
    viewer.view.hexInspectorVisible = false;
    viewer.view.verticalPositionInBytes = 512;
    REQUIRE(viewer.view.verticalPositionInBytes == 512);

    viewer.view.mode = ViewMode::Hex;
    [viewer.view layoutSubtreeIfNeeded];
    NCViewerHexModeView *const hex = viewer.Hex();
    REQUIRE(hex != nil);
    CHECK(hex.effectiveBytesPerRow == 32);
    CHECK_FALSE(hex.inspectorVisible);
    CHECK(viewer.view.verticalPositionInBytes == 512);
}

TEST_CASE(PREFIX "A narrow viewport can scroll to and select the one-byte final row")
{
    std::string bytes(97, 'A');
    bytes.back() = 'Z';
    HexContext ctx{bytes, 64};
    const double lh = nc::utility::FontGeometryInfo{g_Theme.Font()}.LineHeight();
    // Footer + inspector + ruler + row inset + two full rows + horizontal strip.
    ViewerFixture viewer{NSMakeSize(420., 20. + 68. + std::ceil(lh) + 8. + 2. + (2. * lh) + 15.5)};
    viewer.view.hexBytesPerRowMode = HexBytesPerRowMode::Bytes32;
    viewer.Attach(ctx);
    NCViewerHexModeView *const hex = viewer.Hex();
    REQUIRE(hex != nil);
    REQUIRE(hex.effectiveBytesPerRow == 32);

    REQUIRE([hex scrollToGlobalBytesOffset:64]); // last top-row offset consumed by a thumb drag
    CHECK(ctx.window->WindowPos() == 33);
    CHECK(viewer.view.verticalPositionInBytes == 64);
    CHECK(viewer.view.verticalPositionPercentage == 1.);
    CHECK([hex isAtTheEnd]);
    [hex mouseDown:HexMouseEvent(hex, NSEventTypeLeftMouseDown, 0, 1, 2)];
    CHECK(viewer.view.selectionInFile.location == 96);
    CHECK(viewer.view.selectionInFile.length == 1);
}

TEST_CASE(PREFIX "Growing a viewport moves the read window rather than losing the top byte")
{
    HexContext ctx{std::string(512, 'A'), 64};
    ViewerFixture viewer{ViewerSizeForRows(1)};
    viewer.view.hexBytesPerRowMode = HexBytesPerRowMode::Bytes32;
    viewer.view.hexInspectorVisible = false;
    viewer.Attach(ctx);
    NCViewerHexModeView *const hex = viewer.Hex();
    REQUIRE(hex != nil);
    REQUIRE([hex scrollToGlobalBytesOffset:32]);
    REQUIRE(viewer.view.verticalPositionInBytes == 32);
    REQUIRE(ctx.window->WindowPos() == 0);

    viewer.Resize(ViewerSizeForRows(2));
    CHECK(viewer.view.verticalPositionInBytes == 32);
    CHECK(ctx.window->WindowPos() == 32);
    [hex mouseDown:HexMouseEvent(hex, NSEventTypeLeftMouseDown, 31, 1, 2)];
    CHECK(viewer.view.selectionInFile.location == 95);
}

TEST_CASE(PREFIX "Resizing preserves End but does not infer it from a whole file fitting")
{
    SECTION("Explicit End with a partial final row stays pinned on shrink and growth")
    {
        HexContext ctx{std::string(97, 'Z'), 64};
        ViewerFixture viewer{ViewerSizeForRows(2)};
        viewer.view.hexBytesPerRowMode = HexBytesPerRowMode::Bytes32;
        viewer.view.hexInspectorVisible = false;
        viewer.Attach(ctx);
        NCViewerHexModeView *const hex = viewer.Hex();
        REQUIRE(hex != nil);
        REQUIRE([hex scrollToGlobalBytesOffset:97]);
        REQUIRE(viewer.view.verticalPositionInBytes == 64);

        viewer.Resize(ViewerSizeForRows(1));
        CHECK(viewer.view.verticalPositionInBytes == 96);
        CHECK(viewer.view.verticalPositionPercentage == 1.);
        CHECK([hex isAtTheEnd]);
        [hex mouseDown:HexMouseEvent(hex, NSEventTypeLeftMouseDown, 0, 0, 2)];
        CHECK(viewer.view.selectionInFile.location == 96);
        CHECK(viewer.view.selectionInFile.length == 1);

        viewer.Resize(ViewerSizeForRows(2));
        CHECK(viewer.view.verticalPositionInBytes == 64);
        CHECK([hex isAtTheEnd]);
    }
    SECTION("When the whole file fits, only an explicit End seek pins EOF")
    {
        const auto target = GENERATE(0u, 8u, 64u);
        CAPTURE(target);
        HexContext ctx{std::string(64, 'A')};
        ViewerFixture viewer{ViewerSizeForRows(2)};
        viewer.view.hexBytesPerRowMode = HexBytesPerRowMode::Bytes32;
        viewer.view.hexInspectorVisible = false;
        viewer.Attach(ctx);
        NCViewerHexModeView *const hex = viewer.Hex();
        REQUIRE(hex != nil);
        REQUIRE([hex isAtTheBeginning]);
        REQUIRE([hex isAtTheEnd]);
        viewer.view.verticalPositionInBytes = target;
        REQUIRE(viewer.view.verticalPositionInBytes == 0);

        viewer.Resize(ViewerSizeForRows(1));
        const bool requested_end = target == 64u;
        CHECK(viewer.view.verticalPositionInBytes == (requested_end ? 32u : 0u));
        CHECK([hex isAtTheEnd] == requested_end);
    }
}

TEST_CASE(PREFIX "A seek rejects a truncated window row but reuses an already resident page")
{
    HexContext ctx{std::string(512, 'A'), 128};
    ViewerFixture viewer{ViewerSizeForRows(2)};
    viewer.view.hexBytesPerRowMode = HexBytesPerRowMode::Bytes32;
    viewer.view.hexInspectorVisible = false;
    viewer.Attach(ctx);
    NCViewerHexModeView *const hex = viewer.Hex();
    REQUIRE(hex != nil);
    REQUIRE([hex.delegate hexModeView:hex requestsSyncBackendWindowMovementAt:1]);
    [hex backendContentHasChanged];
    REQUIRE(ctx.window->WindowPos() == 1);

    REQUIRE([hex scrollToGlobalBytesOffset:64]);
    CHECK(ctx.window->WindowPos() == 1); // [64,128) is already loaded.
    REQUIRE([hex scrollToGlobalBytesOffset:96]);
    CHECK(viewer.view.verticalPositionInBytes == 96);
    CHECK(ctx.window->WindowPos() + ctx.window->WindowSize() >= 160);
    [hex mouseDown:HexMouseEvent(hex, NSEventTypeLeftMouseDown, 31, 1, 2)];
    CHECK(viewer.view.selectionInFile.location == 159);
    CHECK(viewer.view.selectionInFile.length == 1);
}

TEST_CASE(PREFIX "Dragging straight below either pane selects to the visible row boundary")
{
    const bool snippet = GENERATE(false, true);
    const bool clipped = GENERATE(false, true);
    const int top = clipped ? 32 : 0;
    HexContext ctx{std::string(clipped ? 160 : 64, 'A')};
    ViewerFixture viewer{ViewerSizeForRows(2)};
    viewer.view.hexBytesPerRowMode = HexBytesPerRowMode::Bytes32;
    viewer.view.hexInspectorVisible = false;
    viewer.Attach(ctx);
    NCViewerHexModeView *const hex = viewer.Hex();
    REQUIRE(hex != nil);
    REQUIRE(hex.bounds.size.height == ViewerSizeForRows(2).height - 20.);
    REQUIRE([hex scrollToGlobalBytesOffset:top]);
    REQUIRE(viewer.view.verticalPositionInBytes == static_cast<uint64_t>(top));

    const nc::utility::FontGeometryInfo font{g_Theme.Font()};
    const double width = font.PreciseMonospaceWidth();
    const double raw_x = 8. + (8. * width) + 24.;
    const double snippet_x = raw_x + (4. * 23. * width) + (3. * 14.) + 24.;
    const double x = std::floor(snippet ? snippet_x : raw_x) + 1.;
    const double y = std::ceil(font.LineHeight()) + 8. + 2. + (0.5 * font.LineHeight());
    const auto below = NSMakePoint(x, hex.bounds.size.height + 4.);
    viewer.window.hexDragEvents = @[
        HexMouseEventAt(hex, NSEventTypeLeftMouseDragged, below),
        HexMouseEventAt(hex, NSEventTypeLeftMouseUp, below)
    ];
    [hex mouseDown:HexMouseEventAt(hex, NSEventTypeLeftMouseDown, NSMakePoint(x, y))];
    CHECK(viewer.window.hexDragEvents.count == 0);
    CHECK(viewer.view.selectionInFile.location == top);
    CHECK(viewer.view.selectionInFile.length == 64);
}

TEST_CASE(PREFIX "Inspector does not label a clipped selection with its original offset")
{
    std::string bytes(160, 'Z');
    bytes[0] = 'A';
    HexContext ctx{bytes, 64};
    ViewerFixture viewer;
    viewer.Attach(ctx);
    NCViewerHexModeView *const hex = viewer.Hex();
    REQUIRE(hex != nil);
    NSView *inspector = nil;
    for( NSView *subview in hex.subviews )
        if( [subview isKindOfClass:NSClassFromString(@"NCViewerHexInspectorView")] )
            inspector = subview;
    REQUIRE(inspector != nil);
    viewer.view.selectionInFile = CFRangeMake(0, 128);
    CHECK([[inspector valueForKey:@"m_GlobalOffset"] longLongValue] == 0);
    REQUIRE([hex scrollToGlobalBytesOffset:80]);
    REQUIRE(ctx.window->WindowPos() > 0);
    REQUIRE(ctx.window->WindowPos() < 128);
    CHECK([[inspector valueForKey:@"m_GlobalOffset"] longLongValue] == -1);

    [hex mouseMoved:HexMouseEvent(hex, NSEventTypeMouseMoved, 0, 0)];
    CHECK([[inspector valueForKey:@"m_GlobalOffset"] unsignedLongLongValue] == viewer.view.verticalPositionInBytes);
    CHECK([[inspector valueForKey:@"m_SelectionLength"] longLongValue] == 0);
}

TEST_CASE(PREFIX "Copy requires the full selection but can still copy a clicked byte")
{
    const std::string bytes = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz";
    HexContext ctx{bytes, 16};
    ViewerFixture viewer;
    viewer.Attach(ctx);
    NCViewerHexModeView *const hex = viewer.Hex();
    REQUIRE(hex != nil);
    NSEvent *const event = HexMouseEvent(hex, NSEventTypeRightMouseDown, 0, 0);
    NSPasteboard *const pb = NSPasteboard.generalPasteboard;
    NSMutableArray<NSPasteboardItem *> *const previous_items = [NSMutableArray array];
    for( NSPasteboardItem *item in pb.pasteboardItems ) {
        NSPasteboardItem *const saved = [NSPasteboardItem new];
        for( NSPasteboardType type in item.types )
            if( NSData *const data = [item dataForType:type] )
                [saved setData:data forType:type];
        [previous_items addObject:saved];
    }
    const auto restore = at_scope_end([&] {
        [pb clearContents];
        if( previous_items.count > 0 )
            [pb writeObjects:previous_items];
    });
    [pb clearContents];
    REQUIRE([pb setString:@"unchanged" forType:NSPasteboardTypeString]);
    const auto change_count = pb.changeCount;

    [viewer.view selectAll:nil];
    REQUIRE(viewer.view.selectionInFile.length == static_cast<CFIndex>(bytes.size()));
    REQUIRE([viewer.view tryToPerform:@selector(copy:) with:nil]);
    CHECK(pb.changeCount == change_count);
    NSMenu *const blocked = [hex menuForEvent:event];
    REQUIRE(blocked != nil);
    for( NSInteger i = 0; i < 5; ++i ) {
        NSMenuItem *const item = [blocked itemAtIndex:i];
        CHECK_FALSE(item.enabled);
        REQUIRE([hex tryToPerform:item.action with:item]);
        CHECK(pb.changeCount == change_count);
    }
    NSMenuItem *const edit_copy = [[NSMenuItem alloc] initWithTitle:@"Copy" action:@selector(copy:) keyEquivalent:@"c"];
    CHECK_FALSE([hex validateUserInterfaceItem:edit_copy]);
    CHECK([blocked itemWithTitle:localizable::HexMenuSelectionNotLoadedTitle()] != nil);
    NSMenu *const clicked = [blocked itemWithTitle:localizable::HexMenuCopyClickedByteTitle()].submenu;
    REQUIRE(clicked != nil);
    NSMenuItem *const clicked_hex = [clicked itemAtIndex:0];
    REQUIRE(clicked_hex.enabled);
    REQUIRE([hex tryToPerform:clicked_hex.action with:clicked_hex]);
    CHECK([[pb stringForType:NSPasteboardTypeString] isEqualToString:@"41"]);

    viewer.view.selectionInFile = CFRangeMake(1, 2);
    CHECK([hex validateUserInterfaceItem:edit_copy]);
    REQUIRE([viewer.view tryToPerform:@selector(copy:) with:nil]);
    CHECK([[pb stringForType:NSPasteboardTypeString] isEqualToString:@"42 43"]);
    NSMenu *const allowed = [hex menuForEvent:event];
    NSArray<NSString *> *const expected = @[@"42 43", @"4243", @"BC", @"0x42, 0x43", @"0x00000001"];
    for( NSInteger i = 0; i < 5; ++i ) {
        NSMenuItem *const item = [allowed itemAtIndex:i];
        REQUIRE(item.enabled);
        REQUIRE([hex tryToPerform:item.action with:item]);
        CHECK([[pb stringForType:NSPasteboardTypeString] isEqualToString:expected[i]]);
    }

    REQUIRE([hex scrollToGlobalBytesOffset:static_cast<int64_t>(bytes.size())]);
    const auto at_eof_change_count = pb.changeCount;
    for( NSInteger i = 0; i < 5; ++i ) {
        NSMenuItem *const stale_item = [allowed itemAtIndex:i];
        REQUIRE([hex tryToPerform:stale_item.action with:stale_item]);
        CHECK(pb.changeCount == at_eof_change_count);
    }

    viewer.view.mode = ViewMode::Text;
    viewer.view.selectionInFile = CFRangeMake(36, 2);
    REQUIRE([viewer.view tryToPerform:@selector(copy:) with:nil]);
    CHECK([[pb stringForType:NSPasteboardTypeString] isEqualToString:@"kl"]);

    const HexContext utf8{"\xC3\xA9"};
    viewer.Attach(utf8, ViewMode::Text);
    viewer.view.selectionInFile = CFRangeMake(1, 1);
    const auto text_change_count = pb.changeCount;
    REQUIRE([viewer.view tryToPerform:@selector(copy:) with:nil]);
    CHECK(pb.changeCount == text_change_count);
}

#undef PREFIX
