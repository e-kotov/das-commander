// Copyright (C) 2014-2025 Michael Kazakov. Subject to GNU General Public License version 3.
#include "PreferencesWindowHotkeysTab.h"
#include "HotkeyScopes.h"
#include "SettingsModernPanes.h"
#include <Utility/ActionsShortcutsManager.h>
#include <Base/debug.h>
#include <Base/dispatch_cpp.h>
#import <GTMHotKeyTextField/GTMHotKeyTextField.h>
#include <Panel/ExternalTools.h>
#include <NimbleCommander/States/FilePanels/CommandPalette.h>
#include <Utility/FunctionKeysPass.h>
#include <Utility/NSMenu+Hierarchical.h>
#include <Utility/NSMenu+ActionsShortcutsManager.h>
#include <Utility/ObjCpp.h>
#include <Utility/StringExtras.h>
#include <algorithm>
#include <array>
#include <numeric>
#include <ranges>
#include <any>

using nc::panel::ExternalTool;
using nc::preferences::HotkeyConflict;
using nc::preferences::HotkeyEntry;
using nc::preferences::HotkeyScope;
using nc::utility::ActionShortcut;
using nc::utility::ActionsShortcutsManager;

static NSString *ComposeVerboseMenuItemTitle(NSMenuItem *_item);
static NSString *ComposeVerboseNonMenuActionTitle(const std::string &_action);
static NSString *ComposeExternalToolTitle(const ExternalTool &_et, unsigned _index);
static NSString *LabelTitleForAction(const std::string &_action, NSMenuItem *_item_for_tag);

namespace {

struct ActionShortcutNode {
    std::pair<std::string, int> tag;
    ActionsShortcutsManager::Shortcuts current_shortcuts;
    ActionsShortcutsManager::Shortcuts default_shortcuts;
    NSString *label = @"";
    HotkeyScope scope = HotkeyScope::Global;
    bool is_menu_action = false;
    bool has_submenu = false;
    bool is_customized = false;
    bool is_conflicted = false;
    NSString *conflict_tooltip = nil;
};

struct ToolShortcutNode {
    std::shared_ptr<const ExternalTool> tool;
    NSString *label;
    int tool_index;
    bool is_customized;
    bool is_conflicted;
    NSString *conflict_tooltip = nil;
};

enum class SourceType : uint8_t {
    All,
    Customized,
    Conflicts
};

} // namespace

@interface PreferencesWindowHotkeysTab ()

@property(nonatomic) IBOutlet NSTableView *Table;
@property(nonatomic) IBOutlet NSButton *forceFnButton;
@property(nonatomic) IBOutlet NSTextField *filterTextField;
@property(nonatomic) IBOutlet NSButton *sourceAllButton;
@property(nonatomic) IBOutlet NSButton *sourceCustomizedButton;
@property(nonatomic) IBOutlet NSButton *sourceConflictsButton;
@property(nonatomic) IBOutlet NSTableColumn *firstShortcutColumn;
@property(nonatomic) IBOutlet NSTableColumn *secondShortcutColumn;
@property(nonatomic) IBOutlet NSTableColumn *thirdShortcutColumn;
@property(nonatomic) IBOutlet NSTableColumn *fourthShortcutColumn;

@property(nonatomic) SourceType sourceType;

@end

@implementation PreferencesWindowHotkeysTab {
    std::vector<std::pair<std::string, int>> m_Shortcuts;
    std::function<nc::panel::ExternalToolsStorage &()> m_ToolsStorage;
    nc::panel::ExternalToolsStorage::ObservationTicket m_ToolsObserver;
    std::vector<std::shared_ptr<const ExternalTool>> m_Tools;
    std::vector<std::any> m_AllNodes;
    std::vector<std::any> m_SourceNodes;
    std::vector<std::any> m_FilteredNodes;
    SourceType m_SourceType;
    nc::utility::ActionsShortcutsManager *m_ActionsShortcutsManager;
}

@synthesize sourceType = m_SourceType;
@synthesize Table;
@synthesize forceFnButton;
@synthesize filterTextField;
@synthesize sourceAllButton;
@synthesize sourceCustomizedButton;
@synthesize sourceConflictsButton;
@synthesize firstShortcutColumn;
@synthesize secondShortcutColumn;
@synthesize thirdShortcutColumn;
@synthesize fourthShortcutColumn;

- (id)initWithToolsStorage:(std::function<nc::panel::ExternalToolsStorage &()>)_tool_storage
    actionsShortcutsManager:(nc::utility::ActionsShortcutsManager &)_actions_shortcuts_manager
{
    self = [super init];
    if( self ) {
        m_SourceType = SourceType::All;
        m_ToolsStorage = _tool_storage;
        m_ActionsShortcutsManager = &_actions_shortcuts_manager;
        m_Shortcuts = m_ActionsShortcutsManager->AllShortcuts();

        // remove shortcuts which are absent in main menu (keep dynamically hidden live items such as
        // menu.file.close_window, which is hidden when fewer than two tabs are open)
        const auto absent = [](auto &_t) {
            if( !_t.first.starts_with("menu.") )
                return false;
            const auto menu_item = [NSApp.mainMenu itemWithTagHierarchical:_t.second];
            return menu_item == nil;
        };
        std::erase_if(m_Shortcuts, absent);
    }
    return self;
}

- (void)rebuildAll
{
    [self buildData];
    [self buildSourceNodes];
    [self buildFilteredNodes];
    [self.Table reloadData];
}

static NSString *ToolEntryId(int _tool_index)
{
    return [NSString stringWithFormat:@"tool:%d", _tool_index];
}

static NSString *ConflictTooltip(const std::vector<HotkeyConflict> &_conflicts)
{
    if( _conflicts.empty() )
        return nil;
    NSMutableArray<NSString *> *const parts = [NSMutableArray arrayWithCapacity:_conflicts.size()];
    for( const auto &conflict : _conflicts ) {
        NSString *const label = [NSString stringWithUTF8StdString:conflict.label];
        NSString *const scope =
            [NSString stringWithUTF8StdStringView:nc::preferences::ScopeDisplayName(conflict.scope)];
        NSString *const key = conflict.shortcut.PrettyString();
        [parts addObject:[NSString stringWithFormat:@"%@ (%@, %@)", label, key, scope]];
    }
    return [NSString stringWithFormat:NSLocalizedString(@"Conflicts with: %@", "Hotkeys conflict tooltip"),
                                      [parts componentsJoinedByString:@"; "]];
}

- (std::vector<HotkeyEntry>)buildHotkeyEntries
{
    std::vector<HotkeyEntry> entries;
    entries.reserve(m_AllNodes.size());
    for( const auto &v : m_AllNodes ) {
        if( const auto node = std::any_cast<ActionShortcutNode>(&v) ) {
            entries.push_back(HotkeyEntry{
                .id = node->tag.first,
                .label = node->label ? node->label.UTF8String : "",
                .scope = node->scope,
                .shortcuts = {node->current_shortcuts.begin(), node->current_shortcuts.end()},
            });
        }
        else if( const auto tool_node = std::any_cast<ToolShortcutNode>(&v) ) {
            std::vector<ActionShortcut> scs;
            if( tool_node->tool->m_Shorcut )
                scs.push_back(tool_node->tool->m_Shorcut);
            entries.push_back(HotkeyEntry{
                .id = ToolEntryId(tool_node->tool_index).UTF8String,
                .label = tool_node->label ? tool_node->label.UTF8String : "",
                .scope = HotkeyScope::Global,
                .shortcuts = std::move(scs),
            });
        }
    }
    return entries;
}

- (bool)confirmAndResolveConflictsForId:(std::string_view)_candidate_id
                                  scope:(HotkeyScope)_candidate_scope
                               shortcut:(ActionShortcut)_shortcut
{
    if( !_shortcut )
        return true;

    const auto entries = [self buildHotkeyEntries];
    const auto conflicts = nc::preferences::FindConflictingEntries(entries, _candidate_id, _candidate_scope, _shortcut);
    if( conflicts.empty() )
        return true;

    NSAlert *const alert = [[NSAlert alloc] init];
    alert.alertStyle = NSAlertStyleWarning;
    NSString *const key = _shortcut.PrettyString();
    if( conflicts.size() == 1 ) {
        NSString *const other_label = [NSString stringWithUTF8StdString:conflicts[0].label];
        NSString *const other_scope =
            [NSString stringWithUTF8StdStringView:nc::preferences::ScopeDisplayName(conflicts[0].scope)];
        alert.messageText =
            [NSString stringWithFormat:NSLocalizedStringFromTable(@"“%@” is already assigned to “%@” (%@).",
                                                                  @"Preferences",
                                                                  "Alert title when assigning a conflicting hotkey"),
                                       key,
                                       other_label,
                                       other_scope];
    }
    else {
        NSMutableArray<NSString *> *const names = [NSMutableArray arrayWithCapacity:conflicts.size()];
        for( const auto &conflict : conflicts )
            [names addObject:[NSString stringWithUTF8StdString:conflict.label]];
        alert.messageText =
            [NSString stringWithFormat:NSLocalizedStringFromTable(
                                           @"“%@” is already assigned to %lu actions (%@).",
                                           @"Preferences",
                                           "Alert title when assigning a hotkey that conflicts with multiple actions"),
                                       key,
                                       static_cast<unsigned long>(conflicts.size()),
                                       [names componentsJoinedByString:@", "]];
    }
    alert.informativeText = NSLocalizedStringFromTable(
        @"These shortcuts can be active at the same time. Replace the existing shortcut or cancel?",
        @"Preferences",
        "Alert informative text when assigning a conflicting hotkey");
    [alert addButtonWithTitle:NSLocalizedString(@"Cancel", "")];
    NSButton *const replace_btn =
        [alert addButtonWithTitle:NSLocalizedStringFromTable(@"Replace", @"Preferences", "Replace conflicting hotkey")];
    replace_btn.hasDestructiveAction = true;
    if( [alert runModal] != NSAlertSecondButtonReturn )
        return false;

    bool tools_changed = false;
    bool actions_changed = false;
    for( const auto &conflict : conflicts ) {
        if( conflict.id.starts_with("tool:") ) {
            const int tool_idx = std::atoi(conflict.id.c_str() + 5);
            if( tool_idx >= 0 && tool_idx < static_cast<int>(m_Tools.size()) ) {
                ExternalTool updated_tool = *m_Tools[tool_idx];
                if( updated_tool.m_Shorcut == _shortcut ) {
                    updated_tool.m_Shorcut = ActionShortcut{};
                    m_ToolsStorage().ReplaceTool(updated_tool, tool_idx);
                    tools_changed = true;
                }
            }
            continue;
        }
        if( const auto current = m_ActionsShortcutsManager->ShortcutsFromAction(conflict.id) ) {
            std::vector<ActionShortcut> remaining(current->begin(), current->end());
            if( nc::preferences::RemoveShortcut(remaining, _shortcut) &&
                m_ActionsShortcutsManager->SetShortcutsOverride(conflict.id, remaining) ) {
                actions_changed = true;
            }
        }
    }
    if( tools_changed )
        m_Tools = m_ToolsStorage().GetAllTools();
    if( actions_changed )
        [NSApp.mainMenu nc_setMenuItemShortcutsWithActionsShortcutsManager:*m_ActionsShortcutsManager];
    return true;
}

- (void)buildData
{
    m_AllNodes.clear();
    for( auto &v : m_Shortcuts ) {
        if( v.first == "menu.file.open_with_submenu" || v.first == "menu.file.always_open_with_submenu" ) {
            // Skip the menu items that are actually placeholders for submenus as shortcuts don't work for them.
            // At least for now.
            continue;
        }

        const auto menu_item = [NSApp.mainMenu itemWithTagHierarchical:v.second];

        ActionShortcutNode shortcut;
        shortcut.tag = v;
        shortcut.label = LabelTitleForAction(v.first, menu_item);
        shortcut.scope = nc::preferences::ScopeForAction(v.first);
        shortcut.current_shortcuts = m_ActionsShortcutsManager->ShortcutsFromTag(v.second).value();
        shortcut.default_shortcuts = m_ActionsShortcutsManager->DefaultShortcutsFromTag(v.second).value();
        shortcut.is_menu_action = v.first.starts_with("menu.");
        shortcut.is_customized = shortcut.current_shortcuts != shortcut.default_shortcuts;
        shortcut.has_submenu = menu_item != nil && menu_item.hasSubmenu;

        m_AllNodes.emplace_back(std::move(shortcut));
    }
    for( int i = 0, e = static_cast<int>(m_Tools.size()); i != e; ++i ) {
        const auto &v = m_Tools[i];
        ToolShortcutNode shortcut;
        shortcut.tool = v;
        shortcut.tool_index = i;
        shortcut.label = ComposeExternalToolTitle(*v, i);
        shortcut.is_customized = bool(v->m_Shorcut);
        m_AllNodes.emplace_back(std::move(shortcut));
    }

    const auto entries = [self buildHotkeyEntries];
    int conflicts_amount = 0;
    size_t idx = 0;
    for( auto &v : m_AllNodes ) {
        const auto conflicts = nc::preferences::FindAllConflictsForEntry(entries, entries[idx++]);
        if( auto node = std::any_cast<ActionShortcutNode>(&v) ) {
            node->is_conflicted = !conflicts.empty();
            node->conflict_tooltip = ConflictTooltip(conflicts);
            if( node->is_conflicted )
                conflicts_amount++;
        }
        if( auto node = std::any_cast<ToolShortcutNode>(&v) ) {
            node->is_conflicted = !conflicts.empty();
            node->conflict_tooltip = ConflictTooltip(conflicts);
            if( node->is_conflicted )
                conflicts_amount++;
        }
    }

    if( conflicts_amount ) {
        auto fmt = NSLocalizedString(@"Conflicts (%@)", "");
        self.sourceConflictsButton.title = [NSString stringWithFormat:fmt, [NSNumber numberWithInt:conflicts_amount]];
    }
    else {
        self.sourceConflictsButton.title = self.sourceConflictsButton.alternateTitle;
    }
}

- (void)buildSourceNodes
{
    if( m_SourceType == SourceType::All ) {
        m_SourceNodes = m_AllNodes;
    }
    if( m_SourceType == SourceType::Customized ) {
        m_SourceNodes.clear();
        for( auto &v : m_AllNodes ) {
            if( auto node = std::any_cast<ActionShortcutNode>(&v) )
                if( node->is_customized )
                    m_SourceNodes.emplace_back(v);
            if( auto node = std::any_cast<ToolShortcutNode>(&v) )
                if( node->is_customized )
                    m_SourceNodes.emplace_back(v);
        }
    }
    if( m_SourceType == SourceType::Conflicts ) {
        m_SourceNodes.clear();
        for( auto &v : m_AllNodes ) {
            if( auto node = std::any_cast<ActionShortcutNode>(&v) )
                if( node->is_conflicted )
                    m_SourceNodes.emplace_back(v);
            if( auto node = std::any_cast<ToolShortcutNode>(&v) )
                if( node->is_conflicted )
                    m_SourceNodes.emplace_back(v);
        }
    }
}

- (void)loadView
{
    [super loadView];
    m_Tools = m_ToolsStorage().GetAllTools();

    if( nc::base::AmISandboxed() )
        self.forceFnButton.hidden = true;

    [self installScopeColumn];

    m_ToolsObserver = m_ToolsStorage().ObserveChanges([=] {
        dispatch_to_main_queue([=] {
            m_Tools = m_ToolsStorage().GetAllTools();
            [self rebuildAll];
        });
    });

    [self buildData];
    m_SourceNodes = m_FilteredNodes = m_AllNodes;
    self.view = NCModernizeMasterDetailPaneView(self.view, 580., 380.);
}

- (NSString *)identifier
{
    return NSStringFromClass(self.class);
}

- (NSImage *)toolbarItemImage
{
    return [NSImage imageNamed:@"preferences.toolbar.hotkeys"];
}

- (NSString *)toolbarItemLabel
{
    return NSLocalizedStringFromTable(@"Hotkeys", @"Preferences", "General preferences tab title");
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *) [[maybe_unused]] tableView
{
    return m_FilteredNodes.size();
}

- (GTMHotKeyTextField *)makeDefaultGTMHotKeyTextField
{
    auto text_field = [[GTMHotKeyTextField alloc] initWithFrame:NSMakeRect(0, 0, 0, 0)];
    text_field.drawsBackground = false;
    text_field.bordered = false;
    text_field.font = [NSFont systemFontOfSize:[NSFont systemFontSizeForControlSize:NSControlSizeRegular]];
    [text_field.cell setSendsActionOnEndEditing:true];
    text_field.editable = true;
    text_field.allowsEditingTextAttributes = false;
    text_field.alignment = NSTextAlignmentNatural;
    text_field.lineBreakMode = NSLineBreakByClipping;
    text_field.enabled = true;
    return text_field;
}

static NSTextField *SpawnLabelForAction(const ActionShortcutNode &_action)
{
    const auto tf = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 0, 0)];
    tf.toolTip = [NSString stringWithUTF8StdString:_action.tag.first];
    tf.stringValue = _action.label;
    tf.bordered = false;
    tf.editable = false;
    tf.drawsBackground = false;
    tf.lineBreakMode = NSLineBreakByTruncatingTail;
    return tf;
}

static NSTextField *SpawnLabelForTool(const ToolShortcutNode &_node)
{
    const auto text_field = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 0, 0)];
    text_field.toolTip = [NSString stringWithUTF8StdString:_node.tool->m_ExecutablePath];
    text_field.stringValue = _node.label;
    text_field.bordered = false;
    text_field.editable = false;
    text_field.drawsBackground = false;
    return text_field;
}

static NSImageView *SpawnCautionSign(NSString *_tooltip)
{
    const auto iv = [[NSImageView alloc] initWithFrame:NSMakeRect(0, 0, 0, 0)];
    iv.image = [NSImage imageNamed:@"AlertCaution"];
    iv.toolTip = _tooltip;
    return iv;
}

static NSTextField *SpawnScopeLabel(HotkeyScope _scope)
{
    const auto tf = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 0, 0)];
    tf.stringValue = [NSString stringWithUTF8StdStringView:nc::preferences::ScopeDisplayName(_scope)];
    tf.toolTip = [NSString stringWithUTF8StdStringView:nc::preferences::ScopeDescription(_scope)];
    tf.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
    tf.textColor = NSColor.secondaryLabelColor;
    tf.bordered = false;
    tf.editable = false;
    tf.drawsBackground = false;
    tf.lineBreakMode = NSLineBreakByTruncatingTail;
    return tf;
}

- (void)installScopeColumn
{
    if( [self.Table tableColumnWithIdentifier:@"scope"] != nil )
        return;
    NSTableColumn *const scope_col = [[NSTableColumn alloc] initWithIdentifier:@"scope"];
    scope_col.title = NSLocalizedStringFromTable(@"Scope", @"Preferences", "Hotkeys table scope column title");
    scope_col.width = 105;
    scope_col.minWidth = 85;
    scope_col.maxWidth = 140;
    scope_col.resizingMask = NSTableColumnUserResizingMask;
    [self.Table addTableColumn:scope_col];
    const NSInteger added_idx = [self.Table columnWithIdentifier:@"scope"];
    if( added_idx > 1 )
        [self.Table moveColumn:added_idx toColumn:1];
    if( NSTableColumn *const action_col = [self.Table tableColumnWithIdentifier:@"action"] ) {
        action_col.minWidth = 180.;
        action_col.resizingMask = NSTableColumnAutoresizingMask | NSTableColumnUserResizingMask;
        action_col.width = std::max<CGFloat>(200., action_col.width - 105.);
    }
    self.Table.columnAutoresizingStyle = NSTableViewFirstColumnOnlyAutoresizingStyle;
    [self.Table sizeToFit];
}

- (NSView *)tableView:(NSTableView *) [[maybe_unused]] _table_view
    viewForTableColumn:(NSTableColumn *)_table_column
                   row:(NSInteger)_row
{
    if( _row >= 0 && _row < static_cast<int>(m_FilteredNodes.size()) ) {
        if( auto node = std::any_cast<ActionShortcutNode>(&m_FilteredNodes[_row]) ) {
            if( [_table_column.identifier isEqualToString:@"action"] ) {
                return SpawnLabelForAction(*node);
            }
            if( [_table_column.identifier isEqualToString:@"scope"] ) {
                return SpawnScopeLabel(node->scope);
            }

            const std::array columns{self.firstShortcutColumn,
                                     self.secondShortcutColumn,
                                     self.thirdShortcutColumn,
                                     self.fourthShortcutColumn};
            if( auto it = std::ranges::find(columns, _table_column); it != columns.end() ) {
                const size_t shortcut_idx = std::distance(columns.begin(), it);

                const auto key_text_field = [self makeDefaultGTMHotKeyTextField];
                assert(key_text_field);
                key_text_field.action = @selector(onHKChanged:);
                key_text_field.target = self;
                key_text_field.tag = node->tag.second;

                const ActionShortcut default_shortcut = node->default_shortcuts.size() > shortcut_idx
                                                            ? node->default_shortcuts[shortcut_idx]
                                                            : ActionShortcut{};
                const ActionShortcut current_shortcut = node->current_shortcuts.size() > shortcut_idx
                                                            ? node->current_shortcuts[shortcut_idx]
                                                            : ActionShortcut{};
                const auto field_cell = nc::objc_cast<GTMHotKeyTextFieldCell>(key_text_field.cell);
                field_cell.hotKey = [GTMHotKey hotKeyWithKey:current_shortcut.Key()
                                                   modifiers:current_shortcut.modifiers];
                field_cell.defaultHotKey = [GTMHotKey hotKeyWithKey:default_shortcut.Key()
                                                          modifiers:default_shortcut.modifiers];
                field_cell.menuHotKey = node->is_menu_action && shortcut_idx == 0;

                if( node->is_customized )
                    field_cell.font = [NSFont boldSystemFontOfSize:field_cell.font.pointSize];
                if( node->has_submenu )
                    key_text_field.enabled = false;

                return key_text_field;
            }

            if( [_table_column.identifier isEqualToString:@"flag"] ) {
                return node->is_conflicted ? SpawnCautionSign(node->conflict_tooltip) : nil;
            }
        }
        if( auto node = std::any_cast<ToolShortcutNode>(&m_FilteredNodes[_row]) ) {
            if( [_table_column.identifier isEqualToString:@"action"] ) {
                return SpawnLabelForTool(*node);
            }
            if( [_table_column.identifier isEqualToString:@"scope"] ) {
                return SpawnScopeLabel(HotkeyScope::Global);
            }
            if( [_table_column.identifier isEqualToString:@"first"] ) {
                const auto &tool = *node->tool;
                const auto key_text_field = [self makeDefaultGTMHotKeyTextField];
                assert(key_text_field);
                key_text_field.action = @selector(onToolHKChanged:);
                key_text_field.target = self;
                key_text_field.tag = node->tool_index;

                const auto field_cell = nc::objc_cast<GTMHotKeyTextFieldCell>(key_text_field.cell);
                field_cell.hotKey = [GTMHotKey hotKeyWithKey:tool.m_Shorcut.Key() modifiers:tool.m_Shorcut.modifiers];
                field_cell.defaultHotKey = [GTMHotKey hotKeyWithKey:tool.m_Shorcut.Key()
                                                          modifiers:tool.m_Shorcut.modifiers];
                if( node->is_customized )
                    field_cell.font = [NSFont boldSystemFontOfSize:field_cell.font.pointSize];

                return key_text_field;
            }
            if( [_table_column.identifier isEqualToString:@"flag"] ) {
                return node->is_conflicted ? SpawnCautionSign(node->conflict_tooltip) : nil;
            }
        }
    }
    return nil;
}

- (nc::utility::ActionShortcut)shortcutFromGTMHotKey:(GTMHotKey *)_key
{
    const auto key = _key.key.length > 0 ? [_key.key characterAtIndex:0] : static_cast<uint16_t>(0);
    const auto hk = ActionsShortcutsManager::Shortcut(key, _key.modifiers);
    return hk;
}

- (IBAction)onToolHKChanged:(id)sender
{
    if( auto tf = nc::objc_cast<GTMHotKeyTextField>(sender) ) {
        if( auto gtm_hk = nc::objc_cast<GTMHotKeyTextFieldCell>(tf.cell).hotKey ) {
            const auto tool_index = tf.tag;
            const auto hk = [self shortcutFromGTMHotKey:gtm_hk];
            if( tool_index >= 0 && tool_index < static_cast<long>(m_Tools.size()) ) {
                const auto tool = m_Tools[tool_index];
                if( hk != tool->m_Shorcut ) {
                    if( ![self confirmAndResolveConflictsForId:ToolEntryId(static_cast<int>(tool_index)).UTF8String
                                                         scope:HotkeyScope::Global
                                                      shortcut:hk] ) {
                        [self rebuildAll];
                        return;
                    }
                    if( tool_index >= static_cast<long>(m_Tools.size()) ) {
                        [self rebuildAll];
                        return;
                    }
                    ExternalTool changed_tool = *m_Tools[tool_index];
                    changed_tool.m_Shorcut = hk;
                    m_ToolsStorage().ReplaceTool(changed_tool, tool_index);
                    m_Tools = m_ToolsStorage().GetAllTools();
                    [NSApp.mainMenu nc_setMenuItemShortcutsWithActionsShortcutsManager:*m_ActionsShortcutsManager];
                }
            }
        }
    }
}

- (IBAction)onHKChanged:(id)sender
{
    GTMHotKeyTextField *tf = nc::objc_cast<GTMHotKeyTextField>(sender);
    if( !tf )
        return;

    GTMHotKey *hk = nc::objc_cast<GTMHotKeyTextFieldCell>(tf.cell).hotKey;
    if( !hk )
        return;

    const ActionShortcut updated_shortcut = [self shortcutFromGTMHotKey:hk];

    const long column = [self.Table columnForView:tf];
    if( column < 0 || column >= static_cast<long>(self.Table.tableColumns.count) )
        return;

    const std::array columns{
        self.firstShortcutColumn, self.secondShortcutColumn, self.thirdShortcutColumn, self.fourthShortcutColumn};
    NSTableColumn *const table_column = self.Table.tableColumns[column];
    const auto col_it = std::ranges::find(columns, table_column);
    if( col_it == columns.end() )
        return;
    const size_t shortcut_idx = static_cast<size_t>(std::distance(columns.begin(), col_it));

    const int tag = static_cast<int>(tf.tag);

    const std::optional<std::string_view> action = m_ActionsShortcutsManager->ActionFromTag(tag);
    if( !action )
        return;
    if( !nc::panel::command_palette::CanAssignShortcut(*action, updated_shortcut) ||
        nc::preferences::IsReservedInSettingsWindow(*action, updated_shortcut) ) {
        NSBeep();
        [self rebuildAll]; // shows the previous shortcut again
        return;
    }

    const std::optional<ActionsShortcutsManager::Shortcuts> current_shortcuts =
        m_ActionsShortcutsManager->ShortcutsFromTag(tag);
    if( !current_shortcuts )
        return;

    const ActionShortcut existing_at_slot =
        shortcut_idx < current_shortcuts->size() ? (*current_shortcuts)[shortcut_idx] : ActionShortcut{};
    if( updated_shortcut != existing_at_slot ) {
        if( ![self confirmAndResolveConflictsForId:*action
                                             scope:nc::preferences::ScopeForAction(*action)
                                          shortcut:updated_shortcut] ) {
            [self rebuildAll];
            return;
        }
    }

    std::vector<ActionShortcut> updated_shortcuts(current_shortcuts->begin(), current_shortcuts->end());

    if( shortcut_idx < updated_shortcuts.size() )
        updated_shortcuts[shortcut_idx] = updated_shortcut;
    else
        updated_shortcuts.push_back(updated_shortcut);

    if( m_ActionsShortcutsManager->SetShortcutsOverride(*action, updated_shortcuts) ) {
        [NSApp.mainMenu nc_setMenuItemShortcutsWithActionsShortcutsManager:*m_ActionsShortcutsManager];
    }

    // Rebuild everything just in case the shortcut was a duplicate that ASM filtered out
    [self rebuildAll];
}

- (IBAction)OnDefaults:(id) [[maybe_unused]] sender
{
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText =
        NSLocalizedStringFromTable(@"Are you sure you want to reset hotkeys to defaults?",
                                   @"Preferences",
                                   "Message text asking if user really wants to reset hotkeys to defaults");
    alert.informativeText = NSLocalizedStringFromTable(@"This will clear any custom hotkeys.",
                                                       @"Preferences",
                                                       "Informative text when user wants to reset hotkeys to defaults");
    [alert addButtonWithTitle:NSLocalizedString(@"OK", "")];
    [alert addButtonWithTitle:NSLocalizedString(@"Cancel", "")];
    [[alert.buttons objectAtIndex:0] setKeyEquivalent:@""];
    if( [alert runModal] == NSAlertFirstButtonReturn ) {
        m_ActionsShortcutsManager->RevertToDefaults();
        [NSApp.mainMenu nc_setMenuItemShortcutsWithActionsShortcutsManager:*m_ActionsShortcutsManager];
        [self rebuildAll];
    }
}

- (IBAction)onForceFnChanged:(id) [[maybe_unused]] sender
{
    if( self.forceFnButton.state == NSControlStateValueOn )
        nc::utility::FunctionalKeysPass::Instance().Enable();
    else
        nc::utility::FunctionalKeysPass::Instance().Disable();
}

- (void)controlTextDidChange:(NSNotification *) [[maybe_unused]] obj
{
    [self buildFilteredNodes];
    [self.Table reloadData];
}

static bool ValidateNodeForFilter(const std::any &_node, NSString *_filter)
{
    if( auto node = std::any_cast<ActionShortcutNode>(&_node) ) {
        const auto label = node->label;
        if( [label rangeOfString:_filter options:NSCaseInsensitiveSearch].length != 0 )
            return true;

        const auto scid = [NSString stringWithUTF8StdString:node->tag.first];
        if( [scid rangeOfString:_filter options:NSCaseInsensitiveSearch].length != 0 )
            return true;

        const auto scope_name = [NSString stringWithUTF8StdStringView:nc::preferences::ScopeDisplayName(node->scope)];
        if( [scope_name rangeOfString:_filter options:NSCaseInsensitiveSearch].length != 0 )
            return true;

        return std::ranges::any_of(node->current_shortcuts, [&](const ActionShortcut &_sc) {
            const auto prettry_hotkey = _sc.PrettyString();
            return [prettry_hotkey rangeOfString:_filter options:NSCaseInsensitiveSearch].length != 0;
        });
    }
    if( auto node = std::any_cast<ToolShortcutNode>(&_node) ) {
        const auto label = node->label;
        if( [label rangeOfString:_filter options:NSCaseInsensitiveSearch].length != 0 )
            return true;

        const auto prettry_hotkey = node->tool->m_Shorcut.PrettyString();
        if( [prettry_hotkey rangeOfString:_filter options:NSCaseInsensitiveSearch].length != 0 )
            return true;

        const auto scope_name =
            [NSString stringWithUTF8StdStringView:nc::preferences::ScopeDisplayName(HotkeyScope::Global)];
        if( [scope_name rangeOfString:_filter options:NSCaseInsensitiveSearch].length != 0 )
            return true;

        const auto app_path = [NSString stringWithUTF8StdString:node->tool->m_ExecutablePath];
        return [app_path rangeOfString:_filter options:NSCaseInsensitiveSearch].length != 0;
    }

    return false;
}

- (void)buildFilteredNodes
{
    const auto filter = self.filterTextField.stringValue;
    if( !filter || filter.length == 0 ) {
        m_FilteredNodes = m_SourceNodes;
    }
    else {
        m_FilteredNodes.clear();
        for( auto &v : m_SourceNodes )
            if( ValidateNodeForFilter(v, filter) )
                m_FilteredNodes.emplace_back(v);
    }
}

- (IBAction)onSourceButtonClicked:(id)sender
{
    SourceType required = SourceType::All;
    if( sender == self.sourceAllButton ) {
        required = SourceType::All;
        self.sourceCustomizedButton.state = NSControlStateValueOff;
        self.sourceConflictsButton.state = NSControlStateValueOff;
    }
    if( sender == self.sourceCustomizedButton ) {
        required = SourceType::Customized;
        self.sourceAllButton.state = NSControlStateValueOff;
        self.sourceConflictsButton.state = NSControlStateValueOff;
    }
    if( sender == self.sourceConflictsButton ) {
        required = SourceType::Conflicts;
        self.sourceAllButton.state = NSControlStateValueOff;
        self.sourceCustomizedButton.state = NSControlStateValueOff;
    }
    self.sourceType = required;
}

- (void)setSourceType:(SourceType)sourceType
{
    if( m_SourceType == sourceType )
        return;

    m_SourceType = sourceType;
    [self buildSourceNodes];
    [self buildFilteredNodes];
    [self.Table reloadData];
}

// Consulted by SettingsWindow (SettingsWindow.swift) so Settings navigation follows live
// ActionsShortcutsManager bindings (including overrides and secondary shortcuts).
- (NSNumber *)settingsNavigationActionForKeyEquivalent:(NSEvent *)_event
{
    if( m_ActionsShortcutsManager == nullptr || _event == nil || _event.type != NSEventTypeKeyDown )
        return nil;
    const ActionShortcut::EventData event_data{_event};
    const ActionShortcut shortcut{event_data};
    if( !shortcut )
        return nil;
    ActionShortcut unshifted_shortcut = shortcut;
    if( _event.modifierFlags & NSEventModifierFlagShift ) {
        if( NSString *const chars = [_event charactersByApplyingModifiers:0]; chars.length == 1 ) {
            auto unshifted_data = event_data;
            unshifted_data.char_without_modifiers = [chars characterAtIndex:0];
            unshifted_shortcut = ActionShortcut{unshifted_data};
        }
    }
    static constexpr std::array<std::string_view, 3> actions{
        "menu.file.find",
        "menu.go.back",
        "menu.go.forward",
    };
    for( size_t i = 0; i < actions.size(); ++i ) {
        if( nc::preferences::IsReservedInSettingsWindow(actions[i], shortcut) ||
            nc::preferences::IsReservedInSettingsWindow(actions[i], unshifted_shortcut) ) {
            continue;
        }
        const auto shortcuts = m_ActionsShortcutsManager->ShortcutsFromAction(actions[i]);
        if( shortcuts && std::ranges::any_of(*shortcuts, [&](const ActionShortcut &_sc) {
                return _sc == shortcut || _sc == unshifted_shortcut;
            }) ) {
            return @(static_cast<NSInteger>(i + 1)); // 1 = find, 2 = back, 3 = forward
        }
    }
    return nil;
}

@end

static NSString *LabelTitleForAction(const std::string &_action, NSMenuItem *_item_for_tag)
{
    if( const auto menu_item_title = ComposeVerboseMenuItemTitle(_item_for_tag) )
        return menu_item_title;
    else if( const auto action_title = ComposeVerboseNonMenuActionTitle(_action) )
        return action_title;
    else
        return [NSString stringWithUTF8StdString:_action];
}

static NSString *ComposeVerboseMenuItemTitle(NSMenuItem *_item)
{
    if( !_item )
        return nil;

    NSString *title = _item.title;

    NSMenuItem *current = _item.parentItem;
    while( current ) {
        title = [NSString stringWithFormat:@"%@ ▶ %@", current.title, title];
        current = current.parentItem;
    }

    return title;
}

static NSString *ComposeVerboseNonMenuActionTitle(const std::string &_action)
{
    [[clang::no_destroy]] static const ankerl::unordered_dense::map<std::string, NSString *> titles = {
        {"panel.move_up", NSLocalizedString(@"File Panels ▶ Move Up", "")},
        {"panel.move_down", NSLocalizedString(@"File Panels ▶ Move Down", "")},
        {"panel.move_left", NSLocalizedString(@"File Panels ▶ Move Left", "")},
        {"panel.move_right", NSLocalizedString(@"File Panels ▶ Move Right", "")},
        {"panel.move_first", NSLocalizedString(@"File Panels ▶ Move to the First Element", "")},
        {"panel.scroll_first", NSLocalizedString(@"File Panels ▶ Scroll to the First Element", "")},
        {"panel.move_last", NSLocalizedString(@"File Panels ▶ Move to the Last Element", "")},
        {"panel.scroll_last", NSLocalizedString(@"File Panels ▶ Scroll to the Last Element", "")},
        {"panel.move_next_page", NSLocalizedString(@"File Panels ▶ Move to the Next Page", "")},
        {"panel.scroll_next_page", NSLocalizedString(@"File Panels ▶ Scroll to the Next Page", "")},
        {"panel.move_prev_page", NSLocalizedString(@"File Panels ▶ Move to the Previous Page", "")},
        {"panel.scroll_prev_page", NSLocalizedString(@"File Panels ▶ Scroll to the Previous Page", "")},
        {"panel.move_next_and_invert_selection",
         NSLocalizedString(@"File Panels ▶ Toggle Selection and Move Down", "")},
        {"panel.invert_item_selection", NSLocalizedString(@"File Panels ▶ Toggle Selection", "")},
        {"panel.go_root", NSLocalizedString(@"File Panels ▶ Go to Root / Directory", "")},
        {"panel.go_home", NSLocalizedString(@"File Panels ▶ Go to Home ~ Directory", "")},
        {"panel.show_preview", NSLocalizedString(@"File Panels ▶ Quick Look", "")},
        {"panel.show_internal_viewer", NSLocalizedString(@"File Panels ▶ Viewer", "")},
        {"panel.go_into_enclosing_folder", NSLocalizedString(@"File Panels ▶ Go to Enclosing Folder", "")},
        {"panel.go_into_folder", NSLocalizedString(@"File Panels ▶ Go Into Folder", "")},
        {"panel.show_previous_tab", NSLocalizedString(@"File Panels ▶ Show Previous Tab", "")},
        {"panel.show_next_tab", NSLocalizedString(@"File Panels ▶ Show Next Tab", "")},
        {"panel.show_tab_no_1", NSLocalizedString(@"File Panels ▶ Show Tab №1", "")},
        {"panel.show_tab_no_2", NSLocalizedString(@"File Panels ▶ Show Tab №2", "")},
        {"panel.show_tab_no_3", NSLocalizedString(@"File Panels ▶ Show Tab №3", "")},
        {"panel.show_tab_no_4", NSLocalizedString(@"File Panels ▶ Show Tab №4", "")},
        {"panel.show_tab_no_5", NSLocalizedString(@"File Panels ▶ Show Tab №5", "")},
        {"panel.show_tab_no_6", NSLocalizedString(@"File Panels ▶ Show Tab №6", "")},
        {"panel.show_tab_no_7", NSLocalizedString(@"File Panels ▶ Show Tab №7", "")},
        {"panel.show_tab_no_8", NSLocalizedString(@"File Panels ▶ Show Tab №8", "")},
        {"panel.show_tab_no_9", NSLocalizedString(@"File Panels ▶ Show Tab №9", "")},
        {"panel.show_tab_no_10", NSLocalizedString(@"File Panels ▶ Show Tab №10", "")},
        {"panel.focus_left_panel", NSLocalizedString(@"File Panels ▶ Focus Left Panel", "")},
        {"panel.focus_right_panel", NSLocalizedString(@"File Panels ▶ Focus Right Panel", "")},
        {"panel.show_context_menu", NSLocalizedString(@"File Panels ▶ Show Context Menu", "")},
        {"panel.open_with_palette", NSLocalizedString(@"File Panels ▶ Command Palette", "")},
        {"panel.expand_folder_and_subfolders",
         NSLocalizedString(@"File Panels ▶ Expand Folder and Its Subfolders", "")},
        {"panel.collapse_enclosing_folder",
         NSLocalizedString(@"File Panels ▶ Collapse Folder or Enclosing Folder", "")},
        {"viewer.toggle_text", NSLocalizedString(@"Viewer ▶ Text", "")},
        {"viewer.toggle_hex", NSLocalizedString(@"Viewer ▶ Hex", "")},
        {"viewer.toggle_preview", NSLocalizedString(@"Viewer ▶ Quick Look", "")},
        {"viewer.toggle_table", NSLocalizedString(@"Viewer ▶ Table", "")},
        {"viewer.toggle_archive", NSLocalizedString(@"Viewer ▶ Archive", "")},
        {"viewer.show_settings", NSLocalizedString(@"Viewer ▶ Show Settings", "")},
        {"viewer.show_goto", NSLocalizedString(@"Viewer ▶ Go To", "")},
        {"viewer.refresh", NSLocalizedString(@"Viewer ▶ Refresh", "")},
        {"palette.previous_section", NSLocalizedString(@"Command Palette ▶ Previous Section", "")},
        {"palette.next_section", NSLocalizedString(@"Command Palette ▶ Next Section", "")},
        {"palette.section_start", NSLocalizedString(@"Command Palette ▶ Start of Section", "")},
        {"palette.section_end", NSLocalizedString(@"Command Palette ▶ End of Section", "")},
        {"palette.target_selection", NSLocalizedString(@"Command Palette ▶ Act on Selection", "")},
        {"palette.target_panel_folder", NSLocalizedString(@"Command Palette ▶ Act on Panel Folder", "")},
    };

    if( const auto it = titles.find(_action); it != titles.end() )
        return it->second;

    return nil;
}

static NSString *ComposeExternalToolTitle(const ExternalTool &_et, unsigned _index)
{
    return [NSString
        stringWithFormat:NSLocalizedString(@"Tools ▶ %@", ""),
                         (_et.m_Title.empty() ? [NSString stringWithFormat:NSLocalizedString(@"Tool #%u", ""), _index]
                                              : [NSString stringWithUTF8StdString:_et.m_Title])];
}
