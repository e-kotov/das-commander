// Copyright (C) 2026 Michael Kazakov. Subject to GNU General Public License version 3.
#include "UndoHistoryWindowController.h"
#include "FileUndoManager.h"
#include <Utility/StringExtras.h>
#include <ctime>

using namespace nc::panel::undo;

static NSString *SymbolNameForKind(UndoActionKind _kind)
{
    switch( _kind ) {
        case UndoActionKind::Move:
            return @"arrow.right.doc.on.clipboard";
        case UndoActionKind::Copy:
            return @"doc.on.doc";
        case UndoActionKind::Rename:
            return @"pencil";
        case UndoActionKind::Trash:
            return @"trash";
        case UndoActionKind::Duplicate:
            return @"plus.square.on.square";
        case UndoActionKind::BatchRename:
            return @"list.bullet.rectangle";
        case UndoActionKind::NewFolder:
            return @"folder.badge.plus";
    }
    return @"doc";
}

static NSString *FormatTimestamp(std::chrono::system_clock::time_point _tp)
{
    const std::time_t tt = std::chrono::system_clock::to_time_t(_tp);
    std::tm local_tm{};
    localtime_r(&tt, &local_tm);
    char buf[16];
    std::strftime(buf, sizeof(buf), "%H:%M:%S", &local_tm);
    return [NSString stringWithUTF8String:buf];
}

@interface NCUndoHistoryWindowController () <NSTableViewDataSource, NSTableViewDelegate>
@end

@implementation NCUndoHistoryWindowController {
    NSTableView *m_TableView;
    NSButton *m_UndoButton;
    NSButton *m_RedoButton;
    NSButton *m_ClearButton;
    NSTextField *m_StatusLabel;
    std::vector<UndoHistoryItemView> m_Items;
    FileUndoManager::ObservationTicket m_Observation;
}

+ (instancetype)shared
{
    static NCUndoHistoryWindowController *inst = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
      inst = [[NCUndoHistoryWindowController alloc] init];
    });
    return inst;
}

- (instancetype)init
{
    const NSWindowStyleMask style = NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable |
                                    NSWindowStyleMaskUtilityWindow;
    NSPanel *const panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, 420, 380)
                                                      styleMask:style
                                                        backing:NSBackingStoreBuffered
                                                          defer:YES];
    panel.title = NSLocalizedString(@"Undo History", "Floating window title for file operation Undo History");
    panel.floatingPanel = YES;
    panel.hidesOnDeactivate = YES;
    panel.minSize = NSMakeSize(320, 220);
    panel.releasedWhenClosed = NO;
    [panel center];

    self = [super initWithWindow:panel];
    if( self ) {
        [self buildUI];
        __weak NCUndoHistoryWindowController *weak_self = self;
        m_Observation = FileUndoManager::Shared().ObserveChanges([weak_self] {
            if( auto strong_self = weak_self )
                [strong_self reloadHistory];
        });
        [self reloadHistory];
    }
    return self;
}

- (void)buildUI
{
    NSView *const root = self.window.contentView;

    m_TableView = [[NSTableView alloc] initWithFrame:NSZeroRect];
    m_TableView.headerView = nil;
    m_TableView.rowHeight = 32.0;
    m_TableView.usesAlternatingRowBackgroundColors = YES;
    m_TableView.allowsEmptySelection = YES;
    m_TableView.allowsMultipleSelection = NO;
    m_TableView.dataSource = self;
    m_TableView.delegate = self;

    NSTableColumn *const col = [[NSTableColumn alloc] initWithIdentifier:@"HistoryRow"];
    col.resizingMask = NSTableColumnAutoresizingMask;
    [m_TableView addTableColumn:col];

    NSScrollView *const scroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.hasVerticalScroller = YES;
    scroll.autohidesScrollers = YES;
    scroll.borderType = NSNoBorder;
    scroll.documentView = m_TableView;
    [root addSubview:scroll];

    NSBox *const sep = [[NSBox alloc] initWithFrame:NSZeroRect];
    sep.translatesAutoresizingMaskIntoConstraints = NO;
    sep.boxType = NSBoxSeparator;
    [root addSubview:sep];

    m_UndoButton = [NSButton buttonWithTitle:NSLocalizedString(@"Undo", "Undo button in Undo History panel")
                                      target:self
                                      action:@selector(onUndoClicked:)];
    m_UndoButton.translatesAutoresizingMaskIntoConstraints = NO;
    m_UndoButton.controlSize = NSControlSizeSmall;
    [root addSubview:m_UndoButton];

    m_RedoButton = [NSButton buttonWithTitle:NSLocalizedString(@"Redo", "Redo button in Undo History panel")
                                      target:self
                                      action:@selector(onRedoClicked:)];
    m_RedoButton.translatesAutoresizingMaskIntoConstraints = NO;
    m_RedoButton.controlSize = NSControlSizeSmall;
    [root addSubview:m_RedoButton];

    m_StatusLabel = [NSTextField labelWithString:@""];
    m_StatusLabel.translatesAutoresizingMaskIntoConstraints = NO;
    m_StatusLabel.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
    m_StatusLabel.textColor = NSColor.secondaryLabelColor;
    [root addSubview:m_StatusLabel];

    m_ClearButton = [NSButton buttonWithTitle:NSLocalizedString(@"Clear", "Clear button in Undo History panel")
                                       target:self
                                       action:@selector(onClearClicked:)];
    m_ClearButton.translatesAutoresizingMaskIntoConstraints = NO;
    m_ClearButton.controlSize = NSControlSizeSmall;
    [root addSubview:m_ClearButton];

    [NSLayoutConstraint activateConstraints:@[
        [scroll.leadingAnchor constraintEqualToAnchor:root.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:root.trailingAnchor],
        [scroll.topAnchor constraintEqualToAnchor:root.topAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:sep.topAnchor],

        [sep.leadingAnchor constraintEqualToAnchor:root.leadingAnchor],
        [sep.trailingAnchor constraintEqualToAnchor:root.trailingAnchor],
        [sep.bottomAnchor constraintEqualToAnchor:m_UndoButton.topAnchor constant:-8.0],

        [m_UndoButton.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:10.0],
        [m_UndoButton.bottomAnchor constraintEqualToAnchor:root.bottomAnchor constant:-8.0],

        [m_RedoButton.leadingAnchor constraintEqualToAnchor:m_UndoButton.trailingAnchor constant:6.0],
        [m_RedoButton.centerYAnchor constraintEqualToAnchor:m_UndoButton.centerYAnchor],

        [m_StatusLabel.leadingAnchor constraintGreaterThanOrEqualToAnchor:m_RedoButton.trailingAnchor constant:8.0],
        [m_StatusLabel.trailingAnchor constraintLessThanOrEqualToAnchor:m_ClearButton.leadingAnchor constant:-8.0],
        [m_StatusLabel.centerYAnchor constraintEqualToAnchor:m_UndoButton.centerYAnchor],

        [m_ClearButton.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-10.0],
        [m_ClearButton.centerYAnchor constraintEqualToAnchor:m_UndoButton.centerYAnchor],
    ]];
}

- (void)toggleWindow:(nullable id)_sender
{
    if( self.window.isVisible ) {
        [self.window orderOut:_sender];
    }
    else {
        [self reloadHistory];
        [self showWindow:_sender];
        [self.window makeKeyAndOrderFront:_sender];
    }
}

- (void)reloadHistory
{
    auto &mgr = FileUndoManager::Shared();
    m_Items = mgr.HistorySnapshot();
    [m_TableView reloadData];

    const bool busy = mgr.IsBusy();
    m_UndoButton.enabled = !busy && mgr.CanUndo();
    m_RedoButton.enabled = !busy && mgr.CanRedo();
    m_ClearButton.enabled = !busy && !m_Items.empty();

    NSString *const fmt = NSLocalizedString(@"%lu / %lu", "Undo history item count indicator");
    m_StatusLabel.stringValue = [NSString stringWithFormat:fmt,
                                                           static_cast<unsigned long>(mgr.UndoCount()),
                                                           static_cast<unsigned long>(FileUndoManager::kMaxHistory)];
}

- (IBAction)onUndoClicked:(id) [[maybe_unused]] _sender
{
    FileUndoManager::Shared().PerformUndo(NSApp.mainWindow);
}

- (IBAction)onRedoClicked:(id) [[maybe_unused]] _sender
{
    FileUndoManager::Shared().PerformRedo(NSApp.mainWindow);
}

- (IBAction)onClearClicked:(id) [[maybe_unused]] _sender
{
    FileUndoManager::Shared().Clear();
}

#pragma mark - NSTableViewDataSource & Delegate

- (NSInteger)numberOfRowsInTableView:(NSTableView *) [[maybe_unused]] _table_view
{
    return static_cast<NSInteger>(m_Items.size());
}

- (nullable NSView *)tableView:(NSTableView *)_table_view
            viewForTableColumn:(nullable NSTableColumn *) [[maybe_unused]] _table_column
                           row:(NSInteger)_row
{
    if( _row < 0 || static_cast<size_t>(_row) >= m_Items.size() )
        return nil;

    const auto &item = m_Items[static_cast<size_t>(_row)];
    const bool is_next_undo = !item.is_redo && (_row == 0 || m_Items[static_cast<size_t>(_row - 1)].is_redo);

    NSTableCellView *cell = [_table_view makeViewWithIdentifier:@"HistoryCell" owner:self];
    if( !cell ) {
        cell = [[NSTableCellView alloc] initWithFrame:NSMakeRect(0, 0, 380, 32)];
        cell.identifier = @"HistoryCell";

        NSImageView *const iv = [[NSImageView alloc] initWithFrame:NSZeroRect];
        iv.translatesAutoresizingMaskIntoConstraints = NO;
        iv.tag = 1;
        cell.imageView = iv;
        [cell addSubview:iv];

        NSTextField *const title = [NSTextField labelWithString:@""];
        title.translatesAutoresizingMaskIntoConstraints = NO;
        title.lineBreakMode = NSLineBreakByTruncatingMiddle;
        title.tag = 2;
        cell.textField = title;
        [cell addSubview:title];

        NSTextField *const time_lbl = [NSTextField labelWithString:@""];
        time_lbl.translatesAutoresizingMaskIntoConstraints = NO;
        time_lbl.font = [NSFont monospacedDigitSystemFontOfSize:NSFont.smallSystemFontSize weight:NSFontWeightRegular];
        time_lbl.textColor = NSColor.tertiaryLabelColor;
        time_lbl.alignment = NSTextAlignmentRight;
        time_lbl.tag = 3;
        [cell addSubview:time_lbl];

        [NSLayoutConstraint activateConstraints:@[
            [iv.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:8.0],
            [iv.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
            [iv.widthAnchor constraintEqualToConstant:16.0],
            [iv.heightAnchor constraintEqualToConstant:16.0],

            [title.leadingAnchor constraintEqualToAnchor:iv.trailingAnchor constant:8.0],
            [title.trailingAnchor constraintLessThanOrEqualToAnchor:time_lbl.leadingAnchor constant:-8.0],
            [title.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],

            [time_lbl.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor constant:-8.0],
            [time_lbl.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
            [time_lbl.widthAnchor constraintGreaterThanOrEqualToConstant:56.0],
        ]];
    }

    NSImage *img = [NSImage imageWithSystemSymbolName:SymbolNameForKind(item.kind) accessibilityDescription:nil];
    cell.imageView.image = img;
    cell.imageView.contentTintColor = item.is_redo
                                          ? NSColor.tertiaryLabelColor
                                          : (is_next_undo ? NSColor.controlAccentColor : NSColor.secondaryLabelColor);

    NSString *title_str = [NSString stringWithUTF8StdStringFallback:item.summary];
    if( item.is_redo ) {
        NSString *const redo_tag = NSLocalizedString(@"[Redo]", "Prefix tag for redoable items in Undo History");
        title_str = [NSString stringWithFormat:@"%@ %@", redo_tag, title_str];
    }
    cell.textField.stringValue = title_str;
    cell.textField.font = is_next_undo ? [NSFont systemFontOfSize:NSFont.systemFontSize weight:NSFontWeightSemibold]
                                       : [NSFont systemFontOfSize:NSFont.systemFontSize weight:NSFontWeightRegular];
    cell.textField.textColor = item.is_redo ? NSColor.secondaryLabelColor : NSColor.labelColor;

    if( NSTextField *const time_lbl = [cell viewWithTag:3] )
        time_lbl.stringValue = FormatTimestamp(item.timestamp);

    return cell;
}

@end
