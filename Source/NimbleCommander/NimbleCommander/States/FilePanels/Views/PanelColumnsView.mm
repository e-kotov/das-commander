// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "PanelColumnsView.h"
#include "../Actions/GoToFolder.h"
#include "../List/PanelListView.h"
#include "../PanelController.h"
#include "../PanelView.h"
#include <Base/dispatch_cpp.h>
#include <Panel/PanelData.h>
#include <Utility/PathManip.h>
#include <Utility/StringExtras.h>
#include <algorithm>
#include <atomic>

using namespace nc;
using namespace nc::panel;
using utility::PathManip;

namespace {
constexpr size_t g_MaxAncestorColumns = 12;
constexpr CGFloat g_MinColumnWidth = 150;
constexpr CGFloat g_MaxColumnWidth = 260;
} // namespace

@interface NCFolderNavigationColumn : NSScrollView <NSTableViewDataSource, NSTableViewDelegate>
- (instancetype)initWithAction:(SEL)_action target:(id)_target;
- (void)showListing:(VFSListingPtr)_listing sorted:(std::vector<unsigned>)_sorted focused:(std::string_view)_focused;
- (VFSListingItem)itemAtRow:(NSInteger)_row;
@property(nonatomic, readonly) NSTableView *table;
@property(nonatomic, readonly) std::string_view directory;
@end

@implementation NCFolderNavigationColumn {
    NSTableColumn *m_Name;
    VFSListingPtr m_Listing;
    std::vector<unsigned> m_Sorted;
}
@synthesize table = m_Table;

- (instancetype)initWithAction:(SEL)_action target:(id)_target
{
    self = [super initWithFrame:NSZeroRect];
    if( !self )
        return nil;

    self.hasVerticalScroller = true;
    m_Table = [[NSTableView alloc] initWithFrame:NSZeroRect];
    m_Table.usesAlternatingRowBackgroundColors = true;
    m_Table.allowsColumnReordering = false;
    m_Table.allowsColumnResizing = false;
    m_Table.columnAutoresizingStyle = NSTableViewLastColumnOnlyAutoresizingStyle;
    m_Table.rowHeight = 19;
    m_Table.target = _target;
    m_Table.action = _action;
    m_Table.delegate = self;
    m_Table.dataSource = self;
    m_Name = [[NSTableColumn alloc] initWithIdentifier:@"Folder entry"];
    [m_Table addTableColumn:m_Name];
    self.documentView = m_Table;
    return self;
}

- (void)showListing:(VFSListingPtr)_listing sorted:(std::vector<unsigned>)_sorted focused:(std::string_view)_focused
{
    m_Listing = std::move(_listing);
    m_Sorted = std::move(_sorted);
    [m_Table reloadData];
    m_Name.title = m_Listing ? [NSString stringWithUTF8StdString:m_Listing->Directory()] ?: @"" : @"";
    const auto focused =
        std::ranges::find_if(m_Sorted, [&](unsigned _index) { return m_Listing->Filename(_index) == _focused; });
    if( focused != m_Sorted.end() ) {
        const auto row = static_cast<NSInteger>(focused - m_Sorted.begin());
        [m_Table selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:false];
        [m_Table scrollRowToVisible:row];
    }
}

- (std::string_view)directory
{
    return m_Listing ? std::string_view{m_Listing->Directory()} : std::string_view{};
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *) [[maybe_unused]] _table
{
    return static_cast<NSInteger>(m_Sorted.size());
}

- (VFSListingItem)itemAtRow:(NSInteger)_row
{
    if( _row < 0 || static_cast<size_t>(_row) >= m_Sorted.size() )
        return {};
    return m_Listing->Item(m_Sorted[_row]);
}

- (NSView *)tableView:(NSTableView *)_table
    viewForTableColumn:(NSTableColumn *) [[maybe_unused]] _column
                   row:(NSInteger)_row
{
    const auto item = [self itemAtRow:_row];
    if( !item )
        return nil;

    const auto ident = @"Folder column row";
    NSTextField *label = [_table makeViewWithIdentifier:ident owner:nil];
    if( !label ) {
        label = [NSTextField labelWithString:@""];
        label.identifier = ident;
        label.lineBreakMode = NSLineBreakByTruncatingMiddle;
    }
    NSString *const name = item.DisplayNameNS() ?: @"";
    label.stringValue = item.IsDir() ? [name stringByAppendingString:@"  ›"] : name;
    return label;
}

@end

@implementation NCPanelColumnsView {
    __weak PanelView *m_Panel;
    NCPanelListView *m_Active;
    NSScrollView *m_Scroll;
    NSView *m_Document;
    NSMutableArray<NCFolderNavigationColumn *> *m_Ancestors;
    NCFolderNavigationColumn *m_Child;
    const data::Model *m_Data;
    VFSListingPtr m_LastListing;
    std::vector<unsigned> m_LastSorted;
    VFSHostPtr m_RequestedHost;
    std::string m_RequestedPath;
    dispatch_queue_t m_Queue;
    std::shared_ptr<std::atomic_uint64_t> m_Generation;
    bool m_RevealActive;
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

    m_Scroll = [[NSScrollView alloc] initWithFrame:self.bounds];
    m_Scroll.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    m_Scroll.hasHorizontalScroller = true;
    m_Scroll.autohidesScrollers = true;
    m_Document = [[NSView alloc] initWithFrame:NSZeroRect];
    m_Scroll.documentView = m_Document;
    [self addSubview:m_Scroll];
    m_Active.translatesAutoresizingMaskIntoConstraints = true;
    [m_Document addSubview:m_Active];
    m_Child = [[NCFolderNavigationColumn alloc] initWithAction:@selector(columnClicked:) target:self];
    m_Child.hidden = true;
    [m_Document addSubview:m_Child];
    return self;
}

- (void)dealloc
{
    ++*m_Generation;
}

- (void)layout
{
    [super layout];
    const auto viewport = m_Scroll.contentSize;
    const auto count = m_Ancestors.count + 1 + (m_Child.hidden ? 0 : 1);
    const auto width = count == 1 ? viewport.width : std::clamp(viewport.width / 2, g_MinColumnWidth, g_MaxColumnWidth);
    m_Document.frame = NSMakeRect(0, 0, std::max(viewport.width, static_cast<CGFloat>(count) * width), viewport.height);
    CGFloat x = 0;
    for( NCFolderNavigationColumn *column in m_Ancestors ) {
        column.frame = NSMakeRect(x, 0, width - 1, viewport.height);
        x += width;
    }
    m_Active.frame = NSMakeRect(x, 0, width - 1, viewport.height);
    m_Child.frame = NSMakeRect(x + width, 0, width - 1, viewport.height);
    if( m_RevealActive ) {
        const auto offset = std::clamp(x + (m_Child.hidden ? width : 2 * width) - viewport.width, 0., x);
        [m_Scroll.contentView scrollToPoint:NSMakePoint(offset, 0)];
        [m_Scroll reflectScrolledClipView:m_Scroll.contentView];
        m_RevealActive = false;
    }
}

- (void)removeAncestorsFrom:(NSUInteger)_first
{
    while( m_Ancestors.count > _first ) {
        [m_Ancestors.lastObject removeFromSuperview];
        [m_Ancestors removeLastObject];
    }
}

- (void)updateAncestorsForListing:(const VFSListingPtr &)_listing
{
    if( !_listing || !m_LastListing || _listing->Host() != m_LastListing->Host() ) {
        [self removeAncestorsFrom:0];
        return;
    }

    const auto previous = PathManip::WithoutTrailingSlashes(m_LastListing->Directory());
    const auto current = PathManip::WithoutTrailingSlashes(_listing->Directory());
    if( current == previous )
        return;
    if( PathManip::WithoutTrailingSlashes(PathManip::Parent(current)) == previous ) {
        if( m_Ancestors.count == g_MaxAncestorColumns ) {
            [m_Ancestors.firstObject removeFromSuperview];
            [m_Ancestors removeObjectAtIndex:0];
        }
        auto *const column = [[NCFolderNavigationColumn alloc] initWithAction:@selector(columnClicked:) target:self];
        [column showListing:m_LastListing sorted:std::move(m_LastSorted) focused:PathManip::Filename(current)];
        [m_Document addSubview:column];
        [m_Ancestors addObject:column];
        return;
    }

    NSUInteger index = 0;
    for( NCFolderNavigationColumn *column in m_Ancestors ) {
        if( PathManip::WithoutTrailingSlashes(column.directory) == current ) {
            [self removeAncestorsFrom:index];
            return;
        }
        ++index;
    }
    [self removeAncestorsFrom:0];
}

- (void)onDataChanged
{
    [m_Active onDataChanged];
    const bool is_directory =
        m_Data && m_Data->Type() == data::Model::PanelType::Directory && !m_Panel.controller.isFlatView;
    const auto listing = is_directory && m_Data->Listing().IsUniform() ? m_Data->ListingPtr() : VFSListingPtr{};
    [self updateAncestorsForListing:listing];
    m_LastListing = listing;
    if( m_LastListing ) {
        m_LastSorted = m_Data->SortedDirectoryEntries();
        std::erase_if(m_LastSorted, [self](unsigned _index) { return m_LastListing->IsDotDot(_index); });
    }
    else {
        m_LastSorted.clear();
    }
    m_RevealActive = true;
    self.needsLayout = true;
}

- (void)setCursorPosition:(int)_cursor
{
    m_Active.cursorPosition = _cursor;
    const auto item = m_LastListing ? m_Data->EntryAtSortPosition(_cursor) : VFSListingItem{};
    const bool directory = item && item.IsDir() && !item.IsDotDot();
    const auto path = directory ? item.Path() : std::string{};
    const auto host = directory ? item.Host() : VFSHostPtr{};
    if( path == m_RequestedPath && host == m_RequestedHost )
        return;
    m_RequestedPath = path;
    m_RequestedHost = host;
    const auto generation = m_Generation;
    const auto request = ++*generation;
    m_Child.hidden = true;
    m_RevealActive = true;
    self.needsLayout = true;
    if( !host )
        return;

    const auto sort = m_Data->SortMode();
    const auto show_hidden = m_Data->HardFiltering().show_hidden;
    const auto flags = m_Panel.controller.vfsFetchingFlags | VFSFlags::F_NoDotDot;
    __weak NCPanelColumnsView *const weak_self = self;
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
                              listing = std::move(prepared.listing),
                              sorted = std::move(prepared.entries_by_custom_sort)]() mutable {
          NCPanelColumnsView *const view = weak_self;
          if( view && !cancelled() )
              [view showChildListing:std::move(listing) sorted:std::move(sorted)];
      });
    });
}

- (void)showChildListing:(VFSListingPtr)_listing sorted:(std::vector<unsigned>)_sorted
{
    [m_Child showListing:std::move(_listing) sorted:std::move(_sorted) focused:{}];
    m_Child.hidden = false;
    m_RevealActive = true;
    self.needsLayout = true;
}

- (void)columnClicked:(NSTableView *)_table
{
    NCFolderNavigationColumn *column = m_Child;
    if( column.table != _table ) {
        for( NCFolderNavigationColumn *candidate in m_Ancestors ) {
            if( candidate.table == _table ) {
                column = candidate;
                break;
            }
        }
    }
    const auto item = [column itemAtRow:_table.clickedRow];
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
- (std::optional<std::string>)topVisibleItemName
{
    return m_Active.topVisibleItemName;
}
- (void)scrollToTopItemNamed:(std::string_view)_name
{
    [m_Active scrollToTopItemNamed:_name];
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
