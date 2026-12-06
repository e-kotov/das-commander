// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "PreferencesWindowViewerModesTab.h"
#include "../Bootstrap/Config.h"
#include <Config/Config.h>
#include <Viewer/FileTypeMode.h>
#include <Viewer/PreviewTiming.h>
#include <Viewer/Localizable.h>
#include <Utility/StringExtras.h>
#include <utility>
#include <variant>
#include <vector>

using nc::viewer::AutomaticFileTypeMode;
using nc::viewer::ExtensionMode;
using nc::viewer::FileTypeGroup;
using nc::viewer::ViewMode;

namespace {

// One table row: a section heading, a file type group, an extension rule, or the note that there
// are no extension rules yet.
struct Heading {
    NSString *title;
};
struct EmptyNote {};
using Row = std::variant<Heading, FileTypeGroup, ExtensionMode, EmptyNote>;

NSString *GroupTitle(FileTypeGroup _group)
{
    switch( _group ) {
        case FileTypeGroup::Text:
            return NSLocalizedString(@"Plain text and source code", "Viewer file type group");
        case FileTypeGroup::PDFAndImage:
            return NSLocalizedString(@"PDFs and images", "Viewer file type group");
        case FileTypeGroup::DocumentAndMedia:
            return NSLocalizedString(@"Documents and media", "Viewer file type group");
        case FileTypeGroup::Other:
            return NSLocalizedString(@"Everything else", "Viewer file type group");
    }
    return @"";
}

NSString *GroupExamples(FileTypeGroup _group)
{
    switch( _group ) {
        case FileTypeGroup::Text:
            return @"txt, md, csv, json, py, cpp…";
        case FileTypeGroup::PDFAndImage:
            return @"pdf, png, jpg, heic…";
        case FileTypeGroup::DocumentAndMedia:
            return @"docx, xlsx, pptx, pages, mp3, mp4…";
        case FileTypeGroup::Other:
            return NSLocalizedString(@"unknown and binary files", "Viewer file type group examples");
    }
    return @"";
}

NSString *ExtensionTitle(const std::string &_key)
{
    if( _key.starts_with('@') )
        return [NSString stringWithFormat:NSLocalizedString(@"Files named %@", "Viewer extension rule for a file name"),
                                          [NSString stringWithUTF8StdString:_key.substr(1)]];
    return [NSString stringWithFormat:@".%@", [NSString stringWithUTF8StdString:_key]];
}

NSPopUpButton *MakeModePopUp(bool _with_automatic, NSString *_automatic_title = nil)
{
    NSPopUpButton *const popup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:false];
    if( _with_automatic ) {
        [popup addItemWithTitle:_automatic_title ?: NSLocalizedString(@"Automatic", "Viewer file type mode")];
        popup.lastItem.tag = AutomaticFileTypeMode;
    }
    [popup addItemWithTitle:nc::viewer::localizable::FooterModeTextTitle()];
    popup.lastItem.tag = std::to_underlying(ViewMode::Text);
    [popup addItemWithTitle:nc::viewer::localizable::FooterModeHexTitle()];
    popup.lastItem.tag = std::to_underlying(ViewMode::Hex);
    [popup addItemWithTitle:nc::viewer::localizable::FooterModePreviewTitle()];
    popup.lastItem.tag = std::to_underlying(ViewMode::Preview);
    return popup;
}

NSTextField *SecondaryLabel(NSString *_text)
{
    NSTextField *const label = [NSTextField wrappingLabelWithString:_text];
    label.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
    label.textColor = NSColor.secondaryLabelColor;
    return label;
}

// Table cells: the label is centred vertically, in line with the mode pop-up of the row.
NSView *Cell(NSView *_content, CGFloat _leading = 2)
{
    NSTableCellView *const cell = [[NSTableCellView alloc] initWithFrame:NSZeroRect];
    _content.translatesAutoresizingMaskIntoConstraints = false;
    [cell addSubview:_content];
    [NSLayoutConstraint activateConstraints:@[
        [_content.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:_leading],
        [_content.trailingAnchor constraintLessThanOrEqualToAnchor:cell.trailingAnchor constant:-2],
        [_content.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
    ]];
    return cell;
}

} // namespace

@implementation PreferencesWindowViewerModesTab {
    std::vector<Row> m_Rows;
    std::vector<nc::config::Token> m_Observations;
    NSPopUpButton *m_ForcePopUp;
    NSTextField *m_ForceNote;
    NSButton *m_Remember;
    NSButton *m_PrepareOffice;
    NSTableView *m_Table;
    NSTextField *m_NewExtension;
    NSPopUpButton *m_NewExtensionMode;
    NSButton *m_Remove;
}

- (instancetype)init
{
    return [super initWithNibName:nil bundle:nil];
}

- (NSString *)identifier
{
    return NSStringFromClass(self.class);
}

- (NSImage *)toolbarItemImage
{
    return [NSImage imageWithSystemSymbolName:@"doc.viewfinder" accessibilityDescription:nil];
}

- (NSString *)toolbarItemLabel
{
    return NSLocalizedString(@"Viewer Modes", "Settings pane title");
}

- (void)loadView
{
    NSView *const view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 640, 470)];

    NSTextField *const force_label =
        [NSTextField labelWithString:NSLocalizedString(@"Open files as:", "Viewer Modes setting")];
    m_ForcePopUp = MakeModePopUp(true, NSLocalizedString(@"Set by file type", "Viewer forced mode is off"));
    m_ForcePopUp.target = self;
    m_ForcePopUp.action = @selector(forceModeChanged:);
    m_ForceNote = SecondaryLabel(NSLocalizedString(@"Every file opens in this mode. The table below is ignored "
                                                   @"until you choose Set by file type again.",
                                                   "Viewer Modes note while a mode is forced"));

    m_Remember = [NSButton checkboxWithTitle:NSLocalizedString(@"When I switch mode in the Viewer, use it for all "
                                                               @"files with that extension",
                                                               "Viewer Modes setting")
                                      target:self
                                      action:@selector(rememberChanged:)];
    m_PrepareOffice =
        [NSButton checkboxWithTitle:NSLocalizedString(@"Prepare Word, Excel and PowerPoint previews in the background",
                                                      "Viewer Modes setting")
                             target:self
                             action:@selector(prepareOfficeChanged:)];
    m_PrepareOffice.toolTip =
        NSLocalizedString(@"When the cursor rests on an Office file set to Preview, Quick Look is started with a "
                          @"small file of Das Commander's own, so the first Office preview appears sooner. Your "
                          @"files are not read.",
                          "Viewer Modes setting tooltip");

    m_Table = [[NSTableView alloc] initWithFrame:NSZeroRect];
    m_Table.style = NSTableViewStyleFullWidth;
    m_Table.usesAlternatingRowBackgroundColors = true;
    m_Table.rowHeight = 26;
    m_Table.allowsEmptySelection = true;
    m_Table.allowsColumnReordering = false;
    NSTableColumn *const type_column = [[NSTableColumn alloc] initWithIdentifier:@"type"];
    type_column.title = NSLocalizedString(@"File type", "Viewer Modes table column");
    type_column.width = 400;
    type_column.resizingMask = NSTableColumnAutoresizingMask;
    NSTableColumn *const mode_column = [[NSTableColumn alloc] initWithIdentifier:@"mode"];
    mode_column.title = NSLocalizedString(@"Opens as", "Viewer Modes table column");
    mode_column.width = 160;
    mode_column.resizingMask = NSTableColumnNoResizing;
    [m_Table addTableColumn:type_column];
    [m_Table addTableColumn:mode_column];
    m_Table.columnAutoresizingStyle = NSTableViewFirstColumnOnlyAutoresizingStyle;
    m_Table.dataSource = self;
    m_Table.delegate = self;
    NSScrollView *const scroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    scroll.documentView = m_Table;
    scroll.hasVerticalScroller = true;
    scroll.borderType = NSBezelBorder;

    m_NewExtension = [NSTextField textFieldWithString:@""];
    m_NewExtension.placeholderString = NSLocalizedString(@"Extension, e.g. csv", "Viewer Modes new rule field");
    m_NewExtension.target = self;
    m_NewExtension.action = @selector(addExtension:);
    m_NewExtensionMode = MakeModePopUp(false);
    [m_NewExtensionMode selectItemWithTag:std::to_underlying(ViewMode::Text)];
    NSButton *const add = [NSButton buttonWithTitle:NSLocalizedString(@"Add Rule", "Viewer Modes button")
                                             target:self
                                             action:@selector(addExtension:)];
    m_Remove = [NSButton buttonWithTitle:NSLocalizedString(@"Remove Rule", "Viewer Modes button")
                                  target:self
                                  action:@selector(removeExtension:)];
    NSButton *const defaults = [NSButton buttonWithTitle:NSLocalizedString(@"Defaults", "Viewer Modes button")
                                                  target:self
                                                  action:@selector(resetToDefaults:)];
    NSTextField *const opens_as = [NSTextField labelWithString:NSLocalizedString(@"opens as", "Viewer Modes")];
    NSTextField *const help = SecondaryLabel(
        NSLocalizedString(@"An extension rule wins over its file type. Automatic shows text files as Text "
                          @"and other files as Hex, or the mode last used for that file.",
                          "Viewer Modes help"));

    for( NSView *const subview : @[
             force_label,
             m_ForcePopUp,
             m_ForceNote,
             m_Remember,
             m_PrepareOffice,
             scroll,
             m_NewExtension,
             opens_as,
             m_NewExtensionMode,
             add,
             m_Remove,
             defaults,
             help
         ] ) {
        subview.translatesAutoresizingMaskIntoConstraints = false;
        [view addSubview:subview];
    }
    [NSLayoutConstraint activateConstraints:@[
        [force_label.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:20],
        [force_label.firstBaselineAnchor constraintEqualToAnchor:m_ForcePopUp.firstBaselineAnchor],
        [m_ForcePopUp.topAnchor constraintEqualToAnchor:view.topAnchor constant:16],
        [m_ForcePopUp.leadingAnchor constraintEqualToAnchor:force_label.trailingAnchor constant:8],
        [m_ForceNote.topAnchor constraintEqualToAnchor:m_ForcePopUp.bottomAnchor constant:4],
        [m_ForceNote.leadingAnchor constraintEqualToAnchor:m_ForcePopUp.leadingAnchor constant:3],
        [m_ForceNote.trailingAnchor constraintLessThanOrEqualToAnchor:view.trailingAnchor constant:-20],
        [m_Remember.topAnchor constraintEqualToAnchor:m_ForceNote.bottomAnchor constant:10],
        [m_Remember.leadingAnchor constraintEqualToAnchor:force_label.leadingAnchor],
        [m_PrepareOffice.topAnchor constraintEqualToAnchor:m_Remember.bottomAnchor constant:6],
        [m_PrepareOffice.leadingAnchor constraintEqualToAnchor:force_label.leadingAnchor],
        [scroll.topAnchor constraintEqualToAnchor:m_PrepareOffice.bottomAnchor constant:14],
        [scroll.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:20],
        [scroll.trailingAnchor constraintEqualToAnchor:view.trailingAnchor constant:-20],
        [m_NewExtension.topAnchor constraintEqualToAnchor:scroll.bottomAnchor constant:10],
        [m_NewExtension.leadingAnchor constraintEqualToAnchor:scroll.leadingAnchor],
        [m_NewExtension.widthAnchor constraintEqualToConstant:140],
        [opens_as.leadingAnchor constraintEqualToAnchor:m_NewExtension.trailingAnchor constant:8],
        [opens_as.firstBaselineAnchor constraintEqualToAnchor:m_NewExtension.firstBaselineAnchor],
        [m_NewExtensionMode.leadingAnchor constraintEqualToAnchor:opens_as.trailingAnchor constant:8],
        [m_NewExtensionMode.firstBaselineAnchor constraintEqualToAnchor:m_NewExtension.firstBaselineAnchor],
        [add.leadingAnchor constraintEqualToAnchor:m_NewExtensionMode.trailingAnchor constant:8],
        [add.firstBaselineAnchor constraintEqualToAnchor:m_NewExtension.firstBaselineAnchor],
        [m_Remove.leadingAnchor constraintEqualToAnchor:add.trailingAnchor constant:4],
        [m_Remove.firstBaselineAnchor constraintEqualToAnchor:m_NewExtension.firstBaselineAnchor],
        [defaults.trailingAnchor constraintEqualToAnchor:scroll.trailingAnchor],
        [defaults.firstBaselineAnchor constraintEqualToAnchor:m_NewExtension.firstBaselineAnchor],
        [help.topAnchor constraintEqualToAnchor:m_NewExtension.bottomAnchor constant:12],
        [help.leadingAnchor constraintEqualToAnchor:scroll.leadingAnchor],
        [help.trailingAnchor constraintEqualToAnchor:scroll.trailingAnchor],
        [help.bottomAnchor constraintEqualToAnchor:view.bottomAnchor constant:-16],
    ]];
    self.view = view;

    // Reflect changes made elsewhere, such as a mode remembered by the Viewer while Settings is open.
    __weak PreferencesWindowViewerModesTab *const weak_self = self;
    const auto reload = [weak_self] {
        dispatch_async(dispatch_get_main_queue(), ^{
          [weak_self reload];
        });
    };
    auto &config = GlobalConfig();
    m_Observations.push_back(config.Observe("viewer.rememberedTypeModes", reload));
    m_Observations.push_back(config.Observe(nc::viewer::ForcedViewerModeKey, reload));
    m_Observations.push_back(config.Observe(nc::viewer::RememberFileTypeModesKey, reload));
    m_Observations.push_back(config.Observe(nc::viewer::PrepareOfficePreviewsKey, reload));
    for( const auto &preset : nc::viewer::FileTypePresets )
        m_Observations.push_back(config.Observe(preset.key, reload));
    [self reload];
}

- (void)reload
{
    using namespace nc::viewer;
    const auto &config = GlobalConfig();
    const auto forced = ForcedViewerMode(config);
    [m_ForcePopUp selectItemWithTag:forced ? std::to_underlying(*forced) : AutomaticFileTypeMode];
    m_ForceNote.hidden = !forced;
    m_Remember.state = config.GetBool(RememberFileTypeModesKey) ? NSControlStateValueOn : NSControlStateValueOff;
    m_PrepareOffice.state = config.GetBool(PrepareOfficePreviewsKey) ? NSControlStateValueOn : NSControlStateValueOff;

    m_Rows.clear();
    m_Rows.emplace_back(Heading{NSLocalizedString(@"File Types", "Viewer Modes table section")});
    for( size_t index = 0; index < FileTypePresets.size(); ++index )
        m_Rows.emplace_back(static_cast<FileTypeGroup>(index));
    m_Rows.emplace_back(Heading{NSLocalizedString(@"Extension Rules", "Viewer Modes table section")});
    const auto rules = ExtensionModes(config);
    for( const auto &rule : rules )
        m_Rows.emplace_back(rule);
    if( rules.empty() )
        m_Rows.emplace_back(EmptyNote{});

    const auto selected = m_Table.selectedRow;
    [m_Table reloadData];
    m_Table.alphaValue = forced ? 0.5 : 1.0;
    if( selected >= 0 && std::cmp_less(selected, m_Rows.size()) &&
        std::holds_alternative<ExtensionMode>(m_Rows[selected]) )
        [m_Table selectRowIndexes:[NSIndexSet indexSetWithIndex:selected] byExtendingSelection:false];
    [self updateRemoveButton];
}

- (void)updateRemoveButton
{
    const auto row = m_Table.selectedRow;
    m_Remove.enabled =
        row >= 0 && std::cmp_less(row, m_Rows.size()) && std::holds_alternative<ExtensionMode>(m_Rows[row]);
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *) [[maybe_unused]] _table
{
    return static_cast<NSInteger>(m_Rows.size());
}

- (BOOL)tableView:(NSTableView *) [[maybe_unused]] _table isGroupRow:(NSInteger)_row
{
    return std::holds_alternative<Heading>(m_Rows.at(_row));
}

- (BOOL)tableView:(NSTableView *) [[maybe_unused]] _table shouldSelectRow:(NSInteger)_row
{
    return std::holds_alternative<ExtensionMode>(m_Rows.at(_row));
}

- (void)tableViewSelectionDidChange:(NSNotification *) [[maybe_unused]] _notification
{
    [self updateRemoveButton];
}

- (NSView *)tableView:(NSTableView *) [[maybe_unused]] _table
    viewForTableColumn:(NSTableColumn *)_column
                   row:(NSInteger)_row
{
    using namespace nc::viewer;
    const auto &row = m_Rows.at(_row);
    const bool is_mode_column = [_column.identifier isEqualToString:@"mode"];
    if( const auto heading = std::get_if<Heading>(&row) ) {
        if( _column != nil && is_mode_column )
            return nil;
        NSTextField *const label = [NSTextField labelWithString:heading->title];
        label.font = [NSFont boldSystemFontOfSize:NSFont.smallSystemFontSize];
        label.textColor = NSColor.secondaryLabelColor;
        return Cell(label);
    }
    if( std::holds_alternative<EmptyNote>(row) ) {
        if( is_mode_column )
            return nil;
        return Cell(SecondaryLabel(NSLocalizedString(@"None yet. Add one below, or switch mode in the Viewer.",
                                                     "Viewer Modes empty extension rules")));
    }
    if( !is_mode_column ) {
        NSString *title = nil;
        NSString *detail = nil;
        if( const auto group = std::get_if<FileTypeGroup>(&row) ) {
            title = GroupTitle(*group);
            detail = GroupExamples(*group);
        }
        else {
            title = ExtensionTitle(std::get<ExtensionMode>(row).key);
        }
        NSMutableAttributedString *const text =
            [[NSMutableAttributedString alloc] initWithString:title
                                                   attributes:@{NSForegroundColorAttributeName: NSColor.labelColor}];
        if( detail )
            [text appendAttributedString:[[NSAttributedString alloc]
                                             initWithString:[@"   " stringByAppendingString:detail]
                                                 attributes:@{
                                                     NSForegroundColorAttributeName: NSColor.secondaryLabelColor
                                                 }]];
        NSTextField *const label = [NSTextField labelWithAttributedString:text];
        label.lineBreakMode = NSLineBreakByTruncatingTail;
        return Cell(label);
    }

    NSPopUpButton *popup = nil;
    if( const auto group = std::get_if<FileTypeGroup>(&row) ) {
        popup = MakeModePopUp(true);
        [popup selectItemWithTag:FileTypeDefaultMode(GlobalConfig(), *group)];
    }
    else {
        popup = MakeModePopUp(false);
        [popup selectItemWithTag:std::to_underlying(std::get<ExtensionMode>(row).mode)];
    }
    popup.controlSize = NSControlSizeSmall;
    popup.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
    popup.target = self;
    popup.action = @selector(rowModeChanged:);
    return Cell(popup, 0);
}

- (void)rowModeChanged:(NSPopUpButton *)_sender
{
    using namespace nc::viewer;
    const auto index = [m_Table rowForView:_sender];
    if( index < 0 || std::cmp_greater_equal(index, m_Rows.size()) )
        return;
    const auto tag = static_cast<int>(_sender.selectedTag);
    auto &config = GlobalConfig();
    if( const auto group = std::get_if<FileTypeGroup>(&m_Rows[index]) )
        config.Set(FileTypePresets[std::to_underlying(*group)].key, tag);
    else if( const auto rule = std::get_if<ExtensionMode>(&m_Rows[index]) )
        SetExtensionMode(config, rule->key, static_cast<ViewMode>(tag));
}

- (void)forceModeChanged:(NSPopUpButton *)_sender
{
    GlobalConfig().Set(nc::viewer::ForcedViewerModeKey, static_cast<int>(_sender.selectedTag));
}

- (void)rememberChanged:(NSButton *)_sender
{
    GlobalConfig().Set(nc::viewer::RememberFileTypeModesKey, _sender.state == NSControlStateValueOn);
}

- (void)prepareOfficeChanged:(NSButton *)_sender
{
    GlobalConfig().Set(nc::viewer::PrepareOfficePreviewsKey, _sender.state == NSControlStateValueOn);
}

- (void)addExtension:(id) [[maybe_unused]] _sender
{
    const auto key = nc::viewer::NormalizedExtension(m_NewExtension.stringValue.UTF8String);
    if( key.empty() ) {
        NSBeep();
        [self.view.window makeFirstResponder:m_NewExtension];
        return;
    }
    nc::viewer::SetExtensionMode(
        GlobalConfig(), key, static_cast<ViewMode>(static_cast<int>(m_NewExtensionMode.selectedTag)));
    m_NewExtension.stringValue = @"";
}

- (void)removeExtension:(id) [[maybe_unused]] _sender
{
    const auto index = m_Table.selectedRow;
    if( index < 0 || std::cmp_greater_equal(index, m_Rows.size()) )
        return;
    if( const auto rule = std::get_if<ExtensionMode>(&m_Rows[index]) )
        nc::viewer::SetExtensionMode(GlobalConfig(), rule->key, std::nullopt);
}

- (void)resetToDefaults:(id) [[maybe_unused]] _sender
{
    NSAlert *const alert = [NSAlert new];
    alert.messageText = NSLocalizedString(@"Restore the default Viewer modes?", "Viewer Modes reset confirmation");
    alert.informativeText = NSLocalizedString(@"This removes every extension rule and sets each file type back to "
                                              @"its default mode.",
                                              "Viewer Modes reset confirmation");
    [alert addButtonWithTitle:NSLocalizedString(@"Restore Defaults", "Viewer Modes reset confirmation")];
    [alert addButtonWithTitle:NSLocalizedString(@"Cancel", "")];
    [alert beginSheetModalForWindow:self.view.window
                  completionHandler:^(NSModalResponse _response) {
                    if( _response == NSAlertFirstButtonReturn )
                        nc::viewer::ResetViewerModeSettings(GlobalConfig());
                  }];
}

@end
