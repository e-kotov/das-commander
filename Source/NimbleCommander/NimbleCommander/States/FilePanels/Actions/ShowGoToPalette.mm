// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "ShowGoToPalette.h"
#include "Helpers.h"
#include "../GoToPalette.h"
#include "../MainWindowFilePanelState.h"
#include "../PanelController.h"
#include "../PanelView.h"
#include <Base/dispatch_cpp.h>
#include <CUI/CommandPopover.h>
#include <Utility/ObjCpp.h>

using namespace nc::panel;

namespace {

// Captured when the palette opens; never redirect a delayed selection to another window or tab.
struct Target {
    __weak MainWindowFilePanelState *state;
    __weak PanelController *panel;
    __weak NSWindow *window;
    uint64_t epoch;

    [[nodiscard]] bool IsCurrent() const
    {
        MainWindowFilePanelState *const s = state;
        PanelController *const p = panel;
        NSWindow *const w = window;
        return s != nil && p != nil && w != nil && s.window == w && w.isVisible && w.isKeyWindow &&
               w.attachedSheet == nil && ([s isLeftController:p] || [s isRightController:p]) &&
               s.activePanelController == p && !p.view.isFieldEditorActive && p.navigationEpoch == epoch;
    }
};

// The normal Go To restorers run in the panel's loading queue. Only this completion may submit a directory request.
// They may finish after cancellation (notably a persistent network location); an epoch check is still necessary.
void Navigate(const go_to_palette::Destination &_destination,
              Target _target,
              NetworkConnectionsManager &_network_manager)
{
    if( !_target.IsCurrent() )
        return;

    PanelController *const panel = _target.panel;
    _target.epoch = [panel beginNavigationEpoch];
    const auto failure = [target = _target](const nc::Error &_error) {
        dispatch_to_main_queue([target, error = _error] {
            if( !nc::IsCancellation(error) && target.IsCurrent() )
                NSBeep();
        });
    };

    const auto load = [target = _target](std::string _path) {
        return [target, path = std::move(_path)](VFSHostPtr _host) {
            dispatch_to_main_queue([target, path, host = std::move(_host)] {
                if( !target.IsCurrent() )
                    return;
                if( !host ) {
                    NSBeep();
                    return;
                }
                PanelController *const panel = target.panel;
                const auto request = std::make_shared<DirectoryChangeRequest>();
                request->RequestedDirectory = path;
                request->VFS = host;
                request->PerformAsynchronous = true;
                request->InitiatedByUser = true;
                // A pending request can be submitted more than once, advancing the epoch each time. Keep its
                // actual epoch alive even when the request dies before its main-queue callback executes.
                const auto result_epoch = std::make_shared<uint64_t>(0);
                request->LoadingResultEpoch = result_epoch;
                request->LoadingResultCallback = [target, result_epoch](const std::expected<void, nc::Error> &_result) {
                    Target loading = target;
                    loading.epoch = *result_epoch;
                    if( !_result && !nc::IsCancellation(_result.error()) && loading.IsCurrent() )
                        NSBeep();
                };
                const auto result = [panel GoToDirWithContext:request];
                Target loading = target;
                loading.epoch = *result_epoch;
                if( !result && !nc::IsCancellation(result.error()) && loading.IsCurrent() )
                    NSBeep();
            });
        };
    };

    // These are the same typed restoration routes used by ShowGoToPopup. No conversion to a native path, existence
    // probe, or history write: successful panel navigation performs the usual history/frecency updates itself.
    if( const auto location = std::get_if<std::shared_ptr<const FavoriteLocationsStorage::Location>>(&_destination) ) {
        auto restorer = actions::AsyncPersistentLocationRestorer(panel, panel.vfsInstanceManager, _network_manager);
        restorer.Restore((*location)->hosts_stack, load((*location)->hosts_stack.path), failure);
    }
    else if( const auto listing = std::get_if<ListingPromise>(&_destination) ) {
        if( const auto uniform = std::get_if<ListingPromise::UniformListing>(&listing->Description()) ) {
            auto restorer = actions::AsyncVFSPromiseRestorer(panel, panel.vfsInstanceManager);
            restorer.Restore(uniform->promise, load(uniform->directory), failure);
        }
    }
}

NSString *SourceTitle(go_to_palette::Source _source)
{
    switch( _source ) {
        case go_to_palette::Source::Favorite:
            return NSLocalizedString(@"Favorites", "Go To palette section");
        case go_to_palette::Source::History:
            return NSLocalizedString(@"Panel History", "Go To palette section");
        case go_to_palette::Source::Frecent:
            return NSLocalizedString(@"Frequently Visited", "Go To palette section");
    }
    return @"";
}

NCCommandPopoverItem *Message(NSString *_text)
{
    NCCommandPopoverItem *const item = [[NCCommandPopoverItem alloc] init];
    item.title = _text;
    item.enabled = false;
    return item;
}

} // namespace

@interface NCGoToPaletteController : NSObject <NCCommandPopoverDelegate>
- (instancetype)initWithState:(MainWindowFilePanelState *)_state
                        panel:(PanelController *)_panel
                     snapshot:(go_to_palette::Snapshot)_snapshot
               networkManager:(NetworkConnectionsManager &)_network_manager;
- (void)showRelativeToRect:(NSRect)_rect ofView:(NSView *)_view;
- (void)close;
@end

static NCGoToPaletteController *g_CurrentGoToPalette = nil;

@implementation NCGoToPaletteController {
    Target m_Target;
    NetworkConnectionsManager *m_NetworkManager;
    go_to_palette::Snapshot m_Snapshot;
    NSArray<NCCommandPopoverItem *> *m_Items;
    NSArray<NCCommandPopoverItem *> *m_InitialItems;
    NCCommandPopover *m_Popover;
}

- (instancetype)initWithState:(MainWindowFilePanelState *)_state
                        panel:(PanelController *)_panel
                     snapshot:(go_to_palette::Snapshot)_snapshot
               networkManager:(NetworkConnectionsManager &)_network_manager
{
    self = [super init];
    if( self ) {
        m_Target = Target{.state = _state, .panel = _panel, .window = _state.window, .epoch = _panel.navigationEpoch};
        m_NetworkManager = &_network_manager;
        m_Snapshot = std::move(_snapshot);
        NSMutableArray<NCCommandPopoverItem *> *const items = [NSMutableArray array];
        NSMutableArray<NCCommandPopoverItem *> *const initial = [NSMutableArray array];
        std::optional<go_to_palette::Source> previous_source;
        for( size_t i = 0; i < m_Snapshot.entries.size(); ++i ) {
            const auto &entry = m_Snapshot.entries[i];
            if( previous_source != entry.source ) {
                [initial addObject:[NCCommandPopoverItem sectionHeaderWithTitle:SourceTitle(entry.source)]];
                previous_source = entry.source;
            }
            NCCommandPopoverItem *const item = [[NCCommandPopoverItem alloc] init];
            item.title = [entry.title isEqualToString:entry.path]
                             ? entry.path
                             : [NSString stringWithFormat:@"%@ — %@", entry.title, entry.path];
            item.toolTip = entry.path;
            // Intentionally no path-specific icon: NSWorkspace iconForFile: can access a volume or resolve a link.
            item.tag = static_cast<NSInteger>(i);
            item.target = self;
            item.action = @selector(onLocationChosen:);
            [items addObject:item];
            [initial addObject:item];
        }
        if( initial.count == 0 )
            [initial addObject:Message(NSLocalizedString(@"No known folders yet", "Empty Go To palette"))];
        m_Items = items;
        m_InitialItems = initial;

        m_Popover = [[NCCommandPopover alloc]
            initWithTitle:NSLocalizedString(@"Search known folders", "Go To palette search placeholder")];
        m_Popover.delegate = self;
        m_Popover.minimumTitleWidth = 480.;
        m_Popover.allowsNumericHotkeys = false;
        m_Popover.allowsSpacesInSearch = true;
        m_Popover.hoverSelectsRowsOnlyOnMovement = true;
        m_Popover.focusesSearchField = true;
        m_Popover.maximumVisibleRows = 18;
        for( NCCommandPopoverItem *item in m_InitialItems )
            [m_Popover addItem:item];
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
    if( !go_to_palette::QueryFitsBudget(_search, m_Snapshot) )
        return @[Message(NSLocalizedString(@"Search is too long; use fewer characters", "Go To palette search limit"))];
    if( command_palette::IsBlankQuery(_search) )
        return m_InitialItems;
    NSMutableArray<NCCommandPopoverItem *> *const items = [NSMutableArray array];
    for( const size_t i : go_to_palette::Rank(_search, m_Snapshot) )
        [items addObject:m_Items[i]];
    if( items.count == 0 )
        [items addObject:Message(NSLocalizedString(@"No matching known folders", "Go To palette with no matches"))];
    return items;
}

- (void)onLocationChosen:(id)_sender
{
    const auto item = nc::objc_cast<NCCommandPopoverItem>(_sender);
    if( item == nil || item.tag < 0 || static_cast<size_t>(item.tag) >= m_Snapshot.entries.size() )
        return;
    // NCCommandPopover closes before calling the action. Keep the payload, not a reference into its controller.
    const auto destination = m_Snapshot.entries[static_cast<size_t>(item.tag)].destination;
    const Target target = m_Target;
    NetworkConnectionsManager *const network_manager = m_NetworkManager;
    NSWindow *const window = target.window;
    if( window != nil && window.isVisible && !window.isKeyWindow )
        [window makeKeyWindow];
    dispatch_async(dispatch_get_main_queue(), ^{
      if( target.IsCurrent() )
          Navigate(destination, target, *network_manager);
    });
}

- (void)commandPopoverDidClose:(NCCommandPopover *) [[maybe_unused]] _popover
{
    NCGoToPaletteController *const keep_alive = self;
    if( g_CurrentGoToPalette == self )
        g_CurrentGoToPalette = nil;
    dispatch_async(dispatch_get_main_queue(), ^{
      (void)keep_alive;
    });
}

@end

namespace nc::panel::actions {

ShowGoToPalette::ShowGoToPalette(NetworkConnectionsManager &_network_manager) : m_NetworkManager(_network_manager)
{
}

bool ShowGoToPalette::Predicate(MainWindowFilePanelState *_target) const
{
    if( g_CurrentGoToPalette != nil )
        return true;
    PanelController *const panel = _target.activePanelController;
    if( panel == nil )
        return false;
    return Target{.state = _target, .panel = panel, .window = _target.window, .epoch = panel.navigationEpoch}
        .IsCurrent();
}

void ShowGoToPalette::Perform(MainWindowFilePanelState *_target, [[maybe_unused]] id _sender) const
{
    if( g_CurrentGoToPalette != nil ) {
        [g_CurrentGoToPalette close];
        return;
    }
    if( !Predicate(_target) || !_target.favoriteLocationsStorage )
        return;
    PanelController *const panel = _target.activePanelController;
    auto snapshot = go_to_palette::Collect(*_target.favoriteLocationsStorage, panel.history);
    NCGoToPaletteController *const controller = [[NCGoToPaletteController alloc] initWithState:_target
                                                                                         panel:panel
                                                                                      snapshot:std::move(snapshot)
                                                                                networkManager:m_NetworkManager];
    g_CurrentGoToPalette = controller;
    const NSRect bounds = _target.bounds;
    [controller showRelativeToRect:NSMakeRect(0., bounds.size.height - 8., bounds.size.width, 0.) ofView:_target];
}

} // namespace nc::panel::actions
