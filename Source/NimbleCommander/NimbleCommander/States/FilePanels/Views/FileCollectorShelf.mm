// Copyright (C) 2026 Das Commander contributors. Subject to GNU General Public License version 3.
#include "FileCollectorShelf.h"
#include "../FilesDraggingSource.h"
#include "../Helpers/FileCollectorStorage.h"
#include <Base/dispatch_cpp.h>
#include <NimbleCommander/Bootstrap/AppDelegate.h>
#include <NimbleCommander/Core/ExternalTerminal.h>
#include <Utility/StringExtras.h>
#include <Utility/ObjCpp.h>
#include <Quartz/Quartz.h>
#include <algorithm>
#include <VFS/Host.h>
#include <VFS/VFS.h>

namespace {
using namespace nc::panel;

NSString *const g_CollectorSaveStatusChanged = @"NCFileCollectorSaveStatusChanged";

std::shared_ptr<FileCollectorStorage> &CollectorStorageSlot()
{
    [[clang::no_destroy]] static std::shared_ptr<FileCollectorStorage> storage;
    return storage;
}

std::shared_ptr<FileCollectorStorage> SharedCollectorStorage()
{
    auto &storage = CollectorStorageSlot();
    if( !storage ) {
        storage = std::make_shared<FileCollectorStorage>(
            NCAppDelegate.me.supportDirectory / "file_collector.json", "Default", true, [](bool _failed) {
                dispatch_to_main_queue([_failed] {
                    [NSNotificationCenter.defaultCenter postNotificationName:g_CollectorSaveStatusChanged object:nil];
                    if( _failed && CollectorStorageSlot()->HasPersistenceFailure() ) {
                        if( NSWindow *const window = NSApp.keyWindow ) {
                            NSAlert *const alert = [[NSAlert alloc] init];
                            alert.messageText = @"File Collector Could Not Save Changes";
                            alert.informativeText =
                                @"Keep Das Commander open while you free disk space or restore write access. Your "
                                @"collections are still available in this session.";
                            [alert beginSheetModalForWindow:window completionHandler:nil];
                        }
                    }
                });
            });
        if( storage->PersistenceIsBlocked() ) {
            dispatch_to_main_queue([] {
                NSAlert *const alert = [[NSAlert alloc] init];
                alert.messageText = @"File Collector Could Not Load Saved Collections";
                alert.informativeText =
                    @"The saved file was preserved. Changes to collections in this session will not be saved.";
                if( NSWindow *const window = NSApp.keyWindow )
                    [alert beginSheetModalForWindow:window completionHandler:nil];
            });
        }
    }
    return storage;
}

NSURL *CollectedFileURL(const CollectedItem &_item)
{
    return [NSURL fileURLWithFileSystemRepresentation:_item.path.c_str() isDirectory:_item.is_dir relativeToURL:nil];
}
} // namespace

@interface NCFileCollectorTable : NSTableView
@property(nonatomic, copy) BOOL (^handleKey)(NSEvent *);
@end

@implementation NCFileCollectorTable
@synthesize handleKey;
- (void)keyDown:(NSEvent *)_event
{
    if( self.handleKey && self.handleKey(_event) )
        return;
    [super keyDown:_event];
}
@end

@interface NCFileCollectorShelf () <NSTableViewDataSource, NSTableViewDelegate, NSMenuItemValidation>
@end

@implementation NCFileCollectorShelf {
    std::shared_ptr<FileCollectorStorage> m_Storage;
    FileCollectorStorage::ObservationTicket m_Changes;
    std::shared_ptr<const CollectionTab> m_Active;
    std::vector<CollectionTabSummary> m_Collections;
    NSPopUpButton *m_TabSelector;
    NSTableView *m_Table;
    NSTextField *m_Status;
    NSPopover *m_Preview;
    QLPreviewView *m_QuickLook;
}

@synthesize closeShelf;
@synthesize openLocation;

+ (BOOL)flushSavedCollectionsIfOpen
{
    const auto &storage = CollectorStorageSlot();
    return !storage || storage->FlushPersistence();
}

- (void)dealloc
{
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (void)onSaveStatusChanged:(NSNotification *) [[maybe_unused]] _notification
{
    [self updateStatus];
}

- (instancetype)initWithFrame:(NSRect)_frame
{
    self = [super initWithFrame:_frame];
    if( !self )
        return nil;
    m_Storage = SharedCollectorStorage();
    m_TabSelector = [NSPopUpButton new];
    m_TabSelector.target = self;
    m_TabSelector.action = @selector(selectTab:);
    m_TabSelector.accessibilityLabel = @"Collector tab";
    NSButton *const create = [NSButton buttonWithTitle:@"New Tab" target:self action:@selector(editTab:)];
    NSButton *const rename = [NSButton buttonWithTitle:@"Rename" target:self action:@selector(editTab:)];
    rename.tag = 1;
    NSButton *const close = [NSButton buttonWithTitle:@"Close Shelf" target:self action:@selector(close:)];
    NSStackView *const toolbar = [NSStackView stackViewWithViews:@[m_TabSelector, create, rename, close]];
    toolbar.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    toolbar.spacing = 4;

    NCFileCollectorTable *const table = [NCFileCollectorTable new];
    __weak NCFileCollectorShelf *const weak_shelf = self;
    table.handleKey = ^BOOL(NSEvent *event) {
      return [weak_shelf handleCollectorKey:event];
    };
    m_Table = table;
    m_Table.dataSource = self;
    m_Table.delegate = self;
    m_Table.target = self;
    m_Table.doubleAction = @selector(openSelected:);
    m_Table.menu = [self makeRowMenu];
    m_Table.allowsMultipleSelection = YES;
    m_Table.usesAlternatingRowBackgroundColors = YES;
    m_Table.columnAutoresizingStyle = NSTableViewLastColumnOnlyAutoresizingStyle;
    for( NSString *identifier in @[@"Name", @"Folder"] ) {
        NSTableColumn *const column = [[NSTableColumn alloc] initWithIdentifier:identifier];
        column.title = identifier;
        [m_Table addTableColumn:column];
    }
    [m_Table registerForDraggedTypes:@[NSPasteboardTypeFileURL, FilesDraggingSource.privateDragUTI]];
    [m_Table setDraggingSourceOperationMask:NSDragOperationCopy forLocal:YES];
    [m_Table setDraggingSourceOperationMask:NSDragOperationCopy forLocal:NO];
    NSScrollView *const scroll = [NSScrollView new];
    scroll.documentView = m_Table;
    scroll.hasVerticalScroller = YES;
    scroll.autohidesScrollers = YES;

    m_Status = [NSTextField labelWithString:@""];
    m_Status.lineBreakMode = NSLineBreakByTruncatingTail;
    [m_Status setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                       forOrientation:NSLayoutConstraintOrientationHorizontal];
    NSButton *const remove = [NSButton buttonWithTitle:@"Remove Selected"
                                                target:self
                                                action:@selector(removeSelected:)];
    NSButton *const delete_tab = [NSButton buttonWithTitle:@"Delete Tab" target:self action:@selector(deleteTab:)];
    NSStackView *const footer = [NSStackView stackViewWithViews:@[m_Status, remove, delete_tab]];
    footer.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    footer.spacing = 4;
    NSStackView *const content = [NSStackView stackViewWithViews:@[toolbar, scroll, footer]];
    content.orientation = NSUserInterfaceLayoutOrientationVertical;
    content.alignment = NSLayoutAttributeLeading;
    content.edgeInsets = NSEdgeInsetsMake(6, 6, 6, 6);
    content.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:content];
    [NSLayoutConstraint activateConstraints:@[
        [toolbar.widthAnchor constraintEqualToAnchor:content.widthAnchor constant:-12.],
        [scroll.widthAnchor constraintEqualToAnchor:content.widthAnchor constant:-12.],
        [footer.widthAnchor constraintEqualToAnchor:content.widthAnchor constant:-12.],
        [content.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [content.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [content.topAnchor constraintEqualToAnchor:self.topAnchor],
        [content.bottomAnchor constraintEqualToAnchor:self.bottomAnchor]
    ]];

    __weak NCFileCollectorShelf *const weak_self = self;
    m_Changes = m_Storage->ObserveChanges(FileCollectorStorage::CollectionsChanged |
                                              FileCollectorStorage::ActiveCollectionChanged,
                                          [weak_self] { dispatch_to_main_queue([weak_self] { [weak_self reload]; }); });
    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(onSaveStatusChanged:)
                                               name:g_CollectorSaveStatusChanged
                                             object:nil];
    [self reload];
    return self;
}

- (void)reload
{
    [m_Table.menu cancelTracking]; // its clicked row may now be another item
    m_Active = m_Storage->ActiveCollectionSnapshot();
    m_Collections = m_Storage->CollectionSummaries();
    [m_TabSelector removeAllItems];
    for( const auto &tab : m_Collections ) {
        NSString *const title = [NSString stringWithUTF8StdString:tab.title] ?: @"Untitled";
        NSMenuItem *const item = [[NSMenuItem alloc] initWithTitle:title action:nil keyEquivalent:@""];
        [m_TabSelector.menu addItem:item];
        if( m_Active && tab.id == m_Active->id )
            [m_TabSelector selectItem:item];
    }
    [m_Table deselectAll:nil];
    [m_Table reloadData];
    [self updateStatus];
}

- (void)updateStatus
{
    if( m_Storage->HasPersistenceFailure() )
        m_Status.stringValue = @"Collection changes are unsaved.";
    else if( m_Storage->PersistenceIsBlocked() )
        m_Status.stringValue = @"The saved file is unreadable. Changes are temporary.";
    else if( m_Active && !m_Active->items.empty() )
        m_Status.stringValue = [NSString stringWithFormat:@"%zu items", m_Active->items.size()];
    else
        m_Status.stringValue = @"Drop files here to collect their paths.";
}

- (void)addItems:(const std::vector<VFSListingItem> &)_items
{
    std::vector<CollectedItemInput> inputs;
    inputs.reserve(_items.size());
    for( const auto &item : _items )
        if( item && !item.IsDotDot() && item.Host()->IsNativeFS() )
            inputs.push_back({.path = item.Path(), .is_dir = item.IsDir()});
    if( inputs.empty() ) {
        m_Status.stringValue = @"Only local and mounted files can be collected.";
        return;
    }
    m_Storage->AddItems(m_Storage->ActiveCollectionId(), inputs);
}

- (void)selectTab:(NSPopUpButton *)_sender
{
    const auto index = static_cast<size_t>(_sender.indexOfSelectedItem);
    if( index < m_Collections.size() )
        m_Storage->SetActiveCollection(m_Collections[index].id);
}

- (void)editTab:(NSButton *)_sender
{
    if( !self.window )
        return;
    const std::string id = _sender.tag == 1 && m_Active ? m_Active->id : std::string{};
    NSAlert *const prompt = [NSAlert new];
    prompt.messageText = id.empty() ? @"New Collector Tab" : @"Rename Collector Tab";
    NSTextField *const name = [[NSTextField alloc] initWithFrame:NSMakeRect(0., 0., 220., 24.)];
    if( !id.empty() )
        name.stringValue = [NSString stringWithUTF8StdString:m_Active->title] ?: @"";
    prompt.accessoryView = name;
    [prompt addButtonWithTitle:@"Save"];
    [prompt addButtonWithTitle:@"Cancel"];
    [prompt.window setInitialFirstResponder:name];
    const auto storage = m_Storage;
    [prompt beginSheetModalForWindow:self.window
                   completionHandler:^(NSModalResponse result) {
                     if( result != NSAlertFirstButtonReturn )
                         return;
                     NSString *const title = [name.stringValue
                         stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
                     if( title.length == 0 )
                         return;
                     if( id.empty() )
                         storage->SetActiveCollection(storage->CreateCollection(title.UTF8String));
                     else
                         storage->RenameCollection(id, title.UTF8String);
                   }];
}

- (void)deleteTab:(id) [[maybe_unused]] _sender
{
    if( !m_Active || !self.window )
        return;
    const auto id = m_Active->id;
    const auto storage = m_Storage;
    NSAlert *const confirm = [NSAlert new];
    confirm.messageText = @"Delete Collector Tab?";
    confirm.informativeText = @"This removes the tab and its saved references from the Collector.";
    [confirm addButtonWithTitle:@"Cancel"];
    [confirm addButtonWithTitle:@"Delete Tab"];
    [confirm beginSheetModalForWindow:self.window
                    completionHandler:^(NSModalResponse result) {
                      if( result == NSAlertSecondButtonReturn )
                          storage->DeleteCollection(id);
                    }];
}

- (void)removeSelected:(id) [[maybe_unused]] _sender
{
    if( !m_Active )
        return;
    std::vector<std::string> paths;
    for( NSUInteger index = m_Table.selectedRowIndexes.firstIndex; index != NSNotFound;
         index = [m_Table.selectedRowIndexes indexGreaterThanIndex:index] )
        if( index < m_Active->items.size() )
            paths.push_back(m_Active->items[index].path);
    m_Storage->RemovePaths(m_Active->id, paths);
}

- (void)close:(id) [[maybe_unused]] _sender
{
    if( self.closeShelf )
        self.closeShelf();
}

- (void)openSelected:(id) [[maybe_unused]] _sender
{
    [self openRow:m_Table.clickedRow reveal:false];
}

- (NSMenu *)makeRowMenu
{
    NSMenu *const menu = [NSMenu new];
    const auto add = [&](NSString *_title, SEL _action) {
        [menu addItemWithTitle:_title action:_action keyEquivalent:@""].target = self;
    };
    add(@"Open", @selector(openSelected:));
    add(@"Reveal in Opposite Panel", @selector(revealClicked:));
    add(@"Open in Terminal", @selector(openClickedInTerminal:));
    return menu;
}

- (BOOL)validateMenuItem:(NSMenuItem *)_item
{
    NSURL *const url = [self urlAtRow:m_Table.clickedRow];
    if( _item.action != @selector(openClickedInTerminal:) )
        return url != nil;
    // Uses the stored kind, so an unresponsive volume cannot stall the menu.
    const bool can_open = url != nil && m_Active->items[m_Table.clickedRow].is_dir &&
                          !nc::core::HasPackageExtension(m_Active->items[m_Table.clickedRow].filename);
    _item.hidden = !can_open;
    if( can_open )
        _item.title = nc::core::OpenInExternalTerminalMenuTitle(NCAppDelegate.me.globalConfig);
    return can_open;
}

- (void)revealClicked:(id) [[maybe_unused]] _sender
{
    [self openRow:m_Table.clickedRow reveal:true];
}

- (void)openClickedInTerminal:(id) [[maybe_unused]] _sender
{
    if( NSURL *const url = [self urlAtRow:m_Table.clickedRow] )
        nc::core::OpenDirectoryInExternalTerminal(
            url.fileSystemRepresentation, NCAppDelegate.me.globalConfig, self.window);
}

- (NSURL *)urlAtRow:(NSInteger)_row
{
    const auto index = static_cast<size_t>(_row);
    return m_Active && index < m_Active->items.size() ? CollectedFileURL(m_Active->items[index]) : nil;
}

- (void)openRow:(NSInteger)_row reveal:(bool)_reveal
{
    NSURL *const url = [self urlAtRow:_row];
    if( url != nil && self.openLocation ) {
        [m_Preview close];
        self.openLocation(url, _reveal);
    }
}

- (BOOL)handleCollectorKey:(NSEvent *)_event
{
    constexpr auto modifiers =
        NSEventModifierFlagCommand | NSEventModifierFlagControl | NSEventModifierFlagOption | NSEventModifierFlagShift;
    const auto flags = _event.modifierFlags & modifiers;
    NSString *const characters = _event.charactersIgnoringModifiers;
    if( characters.length != 1 )
        return NO;
    const auto key = [characters characterAtIndex:0];
    if( (key == NSCarriageReturnCharacter || key == NSEnterCharacter) &&
        (flags == 0 || flags == NSEventModifierFlagShift) ) {
        if( !_event.isARepeat )
            [self openRow:m_Table.selectedRow reveal:flags == NSEventModifierFlagShift];
        return YES;
    }
    if( key == ' ' && flags == 0 ) {
        if( !_event.isARepeat )
            [self togglePreview];
        return YES;
    }
    if( key == 0x1B && flags == 0 && m_Preview.isShown ) {
        [m_Preview close];
        return YES;
    }
    return NO;
}

- (void)togglePreview
{
    if( m_Preview.isShown ) {
        [m_Preview close];
        return;
    }
    const NSInteger row = m_Table.selectedRow;
    NSURL *const url = [self urlAtRow:row];
    if( url == nil )
        return;
    if( m_Preview == nil ) {
        m_QuickLook = [[QLPreviewView alloc] initWithFrame:NSMakeRect(0., 0., 460., 360.)
                                                     style:QLPreviewViewStyleNormal];
        if( m_QuickLook == nil )
            return;
        m_Preview = [NSPopover new];
        m_Preview.behavior = NSPopoverBehaviorTransient;
        m_Preview.contentViewController = [NSViewController new];
        m_Preview.contentViewController.view = m_QuickLook;
        m_Preview.contentSize = m_QuickLook.frame.size;
    }
    m_QuickLook.previewItem = url;
    [m_Preview showRelativeToRect:[m_Table rectOfRow:row] ofView:m_Table preferredEdge:NSRectEdgeMaxX];
}

- (void)tableViewSelectionDidChange:(NSNotification *) [[maybe_unused]] _notification
{
    if( !m_Preview.isShown )
        return;
    NSURL *const url = [self urlAtRow:m_Table.selectedRow];
    if( url )
        m_QuickLook.previewItem = url;
    else
        [m_Preview close];
}

- (void)viewWillMoveToWindow:(NSWindow *)_window
{
    if( _window == nil ) {
        [m_Preview close];
        m_QuickLook.previewItem = nil;
    }
    [super viewWillMoveToWindow:_window];
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *) [[maybe_unused]] _table
{
    return m_Active ? static_cast<NSInteger>(m_Active->items.size()) : 0;
}

- (NSView *)tableView:(NSTableView *)_table viewForTableColumn:(NSTableColumn *)_column row:(NSInteger)_row
{
    if( !m_Active || static_cast<size_t>(_row) >= m_Active->items.size() )
        return nil;
    const auto &item = m_Active->items[static_cast<size_t>(_row)];
    NSTextField *label = [_table makeViewWithIdentifier:_column.identifier owner:self];
    if( label == nil ) {
        label = [NSTextField labelWithString:@""];
        label.identifier = _column.identifier;
        label.lineBreakMode = NSLineBreakByTruncatingMiddle;
    }
    const auto &text = [_column.identifier isEqualToString:@"Name"] ? item.filename : item.directory;
    label.stringValue = [NSString stringWithUTF8StdString:text] ?: @"";
    return label;
}

- (id<NSPasteboardWriting>)tableView:(NSTableView *) [[maybe_unused]] _table pasteboardWriterForRow:(NSInteger)_row
{
    if( !m_Active || static_cast<size_t>(_row) >= m_Active->items.size() )
        return nil;
    return CollectedFileURL(m_Active->items[static_cast<size_t>(_row)]);
}

- (NSDragOperation)tableView:(NSTableView *)_table
                validateDrop:(id<NSDraggingInfo>)_info
                 proposedRow:(NSInteger) [[maybe_unused]] _row
       proposedDropOperation:(NSTableViewDropOperation) [[maybe_unused]] _operation
{
    if( _info.draggingSource == _table )
        return NSDragOperationNone;
    if( auto *const source = nc::objc_cast<FilesDraggingSource>(_info.draggingSource) ) {
        if( !std::ranges::any_of(source.items, [](const VFSListingItem &_item) {
                return _item && !_item.IsDotDot() && _item.Host()->IsNativeFS();
            }) )
            return NSDragOperationNone;
    }
    else if( ![_info.draggingPasteboard.types containsObject:NSPasteboardTypeFileURL] ) {
        return NSDragOperationNone;
    }
    [_table setDropRow:-1 dropOperation:NSTableViewDropOn];
    return NSDragOperationCopy;
}

- (BOOL)tableView:(NSTableView *) [[maybe_unused]] _table
       acceptDrop:(id<NSDraggingInfo>)_info
              row:(NSInteger) [[maybe_unused]] _row
    dropOperation:(NSTableViewDropOperation) [[maybe_unused]] _operation
{
    if( auto *const source = nc::objc_cast<FilesDraggingSource>(_info.draggingSource) ) {
        [self addItems:source.items];
        return YES;
    }
    const NSArray<NSURL *> *urls =
        [_info.draggingPasteboard readObjectsForClasses:@[NSURL.class]
                                                options:@{NSPasteboardURLReadingFileURLsOnlyKey: @YES}];
    std::vector<CollectedItemInput> inputs;
    for( NSURL *url in urls ) {
        if( !url.isFileURL || (url.host.length != 0 && ![url.host isEqualToString:@"localhost"]) )
            continue;
        if( const char *path = url.fileSystemRepresentation )
            inputs.push_back({.path = path, .is_dir = bool(url.hasDirectoryPath)});
    }
    if( inputs.empty() )
        return NO;
    m_Storage->AddItems(m_Storage->ActiveCollectionId(), inputs);
    return YES;
}

@end
