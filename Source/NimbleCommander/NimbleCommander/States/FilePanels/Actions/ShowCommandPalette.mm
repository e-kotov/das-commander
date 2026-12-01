// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "ShowCommandPalette.h"
#include "../CommandPalette.h"
#include "../MainWindowFilePanelState.h"
#include <CUI/CommandPopover.h>
#include <Utility/ActionsShortcutsManager.h>
#include <Utility/NSMenu+Hierarchical.h>
#include <Utility/ObjCpp.h>

#include <vector>

using namespace nc::panel::command_palette;

@interface NCCommandPaletteController : NSObject <NCCommandPopoverDelegate>

- (instancetype)initWithWindow:(NSWindow *)_window
                      commands:(std::vector<MenuCommand>)_commands
              shortcutsManager:(const nc::utility::ActionsShortcutsManager &)_shortcuts_manager;

- (void)showRelativeToRect:(NSRect)_rect ofView:(NSView *)_view;

- (void)close;

@end

// The palette being shown, kept alive until it closes.
static NCCommandPaletteController *g_CurrentPalette = nil;

// The commands run from the palette during this session, the most recent first.
[[clang::no_destroy]] static RecentCommands g_RecentCommands;

// The tag of the Help > Debug submenu, which is hidden unless Option is held (see NCHelpMenuDelegate).
static constexpr NSInteger g_DebugSubmenuTag = 17'020;

static void RunMenuItem(NSMenuItem *_item, NSWindow *_window)
{
    // The window the palette was opened for must be key again, so that the action goes through the same responder
    // chain as it would from the menu, e.g. to the focused panel.
    if( _window == nil || !_window.isVisible || !_window.isKeyWindow ) {
        NSBeep();
        return;
    }

    NSMenu *const menu = _item.menu;
    const NSInteger index = menu ? [menu indexOfItem:_item] : -1;
    if( index < 0 ) {
        NSBeep(); // the item was removed from its menu meanwhile
        return;
    }

    // Validate again, the state might have changed since the palette was opened.
    [menu update];
    if( !_item.enabled ) {
        NSBeep();
        return;
    }

    [menu performActionForItemAtIndex:index];
}

@implementation NCCommandPaletteController {
    __weak NSWindow *m_Window;
    std::vector<MenuCommand> m_Commands;
    std::vector<Candidate> m_Candidates;
    NSArray<NCCommandPopoverItem *> *m_Items; // one per command, same indices
    NCCommandPopover *m_Popover;
}

- (instancetype)initWithWindow:(NSWindow *)_window
                      commands:(std::vector<MenuCommand>)_commands
              shortcutsManager:(const nc::utility::ActionsShortcutsManager &)_shortcuts_manager
{
    self = [super init];
    if( self ) {
        m_Window = _window;
        m_Commands = std::move(_commands);

        NSMutableArray<NCCommandPopoverItem *> *const items = [NSMutableArray arrayWithCapacity:m_Commands.size()];
        m_Candidates.reserve(m_Commands.size());
        for( size_t idx = 0; idx < m_Commands.size(); ++idx ) {
            const MenuCommand &command = m_Commands[idx];
            m_Candidates.emplace_back(command.item.title, command.path, command.enabled);

            NCCommandPopoverItem *const item = [[NCCommandPopoverItem alloc] init];
            item.title = command.path;
            item.shortcut = ShortcutTitle(command.item, &_shortcuts_manager);
            item.enabled = command.enabled;
            item.toolTip = command.item.toolTip;
            item.target = self;
            item.action = @selector(onCommandChosen:);
            item.tag = static_cast<NSInteger>(idx);
            [items addObject:item];
        }
        m_Items = items;

        m_Popover = [[NCCommandPopover alloc]
            initWithTitle:NSLocalizedString(@"Search commands",
                                            "Placeholder of the search field in the command palette")];
        m_Popover.delegate = self;
        m_Popover.allowsNumericHotkeys = false;
        m_Popover.allowsSpacesInSearch = true;
        m_Popover.maximumVisibleRows = 18;

        const EmptyQueryOrder order = OrderForEmptyQuery(m_Candidates, g_RecentCommands);
        if( !order.recent.empty() ) {
            [m_Popover addItem:[NCCommandPopoverItem
                                   sectionHeaderWithTitle:NSLocalizedString(
                                                              @"Recently Used",
                                                              "Section of the command palette with the recently used "
                                                              "commands")]];
            for( const size_t idx : order.recent )
                [m_Popover addItem:m_Items[idx]];
            [m_Popover
                addItem:[NCCommandPopoverItem
                            sectionHeaderWithTitle:NSLocalizedString(
                                                       @"All Commands",
                                                       "Section of the command palette with the other commands")]];
        }
        for( const size_t idx : order.others )
            [m_Popover addItem:m_Items[idx]];
    }
    return self;
}

- (void)showRelativeToRect:(NSRect)_rect ofView:(NSView *)_view
{
    [m_Popover showRelativeToRect:_rect ofView:_view alignment:NCCommandPopoverAlignment::Center];
}

- (void)close
{
    [m_Popover close];
}

- (NSArray<NCCommandPopoverItem *> *)commandPopover:(NCCommandPopover *) [[maybe_unused]] _popover
                               itemsForSearchString:(NSString *)_search
{
    const std::vector<size_t> ranked = Rank(_search, m_Candidates);
    NSMutableArray<NCCommandPopoverItem *> *const items = [NSMutableArray arrayWithCapacity:ranked.size()];
    for( const size_t idx : ranked )
        [items addObject:m_Items[idx]];
    return items;
}

- (void)commandPopoverDidClose:(NCCommandPopover *) [[maybe_unused]] _popover
{
    // The popover is still in the middle of closing, keep it and this controller alive until it's done.
    NCCommandPaletteController *const keep_alive = self;
    if( g_CurrentPalette == self )
        g_CurrentPalette = nil;
    dispatch_async(dispatch_get_main_queue(), ^{
      (void)keep_alive;
    });
}

- (void)onCommandChosen:(id)_sender
{
    const auto popover_item = nc::objc_cast<NCCommandPopoverItem>(_sender);
    if( popover_item == nil || popover_item.tag < 0 || static_cast<size_t>(popover_item.tag) >= m_Commands.size() )
        return;
    const size_t idx = static_cast<size_t>(popover_item.tag);
    g_RecentCommands.Add(m_Candidates[idx].key);

    // The popover is closed by now. Give the key status back to the window the palette was opened for and run the
    // command on the next run loop cycle, once the popover window is gone.
    NSWindow *const window = m_Window;
    if( window != nil && window.isVisible && !window.isKeyWindow )
        [window makeKeyWindow];
    NSMenuItem *const menu_item = m_Commands[idx].item;
    dispatch_async(dispatch_get_main_queue(), ^{
      RunMenuItem(menu_item, window);
    });
}

@end

namespace nc::panel::actions {

ShowCommandPalette::ShowCommandPalette(const nc::utility::ActionsShortcutsManager &_shortcuts_manager)
    : m_ShortcutsManager(_shortcuts_manager)
{
}

void ShowCommandPalette::Perform(MainWindowFilePanelState *_target, [[maybe_unused]] id _sender) const
{
    if( g_CurrentPalette != nil ) {
        [g_CurrentPalette close];
        return;
    }

    NSWindow *const window = _target.window;
    NSMenu *const main_menu = NSApp.mainMenu;
    if( window == nil || main_menu == nil )
        return;

    std::vector<NSMenu *> excluded_menus;
    if( NSMenu *const services = NSApp.servicesMenu )
        excluded_menus.push_back(services);

    // The holder items are excluded rather than their submenus: validating the Open With items replaces their
    // submenus with new ones (see OpenFileWithSubmenu::ValidateMenuItem()).
    std::vector<NSMenuItem *> excluded_items;
    const auto exclude_tag = [&](NSInteger _tag) {
        if( NSMenuItem *const item = [main_menu itemWithTagHierarchical:_tag] )
            excluded_items.push_back(item);
    };
    // The Open With submenus are filled on the fly for the current selection, and the palette skips its own item.
    for( const char *action :
         {"menu.file.open_with_submenu", "menu.file.always_open_with_submenu", "menu.command.command_palette"} )
        if( const auto tag = m_ShortcutsManager.TagFromAction(action) )
            exclude_tag(*tag);
    exclude_tag(g_DebugSubmenuTag);

    // The palette's window is not key yet, so the validation goes through the responder chain of the main window.
    std::vector<MenuCommand> commands = CollectMenuCommands(
        main_menu,
        CollectOptions{.excluded_menus = excluded_menus, .excluded_items = excluded_items, .validate = true});
    if( commands.empty() ) {
        NSBeep();
        return;
    }

    NCCommandPaletteController *const palette = [[NCCommandPaletteController alloc] initWithWindow:window
                                                                                          commands:std::move(commands)
                                                                                  shortcutsManager:m_ShortcutsManager];
    g_CurrentPalette = palette;
    const NSRect bounds = _target.bounds;
    [palette showRelativeToRect:NSMakeRect(0., bounds.size.height - 8., bounds.size.width, 0.) ofView:_target];
}

} // namespace nc::panel::actions
