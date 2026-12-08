// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "SettingsPanelsPages.h"
#include "SettingsModernPanes.h"
#include "SettingsModernUI.h"
#include <Base/dispatch_cpp.h>
#include <NimbleCommander/Bootstrap/AppDelegate.h>
#include <NimbleCommander/States/FilePanels/PanelViewLayoutSupport.h>
#include <Utility/ActionsShortcutsManager.h>
#include <Utility/StringExtras.h>
#include <fmt/format.h>
#include <algorithm>
#include <cmath>

using nc::panel::PanelViewLayout;
using nc::panel::PanelViewLayoutsStorage;

namespace {

constexpr CGFloat g_PageWidth = 620.;
constexpr CGFloat g_CardInset = 14.;
constexpr CGFloat g_SlotRowHeight = 26.;
constexpr CGFloat g_DetailsHeight = 287.;  // the tallest layout type's options, List
constexpr CGFloat g_NoOptionsHeight = 36.; // room for the note on Columns and Off
constexpr int g_SlotsWithShortcuts = 10;   // menu.view.toggle_layout_1 ... _10

NSString *SlotShortcut(NSInteger _row)
{
    if( _row < 0 || _row >= g_SlotsWithShortcuts )
        return @"";
    const auto action = fmt::format("menu.view.toggle_layout_{}", _row + 1);
    const auto shortcuts = NCAppDelegate.me.actionsShortcutsManager.ShortcutsFromAction(action);
    if( !shortcuts )
        return @"";
    for( const auto &shortcut : *shortcuts )
        if( shortcut )
            return shortcut.PrettyString();
    return @"";
}

NSString *TypeName(PanelViewLayout::Type _type)
{
    switch( _type ) {
        case PanelViewLayout::Type::Brief:
            return NSLocalizedStringFromTable(@"Short", @"Preferences", "Layout type: names in a few columns");
        case PanelViewLayout::Type::List:
            return NSLocalizedStringFromTable(@"List", @"Preferences", "Layout type: a list with columns");
        case PanelViewLayout::Type::Gallery:
            return NSLocalizedStringFromTable(@"Gallery", @"Preferences", "Layout type: thumbnails");
        case PanelViewLayout::Type::FolderColumns:
            return NSLocalizedStringFromTable(@"Columns", @"Preferences", "Layout type: folders side by side");
        case PanelViewLayout::Type::Disabled:
            return NSLocalizedStringFromTable(@"Off", @"Preferences", "Layout type: the slot is not used");
    }
    return @"";
}

} // namespace

@interface NCSettingsPage : NSViewController <PreferencesViewControllerProtocol>
- (instancetype)initWithIdentifier:(NSString *)_identifier
                             label:(NSString *)_label
                              view:(nullable NSView *)_view
                              pane:(NSViewController *)_pane;
@end

@implementation NCSettingsPage {
    NSString *m_Identifier;
    NSString *m_Label;
    NSView *m_PageView;
    NSViewController *m_Pane;
}

- (instancetype)initWithIdentifier:(NSString *)_identifier
                             label:(NSString *)_label
                              view:(NSView *)_view
                              pane:(NSViewController *)_pane
{
    self = [super initWithNibName:nil bundle:nil];
    if( self ) {
        m_Identifier = _identifier;
        m_Label = _label;
        m_PageView = _view;
        m_Pane = _pane;
    }
    return self;
}

- (void)loadView
{
    assert(m_PageView != nil);
    self.view = m_PageView;
}

- (NSString *)identifier
{
    return m_Identifier;
}

- (NSImage *)toolbarItemImage
{
    return [NSImage imageNamed:@"preferences.toolbar.panels"];
}

- (NSString *)toolbarItemLabel
{
    return m_Label;
}

@end

// The Layouts page: the slots in one card, the selected slot's settings in the next.
@interface NCLayoutsSettingsPage : NCSettingsPage
- (instancetype)initWithParts:(const NCPanelsSettingsParts &)_parts pane:(NSViewController *)_pane;
@end

@implementation NCLayoutsSettingsPage {
    NCPanelsSettingsParts m_Parts;
    NSTextField *m_SlotHeading;
    NSTextField *m_TypeNote;
    NSLayoutConstraint *m_DetailsHeight;
    PanelViewLayoutsStorage::ObservationTicket m_Ticket;
}

- (instancetype)initWithParts:(const NCPanelsSettingsParts &)_parts pane:(NSViewController *)_pane
{
    self = [super initWithIdentifier:@"PanelsLayouts"
                               label:NSLocalizedStringFromTable(@"Layouts", @"Preferences", "Settings page title")
                                view:nil
                                pane:_pane];
    if( self ) {
        m_Parts = _parts;
        __weak NCLayoutsSettingsPage *const weak_self = self;
        m_Ticket = NCAppDelegate.me.panelLayouts->ObserveChanges(
            [weak_self] { dispatch_or_run_in_main_queue([weak_self] { [weak_self layoutsDidChange]; }); });
        [NSNotificationCenter.defaultCenter addObserver:self
                                               selector:@selector(slotSelectionDidChange:)
                                                   name:NSTableViewSelectionDidChangeNotification
                                                 object:m_Parts.layouts];
        // The pane fills in the slot's settings for the selection.
        if( m_Parts.layouts.numberOfRows > 0 )
            [m_Parts.layouts selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:false];
    }
    return self;
}

- (void)loadView
{
    self.view = [self buildView];
    [self updateSlotDetails];
}

- (void)dealloc
{
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (NSView *)buildView
{
    NCSettingsFormView *const form = [[NCSettingsFormView alloc] initWithInitialWidth:g_PageWidth];

    NSTableView *const table = m_Parts.layouts;
    NSScrollView *const scroll = table.enclosingScrollView;
    NCSettingsDetach(scroll);
    [self setUpSlotsTable:table];
    scroll.drawsBackground = false;
    scroll.borderType = NSNoBorder;
    scroll.hasHorizontalScroller = false;
    const CGFloat list_height = g_SlotRowHeight * static_cast<CGFloat>(std::max<NSInteger>(table.numberOfRows, 1));
    [scroll.heightAnchor constraintEqualToConstant:list_height].active = true;

    NCSettingsCard *const list_card = [[NCSettingsCard alloc] initWithFrame:NSZeroRect];
    [list_card addRow:scroll];
    [form addSectionWithTitle:NSLocalizedStringFromTable(
                                  @"View Modes", @"Preferences", "Layouts settings: the list of slots")
                         card:list_card
                       footer:NSLocalizedStringFromTable(
                                  @"Choose a slot to change it. Slots that are not Off are listed in View → View "
                                  @"Mode with their shortcut; change the shortcuts in Hotkeys.",
                                  @"Preferences",
                                  "Layouts settings: note below the list of slots")];

    // The selected slot.
    m_SlotHeading = [NCSettingsSectionHeader headerWithTitle:@""];
    [form addFullWidthView:m_SlotHeading topSpacing:16.];

    NSTextField *const title_field = m_Parts.layoutTitle;
    NCSettingsDetach(title_field);
    [title_field.widthAnchor constraintEqualToConstant:220.].active = true;
    NSSegmentedControl *const type_control = m_Parts.layoutType;
    NCSettingsDetach(type_control);
    NSTabView *const details = m_Parts.layoutDetails;
    NCSettingsDetach(details);

    NCSettingsCard *const slot_card = [[NCSettingsCard alloc] initWithFrame:NSZeroRect];
    [slot_card addRow:[NCSettingsRow rowWithTitle:NSLocalizedStringFromTable(
                                                      @"Title", @"Preferences", "Layouts settings: the slot's name")
                                         subtitle:nil
                                     trailingView:title_field]];

    NCSettingsRow *const type_row = [NCSettingsRow
        rowWithTitle:NSLocalizedStringFromTable(@"Layout type", @"Preferences", "Layouts settings: the slot's type")
            subtitle:nil
        trailingView:type_control];
    // Also what Settings search matches: it leaves out the segments' labels.
    type_row.titleLabel.toolTip = [@[
        TypeName(PanelViewLayout::Type::Brief),
        TypeName(PanelViewLayout::Type::List),
        TypeName(PanelViewLayout::Type::Gallery),
        TypeName(PanelViewLayout::Type::FolderColumns),
        TypeName(PanelViewLayout::Type::Disabled)
    ] componentsJoinedByString:@", "];
    [slot_card addRow:type_row];

    NSView *const details_wrap = [[NSView alloc] initWithFrame:NSZeroRect];
    details_wrap.translatesAutoresizingMaskIntoConstraints = false;
    m_TypeNote = [NCSettingsCaptionLabel captionWithText:@""];
    m_DetailsHeight = [details.heightAnchor constraintEqualToConstant:g_DetailsHeight];
    [details_wrap addSubview:details];
    [details_wrap addSubview:m_TypeNote];
    [NSLayoutConstraint activateConstraints:@[
        [details.topAnchor constraintEqualToAnchor:details_wrap.topAnchor constant:4.],
        [details.leadingAnchor constraintEqualToAnchor:details_wrap.leadingAnchor constant:g_CardInset],
        [details.trailingAnchor constraintEqualToAnchor:details_wrap.trailingAnchor constant:-g_CardInset],
        m_DetailsHeight,
        [details.bottomAnchor constraintEqualToAnchor:details_wrap.bottomAnchor constant:-4.],

        [m_TypeNote.topAnchor constraintEqualToAnchor:details_wrap.topAnchor constant:10.],
        [m_TypeNote.leadingAnchor constraintEqualToAnchor:details_wrap.leadingAnchor constant:g_CardInset],
        [m_TypeNote.trailingAnchor constraintEqualToAnchor:details_wrap.trailingAnchor constant:-g_CardInset],
        [m_TypeNote.bottomAnchor constraintLessThanOrEqualToAnchor:details_wrap.bottomAnchor constant:-10.],
    ]];
    [slot_card addRow:details_wrap];
    [form addFullWidthView:slot_card topSpacing:6.];

    [form settingsLayoutForWidth:g_PageWidth minimumHeight:0.];
    return form;
}

- (void)setUpSlotsTable:(NSTableView *)_table
{
    _table.headerView = nil;
    _table.style = NSTableViewStylePlain;
    _table.rowSizeStyle = NSTableViewRowSizeStyleCustom;
    _table.rowHeight = g_SlotRowHeight;
    _table.intercellSpacing = NSMakeSize(0., 0.);
    _table.backgroundColor = NSColor.clearColor;
    _table.gridStyleMask = NSTableViewSolidHorizontalGridLineMask;
    _table.gridColor = NSColor.separatorColor;
    _table.allowsEmptySelection = false;
    _table.columnAutoresizingStyle = NSTableViewUniformColumnAutoresizingStyle;

    NSTableColumn *const name = [_table tableColumnWithIdentifier:@"name"];
    NSTableColumn *const shortcut = [[NSTableColumn alloc] initWithIdentifier:@"shortcut"];
    NSTableColumn *const type = [[NSTableColumn alloc] initWithIdentifier:@"type"];
    shortcut.width = 52.;
    type.width = 110.;
    for( NSTableColumn *column in @[shortcut, type] ) {
        column.resizingMask = NSTableColumnNoResizing;
        column.editable = false;
    }
    name.resizingMask = NSTableColumnAutoresizingMask;
    name.width = (g_PageWidth - 40.) - shortcut.width - type.width;
    [_table addTableColumn:shortcut];
    [_table moveColumn:[_table columnWithIdentifier:@"shortcut"] toColumn:0];
    [_table addTableColumn:type];
}

- (void)viewWillAppear
{
    [super viewWillAppear];
    [self reloadSlots]; // the shortcuts may have changed in Hotkeys
}

- (void)layoutsDidChange
{
    [self reloadSlots];
    [self updateSlotDetails];
}

- (void)reloadSlots
{
    NSTableView *const table = m_Parts.layouts;
    [table reloadDataForRowIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, table.numberOfRows)]
                     columnIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, table.numberOfColumns)]];
}

- (void)slotSelectionDidChange:(NSNotification *) [[maybe_unused]] _notification
{
    [self updateSlotDetails];
}

- (void)updateSlotDetails
{
    const NSInteger row = m_Parts.layouts.selectedRow;
    const auto layout = NCAppDelegate.me.panelLayouts->GetLayout(static_cast<int>(row));
    if( !layout ) {
        m_SlotHeading.stringValue = @"";
        m_TypeNote.hidden = true;
        return;
    }
    NSString *const name = layout->name.empty() ? @"" : [NSString stringWithUTF8StdString:layout->name];
    NSString *const shortcut = SlotShortcut(row);
    m_SlotHeading.stringValue = shortcut.length ? [NSString stringWithFormat:@"%@ (%@)", name, shortcut] : name;

    const auto type = layout->type();
    const bool has_options = type != PanelViewLayout::Type::FolderColumns && type != PanelViewLayout::Type::Disabled;
    m_Parts.layoutDetails.hidden = !has_options;
    m_DetailsHeight.constant = has_options ? g_DetailsHeight : g_NoOptionsHeight;
    switch( type ) {
        case PanelViewLayout::Type::FolderColumns:
            m_TypeNote.stringValue =
                NSLocalizedStringFromTable(@"Columns shows the enclosing folders on the left and the selected folder's "
                                           @"contents on the right. It has no options of its own yet.",
                                           @"Preferences",
                                           "Layouts settings: note for a Columns slot");
            m_TypeNote.hidden = false;
            break;
        case PanelViewLayout::Type::Disabled:
            m_TypeNote.stringValue = NSLocalizedStringFromTable(
                @"This slot is off and not listed in View → View Mode. Choose a layout type to use it.",
                @"Preferences",
                "Layouts settings: note for a slot that is off");
            m_TypeNote.hidden = false;
            break;
        default:
            m_TypeNote.hidden = true;
            break;
    }
    if( [self.view isKindOfClass:NCSettingsFormView.class] ) {
        auto *const form = static_cast<NCSettingsFormView *>(self.view);
        const CGFloat width = form.frame.size.width > 0. ? form.frame.size.width : g_PageWidth;
        if( !has_options ) {
            const CGFloat note_width = std::max<CGFloat>(240., width - 40. - (g_CardInset * 2.));
            m_TypeNote.preferredMaxLayoutWidth = note_width;
            m_DetailsHeight.constant =
                std::max<CGFloat>(g_NoOptionsHeight, std::ceil(m_TypeNote.fittingSize.height) + 20.);
        }
        [form settingsLayoutForWidth:width minimumHeight:0.];
    }
}

@end

NSArray<NCSettingsPane *> *NCMakePanelsSettingsPages(NSViewController *_pane, const NCPanelsSettingsParts &_parts)
{
    NSArray<NSTabViewItem *> *const items = [_parts.sections.tabViewItems copy];
    assert(items.count == 5);
    NSMutableArray<NSView *> *const views = [NSMutableArray array];
    for( NSTabViewItem *item in items ) {
        [views addObject:item.view];
        [_parts.sections removeTabViewItem:item];
    }
    for( NSView *view in views )
        [view removeFromSuperview];

    const auto page = [&](NSString *_identifier, NSString *_label, NSView *_view) {
        return [[NCSettingsPage alloc] initWithIdentifier:_identifier label:_label view:_view pane:_pane];
    };
    return @[
        page(@"PanelsBehaviour",
             NSLocalizedStringFromTable(@"Behaviour", @"Preferences", "Settings page title"),
             NCModernizePanelsBehaviourPaneView(views[0])),
        [[NCLayoutsSettingsPage alloc] initWithParts:_parts pane:_pane],
        page(@"PanelsPresentation",
             NSLocalizedStringFromTable(@"Presentation", @"Preferences", "Settings page title"),
             NCModernizePanelsPresentationPaneView(views[2])),
        page(@"PanelsQuickSearch",
             NSLocalizedStringFromTable(@"Quick Search", @"Preferences", "Settings page title"),
             NCModernizePanelsQuickSearchPaneView(views[3])),
        page(@"PanelsTags",
             NSLocalizedStringFromTable(@"Tags", @"Preferences", "Settings page title"),
             NCModernizePanelsTagsPaneView(views[4])),
    ];
}

NSView *NCLayoutSlotCellView(NSTableColumn *_column, NSInteger _row, const PanelViewLayout *_layout)
{
    if( _layout == nullptr )
        return nil;
    NSTextField *const label = [NSTextField labelWithString:@""];
    label.translatesAutoresizingMaskIntoConstraints = false;
    label.lineBreakMode = NSLineBreakByTruncatingTail;
    NSString *const column = _column.identifier;
    if( [column isEqualToString:@"shortcut"] ) {
        label.stringValue = SlotShortcut(_row);
        label.alignment = NSTextAlignmentRight;
        label.textColor = NSColor.secondaryLabelColor;
        label.font = [NSFont monospacedDigitSystemFontOfSize:NSFont.systemFontSize weight:NSFontWeightRegular];
    }
    else if( [column isEqualToString:@"type"] ) {
        label.stringValue = TypeName(_layout->type());
        label.alignment = NSTextAlignmentRight;
        label.textColor = NSColor.secondaryLabelColor;
    }
    else {
        label.stringValue =
            _layout->name.empty()
                ? [NSString stringWithFormat:NSLocalizedStringFromTable(
                                                 @"Layout #%ld", @"Preferences", "Fallback name for an unnamed layout"),
                                             _row]
                : [NSString stringWithUTF8StdString:_layout->name];
        label.textColor = _layout->is_disabled() ? NSColor.secondaryLabelColor : NSColor.labelColor;
    }
    NSTableCellView *const cell = [[NSTableCellView alloc] initWithFrame:NSZeroRect];
    [cell addSubview:label];
    cell.textField = label;
    [NSLayoutConstraint activateConstraints:@[
        [label.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:10.],
        [label.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor constant:-10.],
        [label.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
    ]];
    return cell;
}
