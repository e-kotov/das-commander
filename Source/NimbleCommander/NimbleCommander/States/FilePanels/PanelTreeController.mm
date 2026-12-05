// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "PanelTreeController.h"
#include "PanelController.h"
#include "PanelView.h"
#include "PanelViewLayoutSupport.h"
#include <Panel/PanelData.h>
#include <Panel/Log.h>
#include <Utility/ActionsShortcutsManager.h>
#include <NimbleCommander/Bootstrap/AppDelegate.h>
#include <Utility/ActionShortcut.h>
#include <Base/dispatch_cpp.h>
#include <atomic>
#include <map>
#include <memory>
#include <variant>

using namespace nc::panel;
using nc::panel::data::TreeCommand;
using nc::panel::data::TreeKey;

namespace {

struct KeyTags {
    int left = -1;
    int right = -1;
    int expand_all = -1;
    int collapse_all = -1;
};

} // namespace

@implementation NCPanelTreeController {
    __weak PanelController *m_Panel;
    const nc::utility::ActionsShortcutsManager *m_Shortcuts;
    KeyTags m_Tags;

    // Bumped by every request; a background build only installs its listing when it is still the
    // latest one, and when the panel still shows the same directory.
    std::shared_ptr<std::atomic<uint64_t>> m_Generation;

    // The expanded folders as last requested; differs from the installed ones while a build runs.
    std::vector<std::string> m_Requested;

    dispatch_queue_t m_Queue;
    std::map<std::string, nc::vfs::HostDirObservationTicket, std::less<>> m_Watchers;
    bool m_RefreshScheduled;
}

- (instancetype)initWithPanel:(PanelController *)_panel
{
    self = [super init];
    if( self ) {
        m_Panel = _panel;
        NCAppDelegate *const app = NCAppDelegate.me;
        m_Shortcuts = app ? &app.actionsShortcutsManager : nullptr;
        m_Generation = std::make_shared<std::atomic<uint64_t>>(0);
        m_Queue = dispatch_queue_create("com.das-commander.panel-tree", DISPATCH_QUEUE_SERIAL);
        m_RefreshScheduled = false;
        if( m_Shortcuts ) {
            m_Tags.left = m_Shortcuts->TagFromAction("panel.move_left").value_or(-1);
            m_Tags.right = m_Shortcuts->TagFromAction("panel.move_right").value_or(-1);
            m_Tags.expand_all = m_Shortcuts->TagFromAction("panel.expand_folder_and_subfolders").value_or(-1);
            m_Tags.collapse_all = m_Shortcuts->TagFromAction("panel.collapse_enclosing_folder").value_or(-1);
        }
    }
    return self;
}

- (void)dealloc
{
    ++*m_Generation; // stops a build that is still running
}

- (bool)enabled
{
    PanelController *const panel = m_Panel;
    return panel && panel.data.Tree().enabled;
}

- (bool)isListPresentation
{
    PanelController *const panel = m_Panel;
    return panel && std::holds_alternative<PanelListViewColumnsLayout>(panel.view.presentationLayout);
}

- (bool)isActive
{
    PanelController *const panel = m_Panel;
    if( !panel )
        return false;
    const auto &data = panel.data;
    return data.Tree().enabled && data.Type() == data::Model::PanelType::Directory && !data.Tree().root.empty() &&
           !panel.isFlatView && self.isListPresentation;
}

- (void)setEnabled:(bool)_enabled
{
    PanelController *const panel = m_Panel;
    if( !panel || panel.data.Tree().enabled == _enabled )
        return;
    if( !_enabled )
        [self collapseEverything];
    [panel changeDataOptions:[=](data::Model &_data) { _data.SetTreeEnabled(_enabled); }];
    [panel markRestorableStateAsInvalid];
}

// MARK: - Keys

- (std::optional<TreeKey>)treeKeyForEvent:(NSEvent *)_event
{
    if( !m_Shortcuts )
        return std::nullopt;
    using nc::utility::ActionShortcut;
    const auto shortcut = ActionShortcut(ActionShortcut::EventData(_event));
    const std::array tags{m_Tags.left, m_Tags.right, m_Tags.expand_all, m_Tags.collapse_all};
    const auto tag = m_Shortcuts->FirstOfActionTagsFromShortcut(tags, shortcut);
    if( !tag )
        return std::nullopt;
    if( *tag == m_Tags.right )
        return TreeKey::Right;
    if( *tag == m_Tags.left )
        return TreeKey::Left;
    if( *tag == m_Tags.expand_all )
        return TreeKey::ExpandAll;
    if( *tag == m_Tags.collapse_all )
        return TreeKey::CollapseAll;
    return std::nullopt;
}

- (int)bidForHandlingKeyDown:(NSEvent *)_event forPanelView:(PanelView *) [[maybe_unused]] _panel_view
{
    // Shift-Left and Shift-Right keep selecting a column's worth of entries; a shortcut with Shift
    // doesn't match the plain Left and Right above.
    if( !self.isActive || ![self treeKeyForEvent:_event] )
        return view::BiddingPriority::Skip;
    // Low: an active quick search keeps its own use of the arrows, and an action bound to the same
    // keys in Settings wins; the plain column movement only runs when nobody bids at all.
    return view::BiddingPriority::Low;
}

- (void)handleKeyDown:(NSEvent *)_event forPanelView:(PanelView *) [[maybe_unused]] _panel_view
{
    PanelController *const panel = m_Panel;
    const auto key = [self treeKeyForEvent:_event];
    if( !panel || !key )
        return;
    if( panel.isLoadingListing )
        return; // a new directory is on its way
    [self performCommand:data::TreeCommandForKey(panel.data, panel.view.curpos, *key)];
}

- (void)toggleItemAtSortPosition:(int)_position all:(bool)_all
{
    PanelController *const panel = m_Panel;
    if( !panel || !self.isActive || panel.isLoadingListing )
        return;
    [self performCommand:data::TreeCommandForDisclosureClick(panel.data, _position, _all)];
}

- (void)performCommand:(const TreeCommand &)_command
{
    PanelController *const panel = m_Panel;
    if( !panel )
        return;
    switch( _command.kind ) {
        case TreeCommand::Kind::None:
            return;
        case TreeCommand::Kind::Focus:
            panel.view.curpos = _command.position;
            return;
        case TreeCommand::Kind::Expand:
            m_Requested = data::TreeExpandedWith([self requested], _command.directory);
            [self buildWithExpandAll:std::vector<std::string> {} force:false];
            return;
        case TreeCommand::Kind::ExpandAll:
            m_Requested = data::TreeExpandedWith([self requested], _command.directory);
            [self buildWithExpandAll:std::vector<std::string>{_command.directory} force:false];
            return;
        case TreeCommand::Kind::Collapse:
            [self collapse:_command.directory];
            return;
    }
}

// MARK: - Building

// The expanded folders that the next build starts from.
- (std::vector<std::string>)requested
{
    PanelController *const panel = m_Panel;
    if( m_Requested.empty() && panel )
        return panel.data.Tree().expanded;
    return m_Requested;
}

- (void)buildWithExpandAll:(std::vector<std::string>)_expand_all force:(bool)_force
{
    PanelController *const panel = m_Panel;
    if( !panel )
        return;
    const VFSHostPtr host = panel.vfs;
    const std::string root = panel.data.Tree().root;
    if( !host || root.empty() )
        return;

    const auto generation = m_Generation;
    const uint64_t my_generation = ++*generation;
    const std::vector<std::string> expanded = m_Requested;
    const unsigned long flags = panel.vfsFetchingFlags | (_force ? VFSFlags::F_ForceRefresh : 0);
    __weak NCPanelTreeController *weak_self = self;
    dispatch_async(m_Queue, [=] {
        if( generation->load() != my_generation )
            return; // superseded before it started
        const auto cancelled = [&] { return generation->load() != my_generation; };
        auto built = data::BuildTreeListing(*host, root, expanded, _expand_all, flags, cancelled);
        dispatch_to_main_queue([=, built = std::move(built)] {
            NCPanelTreeController *const me = weak_self;
            if( !me || generation->load() != my_generation )
                return;
            [me install:built root:root host:host];
        });
    });
}

- (void)install:(const std::expected<data::TreeBuildResult, nc::Error> &)_built
           root:(const std::string &)_root
           host:(const VFSHostPtr &)_host
{
    PanelController *const panel = m_Panel;
    if( !panel || !self.isActive || panel.isLoadingListing || panel.data.Tree().root != _root || panel.vfs != _host ) {
        m_Requested.clear();
        return; // the panel has moved on
    }
    if( !_built ) {
        Log::Warn("Failed to list the expanded folders of '{}': {}", _root, _built.error());
        m_Requested.clear();
        if( panel.data.IsTreeComposed() )
            [self collapseEverything];
        [panel refreshPanel]; // the plain path takes care of a directory that is gone
        return;
    }
    if( _built->truncated )
        Log::Info("Expanding everything inside a folder of '{}' stopped at the limit", _root);
    [panel installTreeListing:_built->listing expanded:_built->expanded];
    m_Requested.clear();
    [self updateWatchers];
}

- (void)collapse:(const std::string &)_directory
{
    PanelController *const panel = m_Panel;
    if( !panel )
        return;
    const auto &tree = panel.data.Tree();
    const auto pending = data::TreeExpandedWithout([self requested], _directory);
    if( tree.IsExpanded(_directory) && panel.data.IsTreeComposed() ) {
        // collapsing needs no filesystem access - just drop the folder's contents
        const auto remaining = data::TreeExpandedWithout(tree.expanded, _directory);
        const auto listing = data::TreeListingWithout(panel.data.ListingPtr(), tree.root, remaining);
        ++*m_Generation; // a build in flight is based on the old state
        [panel installTreeListing:listing expanded:remaining];
        [self updateWatchers];
    }
    if( pending != panel.data.Tree().expanded ) {
        // other folders were requested meanwhile - build them on top of the collapsed state
        m_Requested = pending;
        [self buildWithExpandAll:std::vector<std::string> {} force:false];
    }
    else {
        m_Requested.clear();
    }
}

- (void)collapseEverything
{
    PanelController *const panel = m_Panel;
    ++*m_Generation;
    m_Requested.clear();
    if( panel && panel.data.IsTreeComposed() ) {
        const auto listing =
            data::TreeListingWithout(panel.data.ListingPtr(), panel.data.Tree().root, std::vector<std::string>{});
        [panel installTreeListing:listing expanded:std::vector<std::string>{}];
    }
    m_Watchers.clear();
}

- (void)refreshDiscardingCaches:(bool)_force
{
    PanelController *const panel = m_Panel;
    if( !panel || !panel.data.IsTreeComposed() )
        return;
    if( m_Requested.empty() )
        m_Requested = panel.data.Tree().expanded;
    [self buildWithExpandAll:std::vector<std::string> {} force:_force];
}

- (void)panelPathChanged
{
    ++*m_Generation;
    m_Requested.clear();
    m_Watchers.clear();
}

- (void)presentationChanged
{
    if( !self.isListPresentation )
        [self collapseEverything]; // also drops a build that is still running
}

// MARK: - Watching

// Each FSEvents watch is a separate stream, so only so many expanded folders are watched - the
// shallowest ones. The root is watched by the panel controller itself.
static constexpr size_t g_MaxWatchedFolders = 128;

- (void)updateWatchers
{
    PanelController *const panel = m_Panel;
    if( !panel || !panel.data.IsTreeComposed() ) {
        m_Watchers.clear();
        return;
    }
    const auto &tree = panel.data.Tree();
    std::vector<std::string> watched = tree.expanded;
    if( watched.size() > g_MaxWatchedFolders ) {
        std::ranges::stable_sort(watched, [&](const std::string &_a, const std::string &_b) {
            return data::TreeDepth(tree.root, _a) < data::TreeDepth(tree.root, _b);
        });
        watched.resize(g_MaxWatchedFolders);
        std::ranges::sort(watched);
    }
    std::erase_if(m_Watchers,
                  [&](const auto &_watcher) { return !std::ranges::binary_search(watched, _watcher.first); });
    const VFSHostPtr host = panel.vfs;
    if( !host )
        return;
    __weak NCPanelTreeController *weak_self = self;
    for( const auto &directory : watched ) {
        if( m_Watchers.contains(directory) )
            continue;
        auto ticket = host->ObserveDirectoryChanges(directory, [weak_self, directory] {
            dispatch_to_main_queue([weak_self, directory] {
                if( NCPanelTreeController *const me = weak_self )
                    [me folderChanged:directory];
            });
        });
        m_Watchers.emplace(directory, std::move(ticket));
    }
}

- (void)folderChanged:(const std::string &)_directory
{
    PanelController *const panel = m_Panel;
    if( !panel || !panel.data.IsTreeComposed() || !panel.data.Tree().IsExpanded(_directory) )
        return;
    if( m_RefreshScheduled )
        return;
    // coalesce a burst of changes, like a bulk copy into an expanded folder, into one refresh
    m_RefreshScheduled = true;
    __weak NCPanelTreeController *weak_self = self;
    dispatch_to_main_queue_after(std::chrono::milliseconds{100}, [weak_self] {
        NCPanelTreeController *const me = weak_self;
        if( !me )
            return;
        me->m_RefreshScheduled = false;
        if( PanelController *const p = me->m_Panel )
            [p refreshPanel];
    });
}

@end
