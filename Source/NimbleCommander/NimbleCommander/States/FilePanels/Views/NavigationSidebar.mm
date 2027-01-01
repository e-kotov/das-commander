// Copyright (C) 2026 Das Commander contributors. Subject to GNU General Public License version 3.
#include "NavigationSidebar.h"
#include "NavigationFolderTree.h"
#include <NimbleCommander/Bootstrap/NativeVFSHostInstance.h>
#include "../Actions/Helpers.h"
#include "../Favorites.h"
#include "../MainWindowFilePanelState.h"
#include "../PanelController.h"
#include <Base/dispatch_cpp.h>
#include <Config/RapidJSON.h>
#include <NimbleCommander/Bootstrap/AppDelegate+MainWindowCreation.h>
#include <NimbleCommander/Bootstrap/Config.h>
#include <NimbleCommander/States/MainWindowController.h>
#include <Utility/StringExtras.h>
#include <algorithm>
#include <array>
#include <ranges>

namespace {
using namespace nc::config;
using nc::panel::FavoriteLocationsStorage;
constexpr auto g_SavedWorkspaces = "filePanel.namedWorkspaces";
constexpr auto g_SectionOrder = "filePanel.navigationSidebarOrder";
constexpr size_t g_MaxWorkspaces = 100;

enum class Section : uint8_t {
    Favorites,
    Recent,
    Workspaces
};
struct Row {
    Section section;
    bool heading = false;
    std::string title;
    std::shared_ptr<const FavoriteLocationsStorage::Location> destination;
    std::string workspace_id;
};

Value Workspaces()
{
    auto saved = StateConfig().Get(g_SavedWorkspaces);
    if( !saved.IsArray() )
        saved.SetArray();
    return saved;
}

std::string_view WorkspaceField(const Value &_entry, const char *_key)
{
    return _entry.IsObject() ? GetOptionalStringFromObject(_entry, _key).value_or("") : "";
}

std::array<Section, 3> SectionOrder()
{
    const Value saved = StateConfig().Get(g_SectionOrder);
    constexpr std::array fallback{Section::Favorites, Section::Recent, Section::Workspaces};
    if( !saved.IsArray() || saved.Size() != fallback.size() )
        return fallback;
    std::array<Section, 3> result{};
    unsigned seen = 0;
    for( size_t i = 0; i < result.size(); ++i ) {
        const Value &entry = saved[static_cast<rapidjson::SizeType>(i)];
        if( !entry.IsUint() || entry.GetUint() >= result.size() )
            return fallback;
        const unsigned bit = 1U << entry.GetUint();
        if( (seen & bit) != 0 )
            return fallback;
        seen |= bit;
        result[i] = static_cast<Section>(entry.GetUint());
    }
    return result;
}
} // namespace

@interface NCNavigationSidebar () <NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate>
@end

@implementation NCNavigationSidebar {
    __weak MainWindowFilePanelState *m_Owner;
    NSTableView *m_Table;
    std::vector<Row> m_Rows;
    FavoriteLocationsStorage::ObservationTicket m_Favorites;
    nc::config::Token m_Workspaces;
    nc::config::Token m_Sections;
}

- (instancetype)initWithOwner:(MainWindowFilePanelState *)_owner
{
    self = [super initWithFrame:NSZeroRect];
    if( !self )
        return nil;
    self.translatesAutoresizingMaskIntoConstraints = NO;
    m_Owner = _owner;
    m_Table = [NSTableView new];
    m_Table.headerView = nil;
    m_Table.dataSource = self;
    m_Table.delegate = self;
    m_Table.target = self;
    m_Table.doubleAction = @selector(openClicked:);
    m_Table.style = NSTableViewStyleSourceList;
    [m_Table addTableColumn:[[NSTableColumn alloc] initWithIdentifier:@"Locations"]];
    m_Table.menu = [NSMenu new];
    m_Table.menu.delegate = self;
    NSScrollView *const scroll = [NSScrollView new];
    scroll.documentView = m_Table;
    scroll.hasVerticalScroller = YES;
    scroll.autohidesScrollers = YES;
    NCNavigationFolderTree *const tree = [[NCNavigationFolderTree alloc] initWithFrame:NSZeroRect];
    __weak MainWindowFilePanelState *const weak_owner = _owner;
    tree.openFolder = ^(NSURL *url) {
      MainWindowFilePanelState *const owner = weak_owner;
      PanelController *const panel = owner.activeOrLastFocusedPanelController;
      const char *const path = url.fileSystemRepresentation;
      if( panel == nil || path == nullptr )
          return;
      auto request = std::make_shared<nc::panel::DirectoryChangeRequest>();
      request->RequestedDirectory = path;
      request->VFS = nc::bootstrap::NativeVFSHostInstance().SharedPtr();
      request->InitiatedByUser = true;
      request->PerformAsynchronous = true;
      std::ignore = [panel GoToDirWithContext:request];
    };
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    tree.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:scroll];
    [self addSubview:tree];
    [NSLayoutConstraint activateConstraints:@[
        [scroll.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [scroll.topAnchor constraintEqualToAnchor:self.topAnchor],
        [scroll.heightAnchor constraintEqualToAnchor:self.heightAnchor multiplier:0.60],
        [tree.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [tree.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [tree.topAnchor constraintEqualToAnchor:scroll.bottomAnchor],
        [tree.bottomAnchor constraintEqualToAnchor:self.bottomAnchor]
    ]];
    __weak NCNavigationSidebar *const weak_self = self;
    const auto refresh = [weak_self] { dispatch_to_main_queue([weak_self] { [weak_self reloadLocations]; }); };
    if( _owner.favoriteLocationsStorage )
        m_Favorites = _owner.favoriteLocationsStorage->ObserveFavoritesChanges(refresh);
    m_Workspaces = StateConfig().Observe(g_SavedWorkspaces, refresh);
    m_Sections = StateConfig().Observe(g_SectionOrder, refresh);
    [self reloadLocations];
    return self;
}

- (void)reloadLocations
{
    m_Rows.clear();
    const auto locations = m_Owner.favoriteLocationsStorage;
    for( const auto section : SectionOrder() ) {
        switch( section ) {
            case Section::Favorites:
                m_Rows.push_back(
                    {.section = section, .heading = true, .title = "Favorites", .destination = {}, .workspace_id = {}});
                if( locations )
                    for( const auto &favorite : locations->Favorites() )
                        if( favorite.location )
                            m_Rows.push_back({.section = section,
                                              .heading = false,
                                              .title = favorite.title,
                                              .destination = favorite.location,
                                              .workspace_id = {}});
                break;
            case Section::Recent:
                m_Rows.push_back({.section = section,
                                  .heading = true,
                                  .title = "Frequent Locations",
                                  .destination = {},
                                  .workspace_id = {}});
                if( locations )
                    for( const auto &location : locations->FrecentlyUsed(12) )
                        if( location )
                            m_Rows.push_back({.section = section,
                                              .heading = false,
                                              .title = location->verbose_path,
                                              .destination = location,
                                              .workspace_id = {}});
                break;
            case Section::Workspaces: {
                m_Rows.push_back({.section = section,
                                  .heading = true,
                                  .title = "Workspaces",
                                  .destination = {},
                                  .workspace_id = {}});
                const Value saved = Workspaces();
                for( const auto &entry : saved.GetArray() ) {
                    const auto id = WorkspaceField(entry, "id");
                    const auto name = WorkspaceField(entry, "name");
                    if( !id.empty() && !name.empty() && entry.HasMember("window") && entry["window"].IsObject() )
                        m_Rows.push_back({.section = section,
                                          .heading = false,
                                          .title = std::string{name},
                                          .destination = {},
                                          .workspace_id = std::string{id}});
                }
                break;
            }
        }
    }
    [m_Table deselectAll:nil];
    [m_Table reloadData];
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *) [[maybe_unused]] _table
{
    return static_cast<NSInteger>(m_Rows.size());
}

- (BOOL)tableView:(NSTableView *) [[maybe_unused]] _table isGroupRow:(NSInteger)_row
{
    const auto index = static_cast<size_t>(_row);
    return index < m_Rows.size() && m_Rows[index].heading;
}

- (NSView *)tableView:(NSTableView *)_table
    viewForTableColumn:(NSTableColumn *) [[maybe_unused]] _column
                   row:(NSInteger)_row
{
    const auto index = static_cast<size_t>(_row);
    if( index >= m_Rows.size() )
        return nil;
    const auto &row = m_Rows[index];
    NSString *const identifier = row.heading ? @"NavigationHeading" : @"NavigationItem";
    NSTextField *label = [_table makeViewWithIdentifier:identifier owner:self];
    if( !label ) {
        label = [NSTextField labelWithString:@""];
        label.identifier = identifier;
        label.lineBreakMode = NSLineBreakByTruncatingMiddle;
        if( row.heading )
            label.font = [NSFont boldSystemFontOfSize:NSFont.smallSystemFontSize];
    }
    label.stringValue = [NSString stringWithUTF8StdString:row.title] ?: @"";
    return label;
}

- (void)openClicked:(id) [[maybe_unused]] _sender
{
    const auto index = static_cast<size_t>(m_Table.clickedRow);
    if( index >= m_Rows.size() )
        return;
    const auto row = m_Rows[index];
    if( row.destination ) {
        MainWindowFilePanelState *const owner = m_Owner;
        PanelController *const panel = owner.activeOrLastFocusedPanelController;
        if( panel == nil )
            return;
        using nc::panel::actions::AsyncPersistentLocationRestorer;
        auto restorer = AsyncPersistentLocationRestorer(
            panel, panel.vfsInstanceManager, *NCAppDelegate.me.networkConnectionsManager);
        __weak PanelController *const weak_panel = panel;
        restorer.Restore(
            row.destination->hosts_stack,
            [weak_panel, path = row.destination->hosts_stack.path](VFSHostPtr _host) {
                dispatch_to_main_queue([weak_panel, path, host = std::move(_host)] {
                    PanelController *const live_panel = weak_panel;
                    if( !live_panel )
                        return;
                    auto request = std::make_shared<nc::panel::DirectoryChangeRequest>();
                    request->RequestedDirectory = path;
                    request->VFS = host;
                    request->InitiatedByUser = true;
                    std::ignore = [live_panel GoToDirWithContext:request];
                });
            },
            nullptr);
        [owner ActivatePanelByController:panel];
    }
    else if( !row.workspace_id.empty() ) {
        const Value saved = Workspaces();
        for( const auto &entry : saved.GetArray() ) {
            if( WorkspaceField(entry, "id") != row.workspace_id || !entry.HasMember("window") )
                continue;
            NCMainWindowController *const window = [NCAppDelegate.me allocateMainWindowRestoredBySystem];
            if( ![window.filePanelsState decodeRestorableState:entry["window"]] )
                [window.filePanelsState loadDefaultPanelContent];
            [window showWindow:self];
            return;
        }
    }
}

- (void)menuNeedsUpdate:(NSMenu *)_menu
{
    [_menu removeAllItems];
    const auto index = static_cast<size_t>(m_Table.clickedRow);
    const auto add = [&](NSString *_title, SEL _action) {
        NSMenuItem *const item = [_menu addItemWithTitle:_title action:_action keyEquivalent:@""];
        item.target = self;
        return item;
    };
    add(@"Save Current Workspace…", @selector(saveWorkspace:));
    if( index >= m_Rows.size() )
        return;
    if( m_Rows[index].heading ) {
        add(@"Move Section Up", @selector(moveSection:)).tag = -1;
        add(@"Move Section Down", @selector(moveSection:)).tag = 1;
    }
    else {
        add(m_Rows[index].workspace_id.empty() ? @"Go to Location" : @"Open Workspace in New Window",
            @selector(openClicked:));
        const auto &id = m_Rows[index].workspace_id;
        if( !id.empty() ) {
            NSString *const workspace_id = [NSString stringWithUTF8StdString:id];
            add(@"Rename Saved Workspace…", @selector(renameWorkspace:)).representedObject = workspace_id;
            add(@"Delete Saved Workspace…", @selector(deleteWorkspace:)).representedObject = workspace_id;
            const auto first = std::ranges::find_if(m_Rows, [](const Row &_row) { return !_row.workspace_id.empty(); });
            const auto reverse_rows = m_Rows | std::views::reverse;
            const auto last =
                std::ranges::find_if(reverse_rows, [](const Row &_row) { return !_row.workspace_id.empty(); });
            if( first != m_Rows.begin() + index ) {
                NSMenuItem *const up = add(@"Move Workspace Up", @selector(moveWorkspace:));
                up.representedObject = workspace_id;
                up.tag = -1;
            }
            if( last.base() != m_Rows.begin() + index + 1 ) {
                NSMenuItem *const down = add(@"Move Workspace Down", @selector(moveWorkspace:));
                down.representedObject = workspace_id;
                down.tag = 1;
            }
        }
    }
}

- (void)moveWorkspace:(NSMenuItem *)_sender
{
    NSString *const represented_id = _sender.representedObject;
    if( represented_id.UTF8String == nullptr )
        return;
    Value saved = Workspaces();
    const auto id = std::string_view{represented_id.UTF8String};
    const auto entry = std::ranges::find_if(
        saved.Begin(), saved.End(), [id](const Value &_value) { return WorkspaceField(_value, "id") == id; });
    if( entry == saved.End() )
        return;
    const auto step = _sender.tag < 0 ? -1 : 1;
    for( auto offset = entry - saved.Begin() + step; offset >= 0 && offset < saved.End() - saved.Begin();
         offset += step ) {
        auto &other = *(saved.Begin() + offset);
        if( WorkspaceField(other, "id").empty() || WorkspaceField(other, "name").empty() ||
            !other.HasMember("window") || !other["window"].IsObject() )
            continue;
        entry->Swap(other);
        StateConfig().Set(g_SavedWorkspaces, saved);
        return;
    }
}

- (void)renameWorkspace:(NSMenuItem *)_sender
{
    NSString *const represented_id = _sender.representedObject;
    if( represented_id.UTF8String == nullptr || self.window == nil )
        return;
    const std::string id{represented_id.UTF8String};
    const Value saved = Workspaces();
    const auto entry = std::ranges::find_if(
        saved.Begin(), saved.End(), [&id](const Value &_value) { return WorkspaceField(_value, "id") == id; });
    if( entry == saved.End() )
        return;

    NSAlert *const prompt = [NSAlert new];
    prompt.messageText = @"Rename Saved Workspace";
    NSTextField *const name = [[NSTextField alloc] initWithFrame:NSMakeRect(0., 0., 220., 24.)];
    name.stringValue = [NSString stringWithUTF8StdString:std::string{WorkspaceField(*entry, "name")}] ?: @"";
    prompt.accessoryView = name;
    [prompt addButtonWithTitle:@"Rename"];
    [prompt addButtonWithTitle:@"Cancel"];
    [prompt.window setInitialFirstResponder:name];
    __weak NCNavigationSidebar *const weak_self = self;
    [prompt beginSheetModalForWindow:self.window
                   completionHandler:^(NSModalResponse result) {
                     if( result != NSAlertFirstButtonReturn )
                         return;
                     NSString *const title = [name.stringValue
                         stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
                     [weak_self renameWorkspaceWithID:id title:title];
                   }];
}

- (void)renameWorkspaceWithID:(const std::string &)_id title:(NSString *)_title
{
    Value saved = Workspaces();
    const auto entry = std::ranges::find_if(
        saved.Begin(), saved.End(), [&_id](const Value &_value) { return WorkspaceField(_value, "id") == _id; });
    if( entry == saved.End() )
        return;
    const char *const name = _title.UTF8String;
    if( name == nullptr || _title.length == 0 ||
        std::ranges::any_of(saved.Begin(), saved.End(), [name, &_id](const Value &_value) {
            return WorkspaceField(_value, "id") != _id && WorkspaceField(_value, "name") == name;
        }) ) {
        NSAlert *const alert = [NSAlert new];
        alert.messageText = @"Could Not Rename Workspace";
        alert.informativeText = @"Choose a unique, nonempty workspace name.";
        if( self.window )
            [alert beginSheetModalForWindow:self.window completionHandler:nil];
        return;
    }
    (*entry)["name"] = MakeStandaloneString(name);
    StateConfig().Set(g_SavedWorkspaces, saved);
}

- (void)moveSection:(NSMenuItem *)_sender
{
    const auto index = static_cast<size_t>(m_Table.clickedRow);
    if( index >= m_Rows.size() )
        return;
    auto sections = SectionOrder();
    const auto from = std::ranges::find(sections, m_Rows[index].section);
    if( from == sections.end() )
        return;
    const auto to = std::distance(sections.begin(), from) + _sender.tag;
    if( to < 0 || to >= static_cast<NSInteger>(sections.size()) )
        return;
    std::iter_swap(from, sections.begin() + to);
    Value saved{rapidjson::kArrayType};
    for( const auto section : sections )
        saved.PushBack(Value{static_cast<unsigned>(section)}, g_CrtAllocator);
    StateConfig().Set(g_SectionOrder, saved);
}

- (void)saveWorkspace:(id) [[maybe_unused]] _sender
{
    if( self.window == nil )
        return;
    NSAlert *const prompt = [NSAlert new];
    prompt.messageText = @"Save Current Workspace";
    prompt.informativeText = @"Save the current window’s tabs and selected folders under a name.";
    NSTextField *const name = [[NSTextField alloc] initWithFrame:NSMakeRect(0., 0., 220., 24.)];
    prompt.accessoryView = name;
    [prompt addButtonWithTitle:@"Save"];
    [prompt addButtonWithTitle:@"Cancel"];
    [prompt.window setInitialFirstResponder:name];
    __weak NCNavigationSidebar *const weak_self = self;
    [prompt beginSheetModalForWindow:self.window
                   completionHandler:^(NSModalResponse result) {
                     if( result != NSAlertFirstButtonReturn )
                         return;
                     NSString *const title = [name.stringValue
                         stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
                     [weak_self storeWorkspace:title];
                   }];
}

- (void)storeWorkspace:(NSString *)_title
{
    MainWindowFilePanelState *const owner = m_Owner;
    if( _title.length == 0 || _title.UTF8String == nullptr || owner == nil || self.window == nil )
        return;
    Value saved = Workspaces();
    if( saved.Size() >= g_MaxWorkspaces || std::ranges::any_of(saved.GetArray(), [_title](const Value &_entry) {
            return WorkspaceField(_entry, "name") == _title.UTF8String;
        }) ) {
        NSAlert *const alert = [NSAlert new];
        alert.messageText = @"Could Not Save Workspace";
        alert.informativeText = @"Choose a unique workspace name and keep fewer than 100 saved workspaces.";
        [alert beginSheetModalForWindow:self.window completionHandler:nil];
        return;
    }
    Value entry{rapidjson::kObjectType};
    entry.AddMember("id", MakeStandaloneString(NSUUID.UUID.UUIDString.UTF8String), g_CrtAllocator);
    entry.AddMember("name", MakeStandaloneString(_title.UTF8String), g_CrtAllocator);
    entry.AddMember("window", [owner encodeRestorableState], g_CrtAllocator);
    saved.PushBack(std::move(entry), g_CrtAllocator);
    StateConfig().Set(g_SavedWorkspaces, saved);
}

- (void)deleteWorkspace:(NSMenuItem *)_sender
{
    NSString *const represented_id = _sender.representedObject;
    if( represented_id.UTF8String == nullptr || !self.window )
        return;
    const std::string id{represented_id.UTF8String};
    NSAlert *const prompt = [NSAlert new];
    prompt.messageText = @"Delete Saved Workspace?";
    prompt.informativeText = @"This removes the saved window layout.";
    [prompt addButtonWithTitle:@"Cancel"];
    [prompt addButtonWithTitle:@"Delete Workspace"];
    [prompt beginSheetModalForWindow:self.window
                   completionHandler:^(NSModalResponse result) {
                     if( result != NSAlertSecondButtonReturn )
                         return;
                     Value saved = Workspaces();
                     const auto entry = std::ranges::find_if(saved.Begin(), saved.End(), [&id](const Value &_entry) {
                         return WorkspaceField(_entry, "id") == id;
                     });
                     if( entry == saved.End() )
                         return;
                     saved.Erase(entry);
                     StateConfig().Set(g_SavedWorkspaces, saved);
                   }];
}
@end
