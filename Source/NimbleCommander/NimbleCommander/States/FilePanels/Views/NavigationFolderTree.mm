// Copyright (C) 2026 Das Commander contributors. Subject to GNU General Public License version 3.
#include "NavigationFolderTree.h"
#include <Base/dispatch_cpp.h>
#include <Config/RapidJSON.h>
#include <NimbleCommander/Bootstrap/Config.h>
#include <Utility/StringExtras.h>
#include <set>
#include <string>

namespace {
constexpr auto g_ExpandedFolders = "filePanel.navigationTreeExpanded";
constexpr size_t g_MaxRememberedFolders = 100;
} // namespace

@interface NCNavigationFolderNode : NSObject
@property(nonatomic, copy) NSString *title;
@property(nonatomic, strong) NSURL *url;
@property(nonatomic, copy) NSString *rootID;
@property(nonatomic, copy) NSArray<NCNavigationFolderNode *> *children;
@property(nonatomic) BOOL loading;
@end

@implementation NCNavigationFolderNode
@synthesize title;
@synthesize url;
@synthesize rootID;
@synthesize children;
@synthesize loading;
@end

@interface NCNavigationFolderTree () <NSOutlineViewDataSource, NSOutlineViewDelegate>
@end

@implementation NCNavigationFolderTree {
    NSOutlineView *m_Outline;
    NCNavigationFolderNode *m_Root;
}

@synthesize openFolder;

static std::set<std::string> RememberedFolders()
{
    const auto value = StateConfig().Get(g_ExpandedFolders);
    std::set<std::string> paths;
    if( value.IsArray() ) {
        for( const auto &entry : value.GetArray() )
            if( entry.IsString() && paths.size() < g_MaxRememberedFolders )
                paths.emplace(entry.GetString(), entry.GetStringLength());
    }
    return paths;
}

static NCNavigationFolderNode *FolderNode(NSString *_title, NSURL *_url, NSString *_rootID)
{
    NCNavigationFolderNode *const node = [NCNavigationFolderNode new];
    node.title = _title;
    node.url = _url;
    node.rootID = _rootID;
    return node;
}

static std::string NodeKey(NCNavigationFolderNode *_node)
{
    if( _node.url == nil )
        return "folders";
    const char *const root = _node.rootID.UTF8String;
    const char *const path = _node.url.fileSystemRepresentation;
    return root && path ? std::string(root) + ":" + path : std::string{};
}

- (instancetype)initWithFrame:(NSRect)_frame
{
    self = [super initWithFrame:_frame];
    if( self == nil )
        return nil;
    m_Outline = [NSOutlineView new];
    m_Outline.headerView = nil;
    m_Outline.style = NSTableViewStyleSourceList;
    m_Outline.dataSource = self;
    m_Outline.delegate = self;
    m_Outline.target = self;
    m_Outline.doubleAction = @selector(openClickedFolder:);
    [m_Outline setAccessibilityLabel:@"Folder Tree"];
    NSTableColumn *const column = [[NSTableColumn alloc] initWithIdentifier:@"Folders"];
    [m_Outline addTableColumn:column];
    m_Outline.outlineTableColumn = column;
    self.documentView = m_Outline;
    self.hasVerticalScroller = YES;
    self.autohidesScrollers = YES;

    m_Root = FolderNode(@"Folders", nil, nil);
    NSURL *const home = [NSURL fileURLWithPath:NSHomeDirectory() isDirectory:YES];
    NSURL *const computer = [NSURL fileURLWithPath:@"/" isDirectory:YES];
    m_Root.children = @[FolderNode(@"Home", home, @"home"), FolderNode(@"Computer", computer, @"computer")];
    [m_Outline reloadData];
    const auto saved = StateConfig().Get(g_ExpandedFolders);
    if( !saved.IsArray() || RememberedFolders().contains(NodeKey(m_Root)) )
        [m_Outline expandItem:m_Root];
    NSMenu *const menu = [NSMenu new];
    NSMenuItem *const refresh = [menu addItemWithTitle:@"Refresh Folder"
                                                action:@selector(refreshClickedFolder:)
                                         keyEquivalent:@""];
    refresh.target = self;
    m_Outline.menu = menu;
    return self;
}

- (NSInteger)outlineView:(NSOutlineView *) [[maybe_unused]] _outline numberOfChildrenOfItem:(id)_item
{
    NCNavigationFolderNode *const node = _item;
    if( node == nil )
        return m_Root != nil ? 1 : 0;
    return static_cast<NSInteger>(node.children.count);
}

- (id)outlineView:(NSOutlineView *) [[maybe_unused]] _outline child:(NSInteger)_index ofItem:(id)_item
{
    NCNavigationFolderNode *const node = _item;
    return node == nil ? m_Root : node.children[_index];
}

- (BOOL)outlineView:(NSOutlineView *) [[maybe_unused]] _outline isItemExpandable:(id)_item
{
    NCNavigationFolderNode *const node = _item;
    return node == m_Root || (node.url != nil && (node.children == nil || node.children.count > 0));
}

- (NSView *)outlineView:(NSOutlineView *)_outline
     viewForTableColumn:(NSTableColumn *) [[maybe_unused]] _column
                   item:(id)_item
{
    NCNavigationFolderNode *const node = _item;
    NSTextField *label = [_outline makeViewWithIdentifier:@"FolderTreeName" owner:self];
    if( label == nil ) {
        label = [NSTextField labelWithString:@""];
        label.identifier = @"FolderTreeName";
        label.lineBreakMode = NSLineBreakByTruncatingMiddle;
    }
    label.stringValue = node.title;
    label.toolTip = node.url.path;
    return label;
}

- (BOOL)outlineView:(NSOutlineView *) [[maybe_unused]] _outline shouldSelectItem:(id)_item
{
    return static_cast<NCNavigationFolderNode *>(_item).url != nil;
}

- (void)openClickedFolder:(id) [[maybe_unused]] _sender
{
    const NSInteger row = m_Outline.clickedRow;
    if( row < 0 )
        return;
    NCNavigationFolderNode *const node = [m_Outline itemAtRow:row];
    if( node.url != nil && self.openFolder )
        self.openFolder(node.url);
}

- (void)restoreChildrenOfNode:(NCNavigationFolderNode *)_node
{
    if( ![m_Outline isItemExpanded:_node] )
        return;
    const auto paths = RememberedFolders();
    for( NCNavigationFolderNode *child in _node.children )
        if( paths.contains(NodeKey(child)) )
            [m_Outline expandItem:child];
}

- (void)rememberNode:(NCNavigationFolderNode *)_node expanded:(BOOL)_expanded
{
    const auto path = NodeKey(_node);
    if( path.empty() )
        return;
    auto paths = RememberedFolders();
    if( _expanded ) {
        if( paths.size() >= g_MaxRememberedFolders || !paths.insert(path).second )
            return;
    }
    else if( paths.erase(path) == 0 ) {
        return;
    }
    nc::config::Value saved{rapidjson::kArrayType};
    for( const auto &entry : paths )
        saved.PushBack(nc::config::MakeStandaloneString(entry), nc::config::g_CrtAllocator);
    StateConfig().Set(g_ExpandedFolders, saved);
}

- (void)outlineViewItemDidExpand:(NSNotification *)_notification
{
    NCNavigationFolderNode *const node = _notification.userInfo[@"NSObject"];
    if( node == nil )
        return;
    [self rememberNode:node expanded:YES];
    if( node.children == nil )
        [self loadFoldersForNode:node];
    else
        [self restoreChildrenOfNode:node];
}

- (void)outlineViewItemDidCollapse:(NSNotification *)_notification
{
    if( NCNavigationFolderNode *const node = _notification.userInfo[@"NSObject"] )
        [self rememberNode:node expanded:NO];
}

- (void)refreshClickedFolder:(id) [[maybe_unused]] _sender
{
    if( m_Outline.clickedRow < 0 )
        return;
    NCNavigationFolderNode *const node = [m_Outline itemAtRow:m_Outline.clickedRow];
    if( node.url != nil ) {
        [self loadFoldersForNode:node];
        [m_Outline expandItem:node];
    }
}

- (void)loadFoldersForNode:(NCNavigationFolderNode *)_node
{
    if( _node.url == nil || _node.loading )
        return;
    _node.loading = YES;
    if( _node.children == nil ) {
        _node.children = @[FolderNode(@"Loading…", nil, nil)];
        [m_Outline reloadItem:_node reloadChildren:YES];
    }

    NSURL *const parent = _node.url;
    NSString *const root_id = _node.rootID;
    __weak NCNavigationFolderTree *const weak_self = self;
    __weak NCNavigationFolderNode *const weak_node = _node;
    dispatch_to_background([parent, root_id, weak_self, weak_node] {
        @autoreleasepool {
            NSArray<NSURLResourceKey> *const keys =
                @[NSURLIsDirectoryKey, NSURLIsSymbolicLinkKey, NSURLIsPackageKey, NSURLLocalizedNameKey];
            NSError *error = nil;
            NSArray<NSURL *> *const urls =
                [NSFileManager.defaultManager contentsOfDirectoryAtURL:parent
                                            includingPropertiesForKeys:keys
                                                               options:NSDirectoryEnumerationSkipsHiddenFiles
                                                                 error:&error];
            NSMutableArray<NCNavigationFolderNode *> *const children = [NSMutableArray new];
            for( NSURL *url in urls ) {
                NSDictionary *const values = [url resourceValuesForKeys:keys error:nil];
                if( [values[NSURLIsDirectoryKey] boolValue] && ![values[NSURLIsSymbolicLinkKey] boolValue] &&
                    ![values[NSURLIsPackageKey] boolValue] ) {
                    NSString *const title = values[NSURLLocalizedNameKey] ?: url.lastPathComponent;
                    [children addObject:FolderNode(title, url, root_id)];
                }
            }
            [children
                sortUsingComparator:^NSComparisonResult(NCNavigationFolderNode *left, NCNavigationFolderNode *right) {
                  return [left.title localizedStandardCompare:right.title];
                }];
            if( error )
                [children addObject:FolderNode(@"Folder Unavailable", nil, nil)];
            dispatch_to_main_queue([weak_self, weak_node, children] {
                NCNavigationFolderTree *const tree = weak_self;
                NCNavigationFolderNode *const node = weak_node;
                if( !tree || !node )
                    return;
                node.loading = NO;
                node.children = children;
                [tree->m_Outline reloadItem:node reloadChildren:YES];
                [tree restoreChildrenOfNode:node];
            });
        }
    });
}
@end
