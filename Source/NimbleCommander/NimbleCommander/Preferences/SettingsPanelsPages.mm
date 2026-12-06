// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "SettingsPanelsPages.h"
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

constexpr CGFloat g_PageWidth = 680.;
constexpr CGFloat g_PageMargin = 20.;
constexpr CGFloat g_ContentWidth = g_PageWidth - (2. * g_PageMargin);
constexpr CGFloat g_CardInset = 12.;
constexpr CGFloat g_CardRowHeight = 36.;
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

NSTextField *Label(NSString *_text)
{
    NSTextField *const label = [NSTextField labelWithString:_text];
    label.translatesAutoresizingMaskIntoConstraints = false;
    return label;
}

NSTextField *Heading(NSString *_text)
{
    NSTextField *const label = Label(_text);
    label.font = [NSFont boldSystemFontOfSize:NSFont.systemFontSize];
    return label;
}

NSTextField *Caption(NSString *_text)
{
    NSTextField *const label = [NSTextField wrappingLabelWithString:_text];
    label.translatesAutoresizingMaskIntoConstraints = false;
    label.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
    label.textColor = NSColor.secondaryLabelColor;
    label.selectable = false;
    return label;
}

NSBox *Separator()
{
    NSBox *const line = [[NSBox alloc] initWithFrame:NSZeroRect];
    line.boxType = NSBoxSeparator;
    line.translatesAutoresizingMaskIntoConstraints = false;
    return line;
}

// Takes a view from its xib layout: its constraints to the old neighbours go with the old superview,
// its own size constraints are dropped, the new layout sets them.
void Detach(NSView *_view)
{
    [_view removeFromSuperview];
    NSMutableArray<NSLayoutConstraint *> *const own = [NSMutableArray array];
    for( NSLayoutConstraint *constraint in _view.constraints )
        if( constraint.firstItem == _view && constraint.secondItem == nil &&
            (constraint.firstAttribute == NSLayoutAttributeWidth ||
             constraint.firstAttribute == NSLayoutAttributeHeight) )
            [own addObject:constraint];
    [NSLayoutConstraint deactivateConstraints:own];
    _view.translatesAutoresizingMaskIntoConstraints = false;
}

} // namespace

// A rounded, lightly filled group of settings rows, as in System Settings.
@interface NCSettingsCard : NSView
@end

@implementation NCSettingsCard

- (instancetype)initWithFrame:(NSRect)_frame
{
    self = [super initWithFrame:_frame];
    if( self ) {
        self.wantsLayer = true;
        self.layer.cornerRadius = 10.;
        self.layer.masksToBounds = true;
        self.layer.borderWidth = 1.;
        self.translatesAutoresizingMaskIntoConstraints = false;
    }
    return self;
}

- (BOOL)wantsUpdateLayer
{
    return true;
}

- (void)updateLayer
{
    [self.effectiveAppearance performAsCurrentDrawingAppearance:^{
      const bool dark = [self.effectiveAppearance
                            bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]] ==
                        NSAppearanceNameDarkAqua;
      self.layer.backgroundColor = [NSColor colorWithWhite:dark ? 1. : 0. alpha:dark ? 0.05 : 0.03].CGColor;
      self.layer.borderColor = NSColor.separatorColor.CGColor;
    }];
}

@end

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
    NSStackView *const stack = [NSStackView stackViewWithViews:@[]];
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.alignment = NSLayoutAttributeLeading;
    stack.spacing = 6.;
    stack.translatesAutoresizingMaskIntoConstraints = false;

    // The slots.
    NSTextField *const list_heading =
        Heading(NSLocalizedStringFromTable(@"View Modes", @"Preferences", "Layouts settings: the list of slots"));
    NSTextField *const list_caption = Caption(NSLocalizedStringFromTable(
        @"The ten slots of View → View Mode", @"Preferences", "Layouts settings: what the list of slots is"));
    NSStackView *const list_title = [NSStackView stackViewWithViews:@[list_heading, list_caption]];
    list_title.spacing = 6.;
    list_title.alignment = NSLayoutAttributeFirstBaseline;
    [stack addArrangedSubview:list_title];

    NSTableView *const table = m_Parts.layouts;
    NSScrollView *const scroll = table.enclosingScrollView;
    Detach(scroll);
    [self setUpSlotsTable:table];
    scroll.drawsBackground = false;
    scroll.borderType = NSNoBorder;
    scroll.hasHorizontalScroller = false;
    NCSettingsCard *const list_card = [[NCSettingsCard alloc] initWithFrame:NSZeroRect];
    [list_card addSubview:scroll];
    const CGFloat list_height = g_SlotRowHeight * static_cast<CGFloat>(std::max<NSInteger>(table.numberOfRows, 1));
    [NSLayoutConstraint activateConstraints:@[
        [list_card.widthAnchor constraintEqualToConstant:g_ContentWidth],
        [scroll.topAnchor constraintEqualToAnchor:list_card.topAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:list_card.bottomAnchor],
        [scroll.leadingAnchor constraintEqualToAnchor:list_card.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:list_card.trailingAnchor],
        [scroll.heightAnchor constraintEqualToConstant:list_height],
    ]];
    [stack addArrangedSubview:list_card];
    NSTextField *const list_note = Caption(NSLocalizedStringFromTable(
        @"Choose a slot to change it. Slots that are not Off are listed in View → View Mode with their shortcut; "
        @"change the shortcuts in Hotkeys.",
        @"Preferences",
        "Layouts settings: note below the list of slots"));
    [stack addArrangedSubview:list_note];
    [list_note.widthAnchor constraintEqualToConstant:g_ContentWidth].active = true;
    [stack setCustomSpacing:16. afterView:list_note];

    // The selected slot.
    m_SlotHeading = Heading(@"");
    [stack addArrangedSubview:m_SlotHeading];

    NSTextField *const title_field = m_Parts.layoutTitle;
    Detach(title_field);
    NSSegmentedControl *const type_control = m_Parts.layoutType;
    Detach(type_control);
    NSTabView *const details = m_Parts.layoutDetails;
    Detach(details);

    NCSettingsCard *const slot_card = [[NCSettingsCard alloc] initWithFrame:NSZeroRect];
    NSTextField *const title_label =
        Label(NSLocalizedStringFromTable(@"Title", @"Preferences", "Layouts settings: the slot's name"));
    NSTextField *const type_label =
        Label(NSLocalizedStringFromTable(@"Layout type", @"Preferences", "Layouts settings: the slot's type"));
    // Also what Settings search matches: it leaves out the segments' labels.
    type_label.toolTip = [@[
        TypeName(PanelViewLayout::Type::Brief),
        TypeName(PanelViewLayout::Type::List),
        TypeName(PanelViewLayout::Type::Gallery),
        TypeName(PanelViewLayout::Type::FolderColumns),
        TypeName(PanelViewLayout::Type::Disabled)
    ] componentsJoinedByString:@", "];
    NSBox *const line1 = Separator();
    NSBox *const line2 = Separator();
    m_TypeNote = Caption(@"");
    m_DetailsHeight = [details.heightAnchor constraintEqualToConstant:g_DetailsHeight];
    for( NSView *view in @[title_label, title_field, line1, type_label, type_control, line2, details, m_TypeNote] )
        [slot_card addSubview:view];
    [NSLayoutConstraint activateConstraints:@[
        [slot_card.widthAnchor constraintEqualToConstant:g_ContentWidth],

        [title_field.topAnchor constraintEqualToAnchor:slot_card.topAnchor constant:(g_CardRowHeight - 22.) / 2.],
        [title_field.trailingAnchor constraintEqualToAnchor:slot_card.trailingAnchor constant:-g_CardInset],
        [title_field.widthAnchor constraintEqualToConstant:220.],
        [title_label.leadingAnchor constraintEqualToAnchor:slot_card.leadingAnchor constant:g_CardInset],
        [title_label.firstBaselineAnchor constraintEqualToAnchor:title_field.firstBaselineAnchor],

        [line1.topAnchor constraintEqualToAnchor:slot_card.topAnchor constant:g_CardRowHeight],
        [line1.leadingAnchor constraintEqualToAnchor:slot_card.leadingAnchor constant:g_CardInset],
        [line1.trailingAnchor constraintEqualToAnchor:slot_card.trailingAnchor constant:-g_CardInset],

        [type_control.centerYAnchor constraintEqualToAnchor:line1.bottomAnchor constant:g_CardRowHeight / 2.],
        [type_control.trailingAnchor constraintEqualToAnchor:slot_card.trailingAnchor constant:-g_CardInset],
        [type_label.leadingAnchor constraintEqualToAnchor:slot_card.leadingAnchor constant:g_CardInset],
        [type_label.centerYAnchor constraintEqualToAnchor:type_control.centerYAnchor],

        [line2.topAnchor constraintEqualToAnchor:line1.bottomAnchor constant:g_CardRowHeight],
        [line2.leadingAnchor constraintEqualToAnchor:slot_card.leadingAnchor constant:g_CardInset],
        [line2.trailingAnchor constraintEqualToAnchor:slot_card.trailingAnchor constant:-g_CardInset],

        [details.topAnchor constraintEqualToAnchor:line2.bottomAnchor constant:4.],
        [details.leadingAnchor constraintEqualToAnchor:slot_card.leadingAnchor constant:g_CardInset],
        [details.trailingAnchor constraintEqualToAnchor:slot_card.trailingAnchor constant:-g_CardInset],
        m_DetailsHeight,
        [details.bottomAnchor constraintEqualToAnchor:slot_card.bottomAnchor constant:-4.],

        [m_TypeNote.topAnchor constraintEqualToAnchor:line2.bottomAnchor constant:12.],
        [m_TypeNote.leadingAnchor constraintEqualToAnchor:slot_card.leadingAnchor constant:g_CardInset],
        [m_TypeNote.trailingAnchor constraintEqualToAnchor:slot_card.trailingAnchor constant:-g_CardInset],
    ]];
    [stack addArrangedSubview:slot_card];

    NSView *const root = [[NSView alloc] initWithFrame:NSMakeRect(0., 0., g_PageWidth, 100.)];
    [root addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:root.topAnchor constant:12.],
        [stack.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:g_PageMargin],
        [stack.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-g_PageMargin],
    ]];
    // The Settings window shows a page at its frame's size: the size with the tallest options. The
    // slot card shrinks for a type without options.
    const NSSize fitting = stack.fittingSize;
    [root setFrameSize:NSMakeSize(g_PageWidth, std::ceil(fitting.height) + 12. + 16.)];
    return root;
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
    name.width = g_ContentWidth - shortcut.width - type.width;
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
             views[0]),
        [[NCLayoutsSettingsPage alloc] initWithParts:_parts pane:_pane],
        page(@"PanelsPresentation",
             NSLocalizedStringFromTable(@"Presentation", @"Preferences", "Settings page title"),
             views[2]),
        page(@"PanelsQuickSearch",
             NSLocalizedStringFromTable(@"Quick Search", @"Preferences", "Settings page title"),
             views[3]),
        page(@"PanelsTags", NSLocalizedStringFromTable(@"Tags", @"Preferences", "Settings page title"), views[4]),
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
