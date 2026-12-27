// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "PanelColumnsView.h"
#include "PanelColumnsLayout.h"
#include "../Actions/GoToFolder.h"
#include "../List/Layout.h"
#include "../List/PanelListView.h"
#include "../List/PanelListViewGeometry.h"
#include "../List/PanelListViewTree.h"
#include "../PanelController.h"
#include "../PanelView.h"
#include "../PanelViewPresentationSettings.h"
#include <NimbleCommander/Bootstrap/AppDelegate+MainWindowCreation.h>
#include <NimbleCommander/Core/Theming/Theme.h>
#include <NimbleCommander/Core/Theming/ThemesManager.h>
#include <Base/dispatch_cpp.h>
#include <Panel/PanelData.h>
#include <Panel/UI/PanelViewPresentationItemsColoringFilter.h>
#include <Utility/PathManip.h>
#include <Utility/StringExtras.h>
#include <VFS/ArcLA.h>
#include <VFS/ArcLARaw.h>
#include <VFS/RarHelper.h>
#include <algorithm>
#include <atomic>
#include <chrono>
#include <memory>

using namespace nc;
using namespace nc::panel;
using utility::PathManip;
using vfsicon::IconRepository;

namespace {

// While the next folder is loading, its column keeps the previous contents for this long instead of
// blinking empty for the few milliseconds a local folder takes.
constexpr std::chrono::milliseconds g_StaleChildTimeout{150};

const auto g_SymlinkBadge = [[NSImage alloc] initWithData:[[NSDataAsset alloc] initWithName:@"AliasBadgeIcon"].data];

std::string_view Trimmed(std::string_view _path)
{
    return PathManip::WithoutTrailingSlashes(_path);
}

NSColor *Blend(NSColor *_front, NSColor *_back)
{
    const auto alpha = _front.alphaComponent;
    if( alpha >= 1. )
        return _front;
    if( alpha <= 0. )
        return _back;
    NSColorSpace *const space = NSColorSpace.genericRGBColorSpace;
    NSColor *const front = [_front colorUsingColorSpace:space];
    NSColor *const back = [_back colorUsingColorSpace:space];
    if( !front || !back )
        return _front;
    return [NSColor colorWithCalibratedRed:(front.redComponent * alpha) + (back.redComponent * (1. - alpha))
                                     green:(front.greenComponent * alpha) + (back.greenComponent * (1. - alpha))
                                      blue:(front.blueComponent * alpha) + (back.blueComponent * (1. - alpha))
                                     alpha:1.];
}

NSParagraphStyle *FilenameParagraphStyle()
{
    NSMutableParagraphStyle *const style = [NSMutableParagraphStyle new];
    style.alignment = NSTextAlignmentLeft;
    style.allowsDefaultTighteningForTruncation = false;
    switch( GetCurrentFilenamesTrimmingMode() ) {
        case PanelViewFilenameTrimming::Heading:
            style.lineBreakMode = NSLineBreakByTruncatingHead;
            break;
        case PanelViewFilenameTrimming::Trailing:
            style.lineBreakMode = NSLineBreakByTruncatingTail;
            break;
        default:
            style.lineBreakMode = NSLineBreakByTruncatingMiddle;
            break;
    }
    return style;
}

NSColor *RegularTextColor(const VFSListingItem &_item)
{
    const data::ItemVolatileData vd;
    const auto theme = CurrentTheme();
    for( const auto &rule : theme->FilePanelsItemsColoringRules() )
        if( rule.filter.Filter(_item, vd) )
            return rule.regular;
    return NSColor.textColor;
}

// The columns of the enclosing folders, loaded in the background, innermost first.
struct LoadedAncestor {
    VFSListingPtr listing;
    std::vector<unsigned> sorted;
    std::string on_path; // the filename of the next folder towards the current one
};

columns::HostKind KindOf(const VFSHost &_host)
{
    if( _host.IsNativeFS() )
        return columns::HostKind::Native;
    const std::string_view tag = _host.Tag() ? _host.Tag() : "";
    if( _host.IsImmutableFS() || tag == vfs::ArchiveHost::UniqueTag || tag == vfs::ArchiveRawHost::UniqueTag ||
        tag == vfs::rar::RarHelperHostTag() )
        return columns::HostKind::Archive;
    return columns::HostKind::Other;
}

// See columns::ListsSpeculatively(): the host and the hosts it is opened on.
bool ListsSpeculatively(const VFSHostPtr &_host)
{
    std::vector<columns::HostKind> kinds;
    for( const VFSHost *host = _host.get(); host; host = host->Parent().get() )
        kinds.push_back(KindOf(*host));
    return columns::ListsSpeculatively(kinds);
}

columns::ScrollPhase ToScrollPhase(NSEventPhase _phase)
{
    using columns::ScrollPhase;
    if( _phase & NSEventPhaseMayBegin )
        return ScrollPhase::MayBegin;
    if( _phase & NSEventPhaseBegan )
        return ScrollPhase::Began;
    if( _phase & NSEventPhaseChanged )
        return ScrollPhase::Changed;
    if( _phase & NSEventPhaseStationary )
        return ScrollPhase::Stationary;
    if( _phase & NSEventPhaseEnded )
        return ScrollPhase::Ended;
    if( _phase & NSEventPhaseCancelled )
        return ScrollPhase::Cancelled;
    return ScrollPhase::None;
}

} // namespace

@class NCFolderColumn;

@interface NCPanelColumnsView ()
- (void)folderColumn:(NCFolderColumn *)_column clickedRow:(NSInteger)_row;
- (const PanelListViewGeometry &)geometry;
- (IconRepository &)icons;
@end

// The strip that holds the columns: the panel's background, with a thin line after each column.
@interface NCFolderColumnsStrip : NSView
@property(nonatomic) CGFloat columnWidth;
@property(nonatomic) NSUInteger columnsCount;
@end

@implementation NCFolderColumnsStrip
@synthesize columnWidth;
@synthesize columnsCount;

- (BOOL)isFlipped
{
    return true; // a strip taller than the visible area loses its bottom, not the top rows
}

- (BOOL)isOpaque
{
    return true;
}

- (void)drawRect:(NSRect)_dirty_rect
{
    const auto theme = CurrentTheme();
    [theme->FilePanelsListRegularEvenRowBackgroundColor() set];
    NSRectFill(_dirty_rect);
    [theme->FilePanelsListHeaderSeparatorColor() set];
    for( NSUInteger i = 1; i <= self.columnsCount; ++i )
        NSRectFillUsingOperation(
            NSIntersectionRect(
                _dirty_rect,
                NSMakeRect((static_cast<double>(i) * self.columnWidth) - 1., 0., 1., self.bounds.size.height)),
            NSCompositingOperationSourceOver);
}

@end

// A row of a side column, drawn like a row of the List presentation in the current column.
@interface NCFolderColumnRowView : NSTableRowView
@property(nonatomic) VFSListingItem item;
@property(nonatomic) NSImage *icon;
@property(nonatomic) IconRepository::SlotKey slot;
@property(nonatomic) bool onPath; // the folder that the next column shows
@property(nonatomic) bool odd;
@property(nonatomic, weak) NCPanelColumnsView *owner;
@end

@implementation NCFolderColumnRowView
@synthesize item;
@synthesize icon;
@synthesize slot;
@synthesize onPath;
@synthesize odd;
@synthesize owner;

- (BOOL)isFlipped
{
    return false; // the same coordinates as PanelListViewNameView
}

- (BOOL)acceptsFirstMouse:(NSEvent *) [[maybe_unused]] _event
{
    return true; // like the rows of the current column
}

- (BOOL)isOpaque
{
    return true;
}

- (void)drawRect:(NSRect) [[maybe_unused]] _dirty_rect
{
    NCPanelColumnsView *const columns = self.owner;
    if( !columns || !self.item )
        return;
    const auto theme = CurrentTheme();
    const auto &geometry = columns.geometry;
    const auto bounds = self.bounds;

    NSColor *const regular = self.odd ? theme->FilePanelsListRegularOddRowBackgroundColor()
                                      : theme->FilePanelsListRegularEvenRowBackgroundColor();
    [(self.onPath ? Blend(theme->FilePanelsListFocusedInactiveRowBackgroundColor(), regular) : regular) set];
    NSRectFill(bounds);

    NSColor *const text_color = RegularTextColor(self.item);
    const bool folder = self.item.IsDir();
    const auto chevron = folder ? PanelListViewFolderChevronWidth() : 0.;
    if( folder )
        PanelListViewDrawFolderChevron(bounds, text_color);

    const auto icon_size = geometry.IconSize();
    const auto icon_rect = NSMakeRect(
        PanelListViewGeometry::LeftInset(), ((bounds.size.height - icon_size) / 2.) + 0.5, icon_size, icon_size);
    [self.icon drawInRect:icon_rect
                 fromRect:NSZeroRect
                operation:NSCompositingOperationSourceOver
                 fraction:1.
           respectFlipped:false
                    hints:nil];
    if( self.item.IsSymlink() )
        [g_SymlinkBadge drawInRect:icon_rect
                          fromRect:NSZeroRect
                         operation:NSCompositingOperationSourceOver
                          fraction:1.
                    respectFlipped:false
                             hints:nil];

    const double origin = geometry.FilenameOffsetInColumn();
    const double width = std::max(0., bounds.size.width - origin - PanelListViewGeometry::RightInset() - chevron);
    NSDictionary *const attributes = @{
        NSFontAttributeName: theme->FilePanelsListFont(),
        NSForegroundColorAttributeName: text_color,
        NSParagraphStyleAttributeName: FilenameParagraphStyle()
    };
    NSString *const name = self.item.DisplayNameNS() ?: @"";
    [name drawWithRect:NSMakeRect(origin, geometry.TextBaseLine(), width, 0) options:0 attributes:attributes];
}

- (void)drawBackgroundInRect:(NSRect) [[maybe_unused]] _dirty_rect
{
}

- (void)drawSelectionInRect:(NSRect) [[maybe_unused]] _dirty_rect
{
}

@end

// The table of a side column: theme backgrounds, no selection of its own, and a click navigates.
@interface NCFolderColumnTable : NSTableView
@property(nonatomic, weak) NCFolderColumn *column;
@end

@interface NCFolderColumn : NSScrollView <NSTableViewDataSource, NSTableViewDelegate>
- (instancetype)initWithOwner:(NCPanelColumnsView *)_owner;
- (void)showListing:(VFSListingPtr)_listing
             sorted:(std::vector<unsigned>)_sorted
             onPath:(std::string_view)_filename
            scrollY:(std::optional<CGFloat>)_scroll_y;
- (void)clear;
- (void)discardIcons;
- (void)reloadForTheme;
- (void)iconUpdated:(IconRepository::SlotKey)_slot image:(NSImage *)_image;
- (VFSListingItem)itemAtRow:(NSInteger)_row;
@property(nonatomic, readonly) std::string_view directory;
@property(nonatomic, readonly) const VFSListingPtr &listing;
@property(nonatomic, readonly) CGFloat scrollY;
@property(nonatomic, readonly, weak) NCPanelColumnsView *owner;
@end

@implementation NCFolderColumnTable
@synthesize column;

- (BOOL)acceptsFirstResponder
{
    return false;
}

- (BOOL)acceptsFirstMouse:(NSEvent *) [[maybe_unused]] _event
{
    return true;
}

- (void)mouseDown:(NSEvent *)_event
{
    const auto row = [self rowAtPoint:[self convertPoint:_event.locationInWindow fromView:nil]];
    NCFolderColumn *const owner_column = self.column;
    if( row >= 0 && owner_column )
        [owner_column.owner folderColumn:owner_column clickedRow:row];
}

- (NSMenu *)menuForEvent:(NSEvent *) [[maybe_unused]] _event
{
    return nil;
}

- (void)drawBackgroundInClipRect:(NSRect)_clip
{
    const auto theme = CurrentTheme();
    [theme->FilePanelsListRegularEvenRowBackgroundColor() set];
    NSRectFill(_clip);
    const double height = self.rowHeight;
    if( height <= 0 )
        return;
    // Odd rows, also below the last one, like PanelListViewTableView
    [theme->FilePanelsListRegularOddRowBackgroundColor() set];
    const auto first = static_cast<long>(std::floor(std::max(0., NSMinY(_clip)) / height));
    const auto last = static_cast<long>(std::ceil(NSMaxY(_clip) / height));
    for( long row = first; row <= last; ++row )
        if( row % 2 != 0 )
            NSRectFill(NSMakeRect(NSMinX(_clip), static_cast<double>(row) * height, NSWidth(_clip), height));
}

@end

@implementation NCFolderColumn {
    __weak NCPanelColumnsView *m_Owner;
    NCFolderColumnTable *m_Table;
    VFSListingPtr m_Listing;
    std::vector<unsigned> m_Sorted;
    std::vector<IconRepository::SlotKey> m_Slots;
    NSInteger m_PathRow;
}

- (instancetype)initWithOwner:(NCPanelColumnsView *)_owner
{
    self = [super initWithFrame:NSZeroRect];
    if( !self )
        return nil;
    m_Owner = _owner;
    m_PathRow = -1;
    self.hasVerticalScroller = true;
    self.hasHorizontalScroller = false;
    self.autohidesScrollers = true;
    self.borderType = NSNoBorder;
    self.horizontalScrollElasticity = NSScrollElasticityNone;
    m_Table = [[NCFolderColumnTable alloc] initWithFrame:NSZeroRect];
    m_Table.column = self;
    m_Table.headerView = nil;
    m_Table.style = NSTableViewStylePlain;
    m_Table.rowSizeStyle = NSTableViewRowSizeStyleCustom;
    m_Table.intercellSpacing = NSMakeSize(0, 0);
    m_Table.gridStyleMask = NSTableViewGridNone;
    m_Table.allowsEmptySelection = true;
    m_Table.allowsColumnReordering = false;
    m_Table.allowsColumnResizing = false;
    m_Table.columnAutoresizingStyle = NSTableViewFirstColumnOnlyAutoresizingStyle;
    m_Table.selectionHighlightStyle = NSTableViewSelectionHighlightStyleNone;
    m_Table.focusRingType = NSFocusRingTypeNone;
    m_Table.rowHeight = _owner.geometry.LineHeight();
    NSTableColumn *const name = [[NSTableColumn alloc] initWithIdentifier:@"Name"];
    name.resizingMask = NSTableColumnAutoresizingMask;
    [m_Table addTableColumn:name];
    m_Table.delegate = self;
    m_Table.dataSource = self;
    self.documentView = m_Table;
    return self;
}

- (void)dealloc
{
    [self discardIcons];
}

- (void)discardIcons
{
    NCPanelColumnsView *const owner = m_Owner;
    if( owner )
        for( const auto slot : m_Slots )
            if( slot != IconRepository::InvalidKey )
                owner.icons.Unregister(slot);
    m_Slots.clear();
}

- (void)showListing:(VFSListingPtr)_listing
             sorted:(std::vector<unsigned>)_sorted
             onPath:(std::string_view)_filename
            scrollY:(std::optional<CGFloat>)_scroll_y
{
    [self discardIcons];
    m_Listing = std::move(_listing);
    m_Sorted = m_Listing ? std::move(_sorted) : std::vector<unsigned>{};
    m_Slots.assign(m_Sorted.size(), IconRepository::InvalidKey);
    const auto path = std::ranges::find_if(
        m_Sorted, [&](unsigned _index) { return !_filename.empty() && m_Listing->Filename(_index) == _filename; });
    m_PathRow = path == m_Sorted.end() ? -1 : static_cast<NSInteger>(path - m_Sorted.begin());
    [m_Table reloadData];
    if( _scroll_y )
        [self.contentView setBoundsOrigin:NSMakePoint(0, std::max(0., *_scroll_y))];
    else
        [self.contentView setBoundsOrigin:NSZeroPoint];
    if( m_PathRow >= 0 )
        [m_Table scrollRowToVisible:m_PathRow];
    [self reflectScrolledClipView:self.contentView];
}

- (void)clear
{
    if( m_Listing )
        [self showListing:nullptr sorted:{} onPath:{} scrollY:std::nullopt];
}

- (void)reloadForTheme
{
    NCPanelColumnsView *const owner = m_Owner;
    if( owner )
        m_Table.rowHeight = owner.geometry.LineHeight();
    [m_Table reloadData];
}

- (std::string_view)directory
{
    return m_Listing ? std::string_view{m_Listing->Directory()} : std::string_view{};
}

- (const VFSListingPtr &)listing
{
    return m_Listing;
}

- (CGFloat)scrollY
{
    return self.contentView.bounds.origin.y;
}

- (NCPanelColumnsView *)owner
{
    return m_Owner;
}

- (VFSListingItem)itemAtRow:(NSInteger)_row
{
    if( !m_Listing || _row < 0 || static_cast<size_t>(_row) >= m_Sorted.size() )
        return {};
    return m_Listing->Item(m_Sorted[_row]);
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *) [[maybe_unused]] _table
{
    return static_cast<NSInteger>(m_Sorted.size());
}

- (NSView *)tableView:(NSTableView *) [[maybe_unused]] _table
    viewForTableColumn:(NSTableColumn *) [[maybe_unused]] _column
                   row:(NSInteger) [[maybe_unused]] _row
{
    return nil; // the row view draws everything
}

- (NSTableRowView *)tableView:(NSTableView *)_table rowViewForRow:(NSInteger)_row
{
    NCPanelColumnsView *const owner = m_Owner;
    const auto item = [self itemAtRow:_row];
    if( !owner || !item )
        return nil;
    NCFolderColumnRowView *row = [_table makeViewWithIdentifier:@"FolderColumnRow" owner:nil];
    if( !row ) {
        row = [[NCFolderColumnRowView alloc] initWithFrame:NSZeroRect];
        row.identifier = @"FolderColumnRow";
        row.owner = owner;
    }
    auto &icons = owner.icons;
    auto &slot = m_Slots[_row];
    if( !icons.IsValidSlot(slot) )
        slot = icons.Register(item);
    if( icons.IsValidSlot(slot) ) {
        row.icon = icons.AvailableIconForSlot(slot);
        icons.ScheduleIconProduction(slot, item);
    }
    else {
        row.icon = icons.AvailableIconForListingItem(item);
    }
    row.item = item;
    row.slot = slot;
    row.odd = _row % 2 != 0;
    row.onPath = _row == m_PathRow;
    row.needsDisplay = true;
    return row;
}

- (void)iconUpdated:(IconRepository::SlotKey)_slot image:(NSImage *)_image
{
    [m_Table enumerateAvailableRowViewsUsingBlock:^(NSTableRowView *_row_view, [[maybe_unused]] NSInteger _row) {
      if( auto *const row = static_cast<NCFolderColumnRowView *>(_row_view); row.slot == _slot ) {
          row.icon = _image;
          row.needsDisplay = true;
      }
    }];
}

@end

@implementation NCPanelColumnsView {
    __weak PanelView *m_Panel;
    NCPanelListView *m_Active;
    NSScrollView *m_Scroll;
    NCFolderColumnsStrip *m_Document;
    NSMutableArray<NCFolderColumn *> *m_Ancestors;
    NCFolderColumn *m_Child;
    std::shared_ptr<IconRepository> m_Icons;
    const data::Model *m_Data;
    VFSListingPtr m_LastListing;
    std::vector<unsigned> m_LastSorted;
    // The folder that was current before going up, shown at once in the next column.
    VFSListingPtr m_PreviousListing;
    std::vector<unsigned> m_PreviousSorted;
    VFSHostPtr m_RequestedHost;
    std::string m_RequestedPath;
    uint64_t m_ShownChildRequest;
    // The folder whose rows the column after the current one shows, as requested from its host.
    VFSHostPtr m_ShownChildHost;
    std::string m_ShownChildPath;
    dispatch_queue_t m_Queue;          // the folder under the cursor
    dispatch_queue_t m_AncestorsQueue; // enclosing folders, which must never hold up the one above
    std::shared_ptr<std::atomic_uint64_t> m_Generation;
    columns::AncestorBatches m_AncestorBatches;
    columns::ChildListingGate m_ChildGate;
    columns::StripPlacement m_Placement;
    bool m_RevealParent; // a loaded parent column is to scroll into view, unless the user scrolled
    bool m_RevealActive;
    CGFloat m_PendingShift; // keeps the visible columns in place after columns are added in front
    CGFloat m_LastViewportWidth;
    columns::ScrollAxisLock m_ScrollAxis;
    id m_ScrollMonitor;
    ThemesManager::ObservationTicket m_ThemeObservation;
}

- (instancetype)initWithPanel:(PanelView *)_panel activeColumn:(NCPanelListView *)_active
{
    self = [super initWithFrame:NSZeroRect];
    if( !self )
        return nil;
    m_Panel = _panel;
    m_Active = _active;
    m_Ancestors = [NSMutableArray array];
    m_Generation = std::make_shared<std::atomic_uint64_t>(0);
    m_Queue = dispatch_queue_create("pro.ekotov.dascommander.folder-columns", DISPATCH_QUEUE_SERIAL);
    m_AncestorsQueue = dispatch_queue_create("pro.ekotov.dascommander.folder-columns.ancestors", DISPATCH_QUEUE_SERIAL);
    m_Icons = [NCAppDelegate.me allocateIconRepository];
    __weak NCPanelColumnsView *const weak_self = self;
    m_Icons->SetUpdateCallback([weak_self](IconRepository::SlotKey _slot, NSImage *_icon) {
        if( NCPanelColumnsView *const strong_self = weak_self )
            [strong_self iconUpdated:_slot image:_icon];
    });
    m_ThemeObservation = NCAppDelegate.me.themesManager.ObserveChanges(
        ThemesManager::Notifications::FilePanelsList | ThemesManager::Notifications::FilePanelsGeneral, [weak_self] {
            // after the current column has recalculated its geometry
            dispatch_to_main_queue([weak_self] {
                if( NCPanelColumnsView *const strong_self = weak_self )
                    [strong_self handleThemeChanges];
            });
        });

    // The current column: the panel's own List presentation, styled like the other columns
    PanelListViewColumnsLayout layout;
    layout.columns = {{.kind = PanelListViewColumns::Filename, .min_width = 40}};
    m_Active.columnsLayout = layout;
    m_Active.folderColumnsStyle = true;

    m_Scroll = [[NSScrollView alloc] initWithFrame:self.bounds];
    m_Scroll.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    m_Scroll.hasHorizontalScroller = true;
    m_Scroll.hasVerticalScroller = false;
    // A scroller that comes and goes would change the height of every column whenever the strip
    // starts or stops being wider than the panel.
    m_Scroll.autohidesScrollers = false;
    m_Scroll.borderType = NSNoBorder;
    m_Scroll.verticalScrollElasticity = NSScrollElasticityNone;
    m_Document = [[NCFolderColumnsStrip alloc] initWithFrame:NSZeroRect];
    m_Scroll.documentView = m_Document;
    m_Scroll.contentView.postsFrameChangedNotifications = true;
    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(viewportDidChange:)
                                               name:NSViewFrameDidChangeNotification
                                             object:m_Scroll.contentView];
    [self addSubview:m_Scroll];
    m_Active.translatesAutoresizingMaskIntoConstraints = true;
    [m_Document addSubview:m_Active];
    m_Child = [[NCFolderColumn alloc] initWithOwner:self];
    [m_Document addSubview:m_Child];
    [self handleThemeChanges];
    return self;
}

- (void)viewportDidChange:(NSNotification *) [[maybe_unused]] _notification
{
    self.needsLayout = true;
}

- (void)dealloc
{
    [NSNotificationCenter.defaultCenter removeObserver:self];
    ++*m_Generation;
    m_AncestorBatches.Cancel();
    if( m_ScrollMonitor )
        [NSEvent removeMonitor:m_ScrollMonitor];
}

- (const PanelListViewGeometry &)geometry
{
    return m_Active.geometry;
}

- (IconRepository &)icons
{
    return *m_Icons;
}

- (void)handleThemeChanges
{
    m_Scroll.backgroundColor = CurrentTheme()->FilePanelsListRegularEvenRowBackgroundColor();
    m_Document.needsDisplay = true;
    [self setupIconsPxSize];
    for( NCFolderColumn *column in m_Ancestors )
        [column reloadForTheme];
    [m_Child reloadForTheme];
}

- (void)setupIconsPxSize
{
    if( NSWindow *const window = self.window )
        m_Icons->SetPxSize(static_cast<int>(m_Active.geometry.IconSize() * window.backingScaleFactor));
}

- (void)iconUpdated:(IconRepository::SlotKey)_slot image:(NSImage *)_image
{
    for( NCFolderColumn *column in m_Ancestors )
        [column iconUpdated:_slot image:_image];
    [m_Child iconUpdated:_slot image:_image];
}

- (void)viewDidMoveToWindow
{
    [super viewDidMoveToWindow];
    [self setupIconsPxSize];
    if( m_ScrollMonitor ) {
        [NSEvent removeMonitor:m_ScrollMonitor];
        m_ScrollMonitor = nil;
    }
    if( !self.window ) {
        // A tab in the background: stop loading folders for it until it is shown again.
        m_AncestorBatches.Suspend();
        const bool loading = m_RequestedHost && m_ShownChildRequest != m_Generation->load();
        if( loading )
            ++*m_Generation;
        m_ChildGate.Suspend(loading);
        return;
    }
    if( m_AncestorBatches.Resume() )
        [self resumeAncestors];
    if( m_ChildGate.Resume() )
        [self requestChildAt:m_Active.cursorPosition force:true];
    // A column is a scroll view of its own, which takes every scroll event over it. Send the
    // horizontal gestures to the strip of columns instead, and keep the vertical ones in the column.
    __weak NCPanelColumnsView *const weak_self = self;
    m_ScrollMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskScrollWheel
                                                            handler:^NSEvent *(NSEvent *_event) {
                                                              NCPanelColumnsView *const view = weak_self;
                                                              return view ? [view routeScrollEvent:_event] : _event;
                                                            }];
}

- (NSEvent *)routeScrollEvent:(NSEvent *)_event
{
    NSWindow *const window = self.window;
    if( _event.window != window || self.hiddenOrHasHiddenAncestor )
        return _event;
    // Only events that would reach this view: an overlay on top of the panel gets its own.
    NSView *const content = window.contentView;
    NSView *const hit = [content hitTest:[content.superview convertPoint:_event.locationInWindow fromView:nil]];
    if( !hit || ![hit isDescendantOf:self] || [hit isDescendantOf:m_Scroll.horizontalScroller] )
        return _event;
    const columns::ScrollEvent event{.phase = ToScrollPhase(_event.phase),
                                     .momentum = ToScrollPhase(_event.momentumPhase),
                                     .dx = _event.scrollingDeltaX,
                                     .dy = _event.scrollingDeltaY};
    if( !m_ScrollAxis.IsHorizontal(event) )
        return _event;
    [m_Scroll scrollWheel:_event];
    return nil;
}

- (void)layout
{
    [super layout];
    const auto viewport = m_Scroll.contentView.frame.size;
    if( !m_LastListing ) {
        // Search results, a flat view or an archive listing that isn't a folder: no columns, the
        // results take the whole panel like the List presentation.
        m_Document.frame = NSMakeRect(0, 0, viewport.width, viewport.height);
        m_Document.columnsCount = 0;
        m_Document.needsDisplay = true;
        m_Active.frame = m_Document.bounds;
        m_Child.hidden = true;
        return;
    }
    m_Child.hidden = false;
    const auto width = columns::ColumnWidth(viewport.width);
    const auto ancestors = static_cast<size_t>(m_Ancestors.count);
    m_Document.frame = NSMakeRect(0, 0, columns::DocumentWidth(viewport.width, ancestors, width), viewport.height);
    if( m_Document.columnWidth != width || m_Document.columnsCount != ancestors + 2 ) {
        m_Document.columnWidth = width;
        m_Document.columnsCount = ancestors + 2;
        m_Document.needsDisplay = true;
    }
    CGFloat x = 0;
    for( NCFolderColumn *column in m_Ancestors ) {
        column.frame = NSMakeRect(x, 0, width - 1, viewport.height);
        x += width;
    }
    m_Active.frame = NSMakeRect(x, 0, width - 1, viewport.height);
    m_Child.frame = NSMakeRect(x + width, 0, width - 1, viewport.height);
    // Decided now, as the user may have scrolled since the parent column arrived
    const auto before = m_Scroll.contentView.bounds.origin.x;
    const bool reveal_parent = std::exchange(m_RevealParent, false) && !m_Placement.MovedByUser(before);
    if( m_PendingShift != 0 ) {
        [m_Scroll.contentView setBoundsOrigin:NSMakePoint(std::max(0., before + m_PendingShift), 0)];
        [m_Scroll reflectScrolledClipView:m_Scroll.contentView];
        m_Placement.Shifted(before, m_PendingShift, m_Scroll.contentView.bounds.origin.x);
        m_PendingShift = 0;
    }
    if( viewport.width != m_LastViewportWidth ) {
        m_LastViewportWidth = viewport.width;
        m_RevealActive = true;
    }
    if( m_RevealActive || reveal_parent ) {
        m_RevealActive = false;
        const auto current = m_Scroll.contentView.bounds.origin.x;
        const auto offset = columns::RevealOffset(current, viewport.width, ancestors, width);
        if( offset != current ) {
            [m_Scroll.contentView setBoundsOrigin:NSMakePoint(offset, 0)];
            [m_Scroll reflectScrolledClipView:m_Scroll.contentView];
        }
        m_Placement.Placed(m_Scroll.contentView.bounds.origin.x);
    }
}

// The scroll position of a side column that shows the same rows as the current column, which has
// ".." on top when the panel shows it.
- (CGFloat)dotDotHeight
{
    const bool dot_dot = m_Data && m_Data->SortedEntriesCount() > 0 && m_Data->EntryAtSortPosition(0).IsDotDot();
    return dot_dot ? m_Active.geometry.LineHeight() : 0.;
}

- (void)removeAncestorsFrom:(NSUInteger)_first
{
    while( m_Ancestors.count > _first ) {
        [m_Ancestors.lastObject removeFromSuperview];
        [m_Ancestors.lastObject discardIcons];
        [m_Ancestors removeLastObject];
    }
}

- (NCFolderColumn *)makeAncestorWithListing:(VFSListingPtr)_listing
                                     sorted:(std::vector<unsigned>)_sorted
                                     onPath:(std::string_view)_filename
                                    scrollY:(std::optional<CGFloat>)_scroll_y
{
    auto *const column = [[NCFolderColumn alloc] initWithOwner:self];
    column.frame = NSMakeRect(
        0, 0, columns::ColumnWidth(m_Scroll.contentView.frame.size.width) - 1, m_Scroll.contentView.frame.size.height);
    [column showListing:std::move(_listing) sorted:std::move(_sorted) onPath:_filename scrollY:_scroll_y];
    [m_Document addSubview:column];
    return column;
}

// Returns the scroll position the current column should take over from a removed ancestor column.
- (std::optional<CGFloat>)updateAncestorsForListing:(const VFSListingPtr &)_listing
                                      activeScrollY:(CGFloat)_active_scroll_y
{
    m_PreviousListing.reset();
    m_PreviousSorted.clear();
    if( !_listing ) {
        m_AncestorBatches.Cancel();
        [self removeAncestorsFrom:0];
        return std::nullopt;
    }
    if( !m_LastListing || _listing->Host() != m_LastListing->Host() ) {
        [self removeAncestorsFrom:0];
        [self loadAncestorsOf:_listing];
        return std::nullopt;
    }

    const auto previous = Trimmed(m_LastListing->Directory());
    const auto current = Trimmed(_listing->Directory());
    if( current == previous )
        return std::nullopt;

    if( Trimmed(PathManip::Parent(current)) == previous ) {
        // Stepped into a folder: the current column becomes an ancestor, its rows where they were.
        if( m_Ancestors.count == columns::MaxAncestorColumns ) {
            m_AncestorBatches.Cancel(); // enclosing folders still loading have no place now
            [m_Ancestors.firstObject removeFromSuperview];
            [m_Ancestors.firstObject discardIcons];
            [m_Ancestors removeObjectAtIndex:0];
        }
        [m_Ancestors addObject:[self makeAncestorWithListing:m_LastListing
                                                      sorted:std::move(m_LastSorted)
                                                      onPath:PathManip::Filename(current)
                                                     scrollY:_active_scroll_y - [self dotDotHeight]]];
        return std::nullopt;
    }

    if( columns::WentUp(previous, current) ) {
        // The folder left behind is shown in the next column straight away, also when the folder
        // above has no column yet (after a jump on a network host, for one).
        m_PreviousListing = m_LastListing;
        m_PreviousSorted = std::move(m_LastSorted);
    }
    NSUInteger index = 0;
    for( NCFolderColumn *column in m_Ancestors ) {
        if( Trimmed(column.directory) == current ) {
            const CGFloat scroll_y = column.scrollY;
            [self removeAncestorsFrom:index];
            if( m_Ancestors.count == 0 )
                [self loadAncestorsOf:_listing]; // went up to the first column: load what encloses it
            return scroll_y;
        }
        ++index;
    }
    [self removeAncestorsFrom:0];
    [self loadAncestorsOf:_listing];
    return std::nullopt;
}

// Side columns show no tags, and reading them opens every entry, which can stall on a mount point in
// the root folder.
- (unsigned long)sideColumnFetchingFlags
{
    return (m_Panel.controller.vfsFetchingFlags | VFSFlags::F_NoDotDot) & ~VFSFlags::F_LoadTags;
}

// Arriving at a folder other than by stepping in or out (Go To, a bookmark, a relaunch): load the
// enclosing folders in the background and add each column in front as soon as it is loaded, the
// nearest first.
- (void)loadAncestorsOf:(const VFSListingPtr &)_listing
{
    [self loadAncestorsInFrontOf:_listing count:columns::MaxAncestorColumns reveal:true];
}

// Loads the columns still missing in front of the first one, after the view was out of its window.
- (void)resumeAncestors
{
    const auto first = m_Ancestors.count ? m_Ancestors.firstObject.listing : m_LastListing;
    if( !first || m_Ancestors.count >= columns::MaxAncestorColumns )
        return;
    [self loadAncestorsInFrontOf:first
                           count:columns::MaxAncestorColumns - m_Ancestors.count
                          reveal:m_Ancestors.count == 0];
}

// Only on the native file system and in archives: other hosts can serialise their listings, so
// speculative ones would hold up the panel (see columns::AncestorsToLoad).
- (void)loadAncestorsInFrontOf:(const VFSListingPtr &)_first count:(size_t)_count reveal:(bool)_reveal
{
    const auto host = _first->Host();
    const bool lists_locally = host && ListsSpeculatively(host);
    const auto chain =
        columns::AncestorChain(Trimmed(_first->Directory()), std::min(_count, columns::AncestorsToLoad(lists_locally)));
    if( chain.empty() ) {
        m_AncestorBatches.Cancel();
        return;
    }
    const auto batch = m_AncestorBatches.Start(self.window != nil);
    if( !batch )
        return; // resumed when the view is shown
    const auto cancelled = m_AncestorBatches.CancelChecker(*batch);
    const auto sort = m_Data->SortMode();
    data::HardFilter filter;
    filter.show_hidden = m_Data->HardFiltering().show_hidden;
    const auto flags = [self sideColumnFetchingFlags];
    __weak NCPanelColumnsView *const weak_self = self;
    dispatch_async(m_AncestorsQueue, ^{
      for( size_t i = 0; i < chain.size() && !cancelled(); ++i ) {
          const auto &step = chain[i];
          const auto listing = host->FetchDirectoryListing(step.folder, flags, cancelled);
          if( !listing || cancelled() )
              break;
          auto prepared = data::Model::PrepareLoad(*listing, data::Model::PanelType::Directory, sort, filter, {});
          auto ancestor =
              std::make_shared<LoadedAncestor>(LoadedAncestor{.listing = std::move(prepared.listing),
                                                              .sorted = std::move(prepared.entries_by_custom_sort),
                                                              .on_path = step.on_path});
          dispatch_to_main_queue(
              [weak_self, batch = *batch, ancestor, host, below = step.below, nearest = _reveal && i == 0] {
                  NCPanelColumnsView *const view = weak_self;
                  if( !view || !view->m_AncestorBatches.IsCurrent(batch) )
                      return;
                  if( ![view prependAncestor:*ancestor host:host below:below reveal:nearest] )
                      view->m_AncestorBatches.Cancel(); // the columns have moved on: stop loading for them
              });
      }
      dispatch_to_main_queue([weak_self, batch = *batch] {
          if( NCPanelColumnsView *const view = weak_self )
              view->m_AncestorBatches.Finish(batch);
      });
    });
}

// Returns false when the columns no longer start at the folder the ancestor was loaded for.
- (bool)prependAncestor:(LoadedAncestor &)_ancestor
                   host:(const VFSHostPtr &)_host
                  below:(const std::string &)_directory
                 reveal:(bool)_reveal
{
    const auto first = m_Ancestors.count ? m_Ancestors.firstObject.listing : m_LastListing;
    if( !first || first->Host() != _host || Trimmed(first->Directory()) != _directory ||
        m_Ancestors.count >= columns::MaxAncestorColumns )
        return false;
    [m_Ancestors insertObject:[self makeAncestorWithListing:std::move(_ancestor.listing)
                                                     sorted:std::move(_ancestor.sorted)
                                                     onPath:_ancestor.on_path
                                                    scrollY:std::nullopt]
                      atIndex:0];
    // Keep the columns that were visible where they are on screen; only the nearest enclosing folder
    // scrolls into view, so later ones don't pull back a strip the user has scrolled meanwhile.
    m_PendingShift += columns::ColumnWidth(m_Scroll.contentView.frame.size.width);
    if( _reveal )
        m_RevealParent = true;
    self.needsLayout = true;
    return true;
}

- (void)onDataChanged
{
    const NSPoint active_scroll = m_Active.viewportScrollPosition;
    [m_Active onDataChanged];
    const bool is_directory =
        m_Data && m_Data->Type() == data::Model::PanelType::Directory && !m_Panel.controller.isFlatView;
    const auto listing = is_directory && m_Data->Listing().IsUniform() ? m_Data->ListingPtr() : VFSListingPtr{};
    const bool same_directory = listing && m_LastListing && listing->Host() == m_LastListing->Host() &&
                                Trimmed(listing->Directory()) == Trimmed(m_LastListing->Directory());
    const bool relisted = same_directory && listing != m_LastListing;
    const auto take_over_scroll = [self updateAncestorsForListing:listing activeScrollY:active_scroll.y];
    if( columns::DropsChildOnRelisting(
            relisted, m_ShownChildHost != nullptr, m_ShownChildHost && ListsSpeculatively(m_ShownChildHost)) )
        [self clearChild]; // e.g. ⌘R on FTP: the folder left behind may have changed too
    m_LastListing = listing;
    if( m_LastListing ) {
        m_LastSorted = m_Data->SortedDirectoryEntries();
        std::erase_if(m_LastSorted, [self](unsigned _index) { return m_LastListing->IsDotDot(_index); });
    }
    else {
        m_LastSorted.clear();
    }
    if( take_over_scroll )
        [m_Active restoreViewportScrollPosition:NSMakePoint(0, *take_over_scroll + [self dotDotHeight])];
    self.needsLayout = true; // also when the panel switches to or from search results
    if( !same_directory ) {
        // A refresh of the same folder keeps the strip still; a new folder is scrolled into view.
        m_RevealActive = true;
    }
}

- (void)setCursorPosition:(int)_cursor
{
    m_Active.cursorPosition = _cursor;
    [self requestChildAt:_cursor force:false];
}

// Shows the contents of the folder under the cursor in the column after the current one. With
// _force, also when it is the folder requested last, whose loading was stopped.
- (void)requestChildAt:(int)_cursor force:(bool)_force
{
    const auto item = m_LastListing && _cursor >= 0 ? m_Data->EntryAtSortPosition(_cursor) : VFSListingItem{};
    const bool directory = item && item.IsDir() && !item.IsDotDot();
    const auto path = directory ? std::string(Trimmed(item.Path())) : std::string{};
    const auto host = directory ? item.Host() : VFSHostPtr{};
    if( !_force && path == m_RequestedPath && host == m_RequestedHost )
        return;
    m_RequestedPath = path;
    m_RequestedHost = host;
    const auto generation = m_Generation;
    const auto request = ++*generation;
    if( !host ) {
        m_ChildGate.Drop();
        [self clearChild];
        return;
    }
    if( m_PreviousListing && m_PreviousListing->Host() == host && Trimmed(m_PreviousListing->Directory()) == path ) {
        m_ChildGate.Drop();
        m_ShownChildRequest = request;
        m_ShownChildHost = host;
        m_ShownChildPath = path;
        [m_Child showListing:std::move(m_PreviousListing)
                      sorted:std::move(m_PreviousSorted)
                      onPath:{}
                     scrollY:std::nullopt];
        m_PreviousListing.reset();
        m_PreviousSorted.clear();
        return;
    }
    if( !ListsSpeculatively(host) ) {
        // A network host: no preview, the column fills once the user opens the folder.
        m_ChildGate.Drop();
        [self clearChild];
        m_ShownChildRequest = request;
        return;
    }
    if( !m_ChildGate.MayStart(self.window != nil) )
        return; // a tab in the background: requested again when shown

    __weak NCPanelColumnsView *const weak_self = self;
    dispatch_to_main_queue_after(g_StaleChildTimeout, [weak_self, generation, request] {
        NCPanelColumnsView *const view = weak_self;
        if( view && generation->load() == request && view->m_ShownChildRequest != request )
            [view clearChild];
    });

    const auto sort = m_Data->SortMode();
    const auto show_hidden = m_Data->HardFiltering().show_hidden;
    const auto flags = [self sideColumnFetchingFlags];
    dispatch_async(m_Queue, ^{
      const auto cancelled = [=] { return generation->load() != request; };
      if( cancelled() )
          return;
      const auto listing = host->FetchDirectoryListing(path, flags, cancelled);
      if( !listing || cancelled() )
          return;
      data::HardFilter filter;
      filter.show_hidden = show_hidden;
      auto prepared = data::Model::PrepareLoad(*listing, data::Model::PanelType::Directory, sort, filter, {});
      dispatch_to_main_queue([weak_self,
                              cancelled,
                              request,
                              host,
                              path,
                              listing = std::move(prepared.listing),
                              sorted = std::move(prepared.entries_by_custom_sort)]() mutable {
          NCPanelColumnsView *const view = weak_self;
          if( view && !cancelled() )
              [view showChildListing:std::move(listing) sorted:std::move(sorted) request:request host:host path:path];
      });
    });
}

- (void)showChildListing:(VFSListingPtr)_listing
                  sorted:(std::vector<unsigned>)_sorted
                 request:(uint64_t)_request
                    host:(const VFSHostPtr &)_host
                    path:(const std::string &)_path
{
    m_ShownChildRequest = _request;
    m_ShownChildHost = _host;
    m_ShownChildPath = _path;
    [m_Child showListing:std::move(_listing) sorted:std::move(_sorted) onPath:{} scrollY:std::nullopt];
}

- (void)clearChild
{
    m_ShownChildHost.reset();
    m_ShownChildPath.clear();
    [m_Child clear];
}

- (void)folderColumn:(NCFolderColumn *)_column clickedRow:(NSInteger)_row
{
    if( _column == m_Child &&
        !(m_ShownChildHost == m_RequestedHost && columns::ShowsRequestedFolder(m_ShownChildPath, m_RequestedPath)) )
        return; // rows of the previous folder, kept while the one under the cursor loads
    const auto item = [_column itemAtRow:_row];
    PanelView *const panel = m_Panel;
    if( !item || !panel )
        return;
    [panel.window makeFirstResponder:panel];
    const auto request = std::make_shared<DirectoryChangeRequest>();
    request->RequestedDirectory = item.Directory();
    request->RequestFocusedEntry = item.Filename();
    request->VFS = item.Host();
    request->InitiatedByUser = true;
    [panel.controller GoToDirWithContext:request];
}

- (bool)moveToAdjacentFolder:(bool)_right
{
    PanelController *const controller = m_Panel.controller;
    if( !m_LastListing || !controller )
        return false;
    if( controller.isLoadingListing )
        return true;
    if( !_right )
        actions::GoToEnclosingFolder{}.Perform(controller, nil);
    else if( const auto item = m_Panel.item; item && item.IsDir() && !item.IsDotDot() )
        actions::GoIntoFolder{false}.Perform(controller, nil);
    return true;
}

- (void)setData:(data::Model *)_data
{
    m_Data = _data;
    [m_Active setData:_data];
    [self onDataChanged];
    if( !_data )
        [self setCursorPosition:-1];
}

- (int)cursorPosition
{
    return m_Active.cursorPosition;
}
- (int)itemsInColumn
{
    return m_Active.itemsInColumn;
}
- (int)maxNumberOfVisibleItems
{
    return m_Active.maxNumberOfVisibleItems;
}
- (void)onVolatileDataChanged
{
    [m_Active onVolatileDataChanged];
}
- (void)onDataSortingHasChanged
{
    [m_Active onDataSortingHasChanged];
}
- (bool)isItemVisible:(int)_index
{
    const auto frame = [self frameOfItemAtIndex:_index];
    return frame && NSIntersectsRect(*frame, self.bounds) && [m_Active isItemVisible:_index];
}
- (std::optional<NSRect>)frameOfItemAtIndex:(int)_index
{
    const auto frame = [m_Active frameOfItemAtIndex:_index];
    return frame ? std::optional{[self convertRect:*frame fromView:m_Active]} : std::nullopt;
}
- (void)setupFieldEditor:(NCPanelViewFieldEditor *)_editor forItemAtIndex:(int)_index
{
    [m_Active setupFieldEditor:_editor forItemAtIndex:_index];
}
- (int)topVisibleItemIndex
{
    return m_Active.topVisibleItemIndex;
}
- (void)scrollToTopItemAtIndex:(int)_sorted_index
{
    [m_Active scrollToTopItemAtIndex:_sorted_index];
}
- (NSPoint)viewportScrollPosition
{
    return m_Active.viewportScrollPosition;
}
- (void)restoreViewportScrollPosition:(NSPoint)_position
{
    [m_Active restoreViewportScrollPosition:_position];
}
- (void)onScrollToBeginning:(NSEvent *)_event
{
    [m_Active onScrollToBeginning:_event];
}
- (void)onScrollToEnd:(NSEvent *)_event
{
    [m_Active onScrollToEnd:_event];
}
- (void)onPageUp:(NSEvent *)_event
{
    [m_Active onPageUp:_event];
}
- (void)onPageDown:(NSEvent *)_event
{
    [m_Active onPageDown:_event];
}
@end
