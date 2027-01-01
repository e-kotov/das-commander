#import "NCPanelPathBarController.h"

#import "NCPanelPathBarView.h"
#include "NCPanelPathBarPresentation.h"
#include <Utility/ObjCpp.h>
#include <Utility/StringExtras.h>
#include <utility>

using namespace nc::panel;

static std::vector<PanelHeaderBreadcrumb> NCPlainPathBreadcrumbs(NSString *path)
{
    PanelHeaderBreadcrumb breadcrumb;
    breadcrumb.label = path ?: @"";
    breadcrumb.is_current_directory = true;
    return {breadcrumb};
}

static NSString *NCPathDisplayStringForSelection(NSString *display_path)
{
    if( display_path.length <= 1 )
        return display_path ?: @"";
    if( [display_path hasSuffix:@"/"] )
        return [display_path substringToIndex:display_path.length - 1];
    return display_path;
}

@interface NCPanelPathBarController ()
- (void)setPlainDisplayPath:(NSString *)displayPath;
- (void)setDisplayPath:(NSString *)displayPath directoryContext:(const PanelPathContext &)directoryContext;
- (void)refreshPathBarContent;
- (void)beginFullPathSelection;
- (void)endFullPathSelectionUI;
- (void)removeOutsideClickMonitorIfNeeded;
- (void)handleOutsideMouseDownWhileFullPathSelection:(NSEvent *)event;
- (nullable NSString *)posixPathForContextMenuAtPoint:(NSPoint)pointInBreadcrumbsCoords;
- (NSMenu *)contextMenuForPOSIXPath:(NSString *)path;
- (void)handleContextMenuItem:(NSMenuItem *)item;
- (void)activateOwningPanelIfNeeded;
@end

@implementation NCPanelPathBarController {
    NCPanelPathBarView *m_View;
    std::vector<PanelHeaderBreadcrumb> m_Breadcrumbs;
    NSString *m_PlainPath;
    bool m_IsNativeFS;
    NSString *m_FullPathForSelection;
    NSString *m_POSIXPathForActions;
    id m_OutsideClickMonitor;
    NSFont *m_Font;
    NSColor *m_TextColor;
    NSColor *m_SeparatorColor;
    NSColor *m_HoverFillColor;
    double m_HoverPadX;
    double m_HoverPadY;
    unsigned m_HoverCornerRadius;
    double m_SeparatorVerticalNudgeCoefficient;
    uint64_t m_EditNavigationGeneration;
    nc::panel::PathBarNavigationCancel m_PendingEditCancel;
    bool m_PendingEditInFlight;
}

@synthesize defaultResponder;
@synthesize directoryContextProvider = _directoryContextProvider;
@synthesize pathEditContextProvider = _pathEditContextProvider;
@synthesize navigateToVFSPathCallback = _navigateToVFSPathCallback;
@synthesize navigateFromPathEditCallback = _navigateFromPathEditCallback;
@synthesize contextMenuAction = _contextMenuAction;
@synthesize externalTerminalMenuTitleProvider = _externalTerminalMenuTitleProvider;
@synthesize fullPathSelectionActive = _fullPathSelectionActive;

- (instancetype)init
{
    self = [super init];
    if( self ) {
        m_View = [[NCPanelPathBarView alloc] initWithFrame:NSZeroRect];
        _fullPathSelectionActive = false;
        m_HoverPadX = 0;
        m_HoverPadY = 0;
        m_HoverCornerRadius = 0;
        m_SeparatorVerticalNudgeCoefficient = 0.;
        m_EditNavigationGeneration = 0;
        m_PendingEditInFlight = false;

        __weak NCPanelPathBarController *weak_self = self;
        m_View.onCancelFullPathSelection = ^{
          if( NCPanelPathBarController *const controller = weak_self )
              [controller cancelFullPathSelectionIfActive];
        };
        // Focus moved elsewhere (keyboard shortcut, another panel, the terminal...): leave the selection mode but
        // don't take the focus back.
        m_View.onFullPathTextResigned = ^{
          NCPanelPathBarController *const controller = weak_self;
          if( controller && controller.fullPathSelectionActive )
              [controller endFullPathSelectionUI];
        };

        __weak NCPanelBreadcrumbsView *weak_breadcrumbs = m_View.breadcrumbsView;
        m_View.breadcrumbsView.menuForEventBlock = ^NSMenu *(NSEvent *event) {
          NCPanelPathBarController *const controller = weak_self;
          NCPanelBreadcrumbsView *const breadcrumbs = weak_breadcrumbs;
          if( controller == nil || breadcrumbs == nil || !controller.contextMenuAction )
              return nil;
          const NSPoint point = [breadcrumbs convertPoint:event.locationInWindow fromView:nil];
          NSString *const path = [controller posixPathForContextMenuAtPoint:point];
          if( path.length == 0 )
              return nil;
          return [controller contextMenuForPOSIXPath:path];
        };
    }
    return self;
}

- (NSView *)view
{
    return m_View;
}

- (void)dealloc
{
    [self removeOutsideClickMonitorIfNeeded];
    if( auto cancel = std::exchange(m_PendingEditCancel, nullptr) )
        cancel();
}

- (void)applyTheme:(const HeaderTheme &)theme active:(bool)active
{
    m_Font = theme.Font();
    m_TextColor = active ? theme.ActiveTextColor() : theme.TextColor();
    m_SeparatorColor = theme.PathSeparatorColor();
    m_HoverFillColor = theme.PathAccentColor();
    m_HoverPadX = theme.PathHoverPadX();
    m_HoverPadY = theme.PathHoverPadY();
    m_HoverCornerRadius = theme.PathHoverCornerRadius();
    m_SeparatorVerticalNudgeCoefficient = theme.PathSeparatorVerticalNudgeCoefficient();

    m_View.pathTextView.font = m_Font;
    if( self.pathEditingActive ) {
        [m_View.editView applyFont:m_Font];
        return;
    }
    if( self.fullPathSelectionActive ) {
        m_View.pathTextView.textColor = m_TextColor;
        [m_View syncPathTextViewVerticalAlignmentWithFont:m_Font];
    }
    else {
        [self refreshPathBarContent];
    }
}

- (void)setDisplayPath:(NSString *)displayPath
{
    if( self.directoryContextProvider ) {
        const auto directory_context = self.directoryContextProvider();
        if( directory_context.has_value() ) {
            [self setDisplayPath:displayPath directoryContext:*directory_context];
            return;
        }
    }
    [self setPlainDisplayPath:displayPath];
}

// Leaves the full-path selection because the displayed path is about to change. The panel gets the keyboard
// focus back if the selection had it; the caller rebuilds the bar.
- (void)leaveFullPathSelectionForNewPath
{
    if( !self.fullPathSelectionActive )
        return;
    [self removeOutsideClickMonitorIfNeeded];
    _fullPathSelectionActive = false;
    // Hand the focus over before the text view is hidden: hiding it makes AppKit resign it on its own and move
    // the focus elsewhere.
    if( m_View.window != nil && m_View.window.firstResponder == m_View.pathTextView && self.defaultResponder != nil )
        [m_View.window makeFirstResponder:self.defaultResponder];
    [m_View exitFullPathSelection];
}

- (void)setPlainDisplayPath:(NSString *)displayPath
{
    [m_View.breadcrumbsView cancelPendingEmptySpaceClick];
    [self leavePathEditingForNewPath];
    [self leaveFullPathSelectionForNewPath];
    m_Breadcrumbs.clear();
    m_FullPathForSelection = nil;
    m_POSIXPathForActions = nil;
    m_PlainPath = [displayPath copy] ?: @"";
    m_IsNativeFS = false;
    [self refreshPathBarContent];
}

- (void)setDisplayPath:(NSString *)displayPath directoryContext:(const PanelPathContext &)directoryContext
{
    [m_View.breadcrumbsView cancelPendingEmptySpaceClick];
    [self leavePathEditingForNewPath];
    [self leaveFullPathSelectionForNewPath];
    const auto breadcrumbs = BuildPanelHeaderBreadcrumbs(directoryContext);
    if( breadcrumbs.empty() ) {
        [self setPlainDisplayPath:displayPath];
        return;
    }

    m_Breadcrumbs = breadcrumbs;
    m_FullPathForSelection = [NCPathDisplayStringForSelection(displayPath) copy];
    const auto posix_path = NormalizePanelHeaderPOSIXPathForActions(directoryContext.posix_path);
    m_POSIXPathForActions = [NSString stringWithUTF8StdString:posix_path];
    m_PlainPath = nil;
    m_IsNativeFS = directoryContext.is_native_fs;
    [self refreshPathBarContent];
}

- (bool)cancelFullPathSelectionIfActive
{
    if( !self.fullPathSelectionActive )
        return false;
    [self endFullPathSelectionUI];
    if( m_View.window != nil && self.defaultResponder != nil )
        [m_View.window makeFirstResponder:self.defaultResponder];
    return true;
}

- (bool)pathEditingActive
{
    return m_View.pathEditingActive;
}

- (void)cancelPendingEditNavigation
{
    m_PendingEditInFlight = false;
    if( auto cancel = std::exchange(m_PendingEditCancel, nullptr) )
        cancel();
}

- (void)leavePathEditingForNewPath
{
    ++m_EditNavigationGeneration;
    m_PendingEditInFlight = false;
    m_PendingEditCancel = nullptr;
    if( !self.pathEditingActive )
        return;
    if( m_View.window != nil && self.defaultResponder != nil ) {
        NSResponder *const fr = m_View.window.firstResponder;
        if( fr == m_View.editView.textField ||
            ([fr isKindOfClass:NSTextView.class] &&
             static_cast<id>(static_cast<NSTextView *>(fr).delegate) == m_View.editView.textField) )
            [m_View.window makeFirstResponder:self.defaultResponder];
    }
    [m_View exitPathEditing];
    [self refreshPathBarContent];
}

- (void)beginPathEditing
{
    [m_View.breadcrumbsView cancelPendingEmptySpaceClick];
    if( m_Breadcrumbs.empty() || self.pathEditingActive )
        return;
    ++m_EditNavigationGeneration;
    [self cancelPendingEditNavigation];

    if( self.fullPathSelectionActive )
        [self leaveFullPathSelectionForNewPath];

    m_View.breadcrumbsView.hoveredSegmentIndex = -1;
    NSString *const initial_path = m_POSIXPathForActions ?: (m_FullPathForSelection ?: @"");
    NSFont *const edit_font = m_Font ?: [NSFont systemFontOfSize:13.];
    __weak NCPanelPathBarController *const weak_self = self;
    [m_View enterPathEditingWithString:initial_path
        font:edit_font
        onCommit:^(NSString *input) {
          if( NCPanelPathBarController *const controller = weak_self )
              [controller commitPathEditingWithInput:input];
        }
        onCancel:^(bool restoreFocus) {
          if( NCPanelPathBarController *const controller = weak_self )
              [controller handlePathEditingCancelledWithRestoreFocus:restoreFocus];
        }];
}

- (bool)cancelPathEditingIfActive
{
    ++m_EditNavigationGeneration;
    [self cancelPendingEditNavigation];
    if( !self.pathEditingActive )
        return false;
    [m_View exitPathEditing];
    [self refreshPathBarContent];
    if( m_View.window != nil && self.defaultResponder != nil )
        [m_View.window makeFirstResponder:self.defaultResponder];
    return true;
}

- (void)handlePathEditingCancelledWithRestoreFocus:(bool)restoreFocus
{
    ++m_EditNavigationGeneration;
    [self cancelPendingEditNavigation];
    [self refreshPathBarContent];
    if( restoreFocus && m_View.window != nil && self.defaultResponder != nil )
        [m_View.window makeFirstResponder:self.defaultResponder];
}

- (void)focusPathEditFieldIfNeeded
{
    if( m_View.window == nil || !self.pathEditingActive )
        return;
    NSResponder *const fr = m_View.window.firstResponder;
    if( fr == m_View.editView.textField ||
        ([fr isKindOfClass:NSTextView.class] &&
         static_cast<id>(static_cast<NSTextView *>(fr).delegate) == m_View.editView.textField) )
        return;
    [m_View.window makeFirstResponder:m_View.editView.textField];
}

- (void)handlePathEditNavigationResult:(const std::expected<void, nc::Error> &)result
                                  path:(const std::string &)resolvedPath
                            generation:(uint64_t)generation
{
    if( generation != m_EditNavigationGeneration || !self.pathEditingActive )
        return;

    m_PendingEditInFlight = false;
    m_PendingEditCancel = nullptr;

    if( result ) {
        [m_View exitPathEditing];
        [self refreshPathBarContent];
        if( m_View.window != nil && self.defaultResponder != nil )
            [m_View.window makeFirstResponder:self.defaultResponder];
        return;
    }

    if( nc::IsCancellation(result.error()) )
        return;

    std::string reason = result.error().LocalizedFailureReason();
    if( reason.empty() )
        reason = result.error().Description();
    NSString *const ns_path = [NSString stringWithUTF8StdStringFallback:resolvedPath] ?: @"";
    NSString *const ns_reason = [NSString stringWithUTF8StdStringFallback:reason] ?: @"";
    NSString *const message =
        [NSString stringWithFormat:NSLocalizedString(@"Can't open %@: %@", @"Inline path bar navigation error message"),
                                   ns_path,
                                   ns_reason];
    NSBeep();
    [m_View.editView showErrorMessage:message];
    [self focusPathEditFieldIfNeeded];
}

- (void)commitPathEditingWithInput:(NSString *)input
{
    PathBarEditContext ctx;
    if( self.pathEditContextProvider ) {
        const auto provided = self.pathEditContextProvider();
        if( !provided ) {
            NSBeep();
            return;
        }
        ctx = *provided;
    }
    else {
        ctx.home = NSHomeDirectory().UTF8String ?: "/";
        ctx.cwd = m_POSIXPathForActions.UTF8String ?: "/";
        ctx.is_native_fs = true;
        ctx.dot_segment_policy = PathBarDotSegmentPolicy::PreserveForHost;
    }

    NSData *const utf8_data = [input dataUsingEncoding:NSUTF8StringEncoding];
    if( input != nil && utf8_data == nil ) {
        NSBeep();
        [m_View.editView showErrorMessage:NSLocalizedString(@"Path contains invalid characters.",
                                                            @"Inline path bar invalid encoding error")];
        [self focusPathEditFieldIfNeeded];
        return;
    }
    const std::string_view raw{
        (utf8_data && utf8_data.length > 0) ? static_cast<const char *>(utf8_data.bytes) : "",
        utf8_data ? utf8_data.length : 0,
    };

    const auto result = ResolvePathBarEditInput(raw, ctx.home, ctx.cwd, ctx.is_native_fs, ctx.dot_segment_policy);
    if( !result.valid ) {
        if( result.error_message.empty() ) {
            [self cancelPathEditingIfActive];
            return;
        }
        NSBeep();
        NSString *const ns_err = [NSString stringWithUTF8StdStringFallback:result.error_message] ?: @"";
        [m_View.editView showErrorMessage:ns_err];
        [self focusPathEditFieldIfNeeded];
        return;
    }

    const auto target_path = ResolveNavigablePathBarTarget(result.resolved_path, ctx.is_native_fs);
    if( !target_path ) {
        NSString *const ns_path = [NSString stringWithUTF8StdStringFallback:result.resolved_path] ?: @"";
        NSString *const message =
            [NSString stringWithFormat:NSLocalizedString(@"Can't open %@: No such folder.",
                                                         @"Inline path bar missing directory error"),
                                       ns_path];
        NSBeep();
        [m_View.editView showErrorMessage:message];
        [self focusPathEditFieldIfNeeded];
        return;
    }

    if( self.navigateFromPathEditCallback ) {
        const uint64_t generation = ++m_EditNavigationGeneration;
        [self cancelPendingEditNavigation];
        if( generation != m_EditNavigationGeneration || !self.pathEditingActive )
            return;
        [m_View.editView clearErrorMessage];
        m_PendingEditInFlight = true;
        const std::string &resolved_path = *target_path;
        __weak NCPanelPathBarController *const weak_self = self;
        auto cancel = self.navigateFromPathEditCallback(
            resolved_path, [weak_self, resolved_path, generation](const std::expected<void, nc::Error> &nav_result) {
                auto apply = [weak_self, resolved_path, generation, nav_result] {
                    if( NCPanelPathBarController *const controller = weak_self )
                        [controller handlePathEditNavigationResult:nav_result path:resolved_path generation:generation];
                };
                if( [NSThread isMainThread] )
                    apply();
                else
                    dispatch_async(dispatch_get_main_queue(), ^{
                      apply();
                    });
            });
        if( generation == m_EditNavigationGeneration && m_PendingEditInFlight && self.pathEditingActive )
            m_PendingEditCancel = std::move(cancel);
        return;
    }

    [m_View exitPathEditing];
    [self refreshPathBarContent];
    if( m_View.window != nil && self.defaultResponder != nil )
        [m_View.window makeFirstResponder:self.defaultResponder];
    if( self.navigateToVFSPathCallback )
        self.navigateToVFSPathCallback(*target_path);
}

- (void)invalidate
{
    ++m_EditNavigationGeneration;
    [self cancelPendingEditNavigation];
    [m_View.breadcrumbsView cancelPendingEmptySpaceClick];
    [self removeOutsideClickMonitorIfNeeded];
    if( self.pathEditingActive )
        [m_View exitPathEditing];
}

- (void)refreshPathBarContent
{
    if( self.fullPathSelectionActive || self.pathEditingActive )
        return;

    NCPanelBreadcrumbsView *const breadcrumbs_view = m_View.breadcrumbsView;
    breadcrumbs_view.hoveredSegmentIndex = -1;
    breadcrumbs_view.crumbFont = m_Font ?: [NSFont systemFontOfSize:13.];
    breadcrumbs_view.textColor = m_TextColor ?: NSColor.textColor;
    breadcrumbs_view.linkColor = breadcrumbs_view.textColor;
    breadcrumbs_view.separatorColor = m_SeparatorColor ?: NSColor.secondaryLabelColor;
    breadcrumbs_view.hoverFillColor = m_HoverFillColor;
    breadcrumbs_view.hoverPadX = m_HoverPadX;
    breadcrumbs_view.hoverPadY = m_HoverPadY;
    breadcrumbs_view.hoverCornerRadius = m_HoverCornerRadius;
    breadcrumbs_view.separatorVerticalNudgeCoefficient = m_SeparatorVerticalNudgeCoefficient;

    if( !m_Breadcrumbs.empty() ) {
        [breadcrumbs_view setBreadcrumbs:m_Breadcrumbs];
        breadcrumbs_view.crumbDelegate = self;
    }
    else {
        [breadcrumbs_view setBreadcrumbs:NCPlainPathBreadcrumbs(m_PlainPath ?: @"")];
        breadcrumbs_view.crumbDelegate = nil;
    }
    [m_View exitFullPathSelection];
}

- (void)removeOutsideClickMonitorIfNeeded
{
    if( m_OutsideClickMonitor != nil ) {
        [NSEvent removeMonitor:m_OutsideClickMonitor];
        m_OutsideClickMonitor = nil;
    }
}

- (void)handleOutsideMouseDownWhileFullPathSelection:(NSEvent *)event
{
    if( !self.fullPathSelectionActive )
        return;

    NSWindow *const event_window = event.window;
    if( event_window == nil )
        return;
    if( event_window != m_View.window ) {
        [self cancelFullPathSelectionIfActive];
        return;
    }

    const NSPoint point = event.locationInWindow;
    const NSRect bar_in_window = [m_View convertRect:m_View.bounds toView:nil];
    if( NSPointInRect(point, bar_in_window) )
        return;

    [self cancelFullPathSelectionIfActive];
}

- (void)beginFullPathSelection
{
    [m_View.breadcrumbsView cancelPendingEmptySpaceClick];
    if( m_Breadcrumbs.empty() )
        return;

    [self removeOutsideClickMonitorIfNeeded];

    m_View.breadcrumbsView.hoveredSegmentIndex = -1;
    _fullPathSelectionActive = true;
    [m_View enterFullPathSelectionWithString:(m_FullPathForSelection ?: @"")
                                        font:(m_Font ?: [NSFont systemFontOfSize:13.])textColor
                                            :(m_TextColor ?: NSColor.textColor)];

    __weak NCPanelPathBarController *weak_self = self;
    m_OutsideClickMonitor =
        [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskLeftMouseDown
                                              handler:^NSEvent *(NSEvent *event) {
                                                NCPanelPathBarController *const controller = weak_self;
                                                if( controller != nil && controller.fullPathSelectionActive )
                                                    [controller handleOutsideMouseDownWhileFullPathSelection:event];
                                                return event;
                                              }];
}

- (void)endFullPathSelectionUI
{
    [self removeOutsideClickMonitorIfNeeded];
    _fullPathSelectionActive = false;
    [self refreshPathBarContent];
}

- (nullable NSString *)posixPathForContextMenuAtPoint:(NSPoint)pointInBreadcrumbsCoords
{
    if( self.fullPathSelectionActive )
        return nil;

    NCPanelBreadcrumbsView *const breadcrumbs_view = m_View.breadcrumbsView;
    if( m_Breadcrumbs.empty() )
        return nil; // no real path to act on in plain/non-interactive mode
    return [breadcrumbs_view posixPathAtViewPoint:pointInBreadcrumbsCoords
                                fallbackPOSIXPath:m_POSIXPathForActions
                                        plainPath:m_PlainPath];
}

- (NSMenu *)contextMenuForPOSIXPath:(NSString *)path
{
    NSMenu *const menu = [[NSMenu alloc] initWithTitle:@""];
    auto add = ^(NSString *title, nc::panel::NCPanelPathBarContextCommand command) {
      NSMenuItem *const item = [[NSMenuItem alloc] initWithTitle:title
                                                          action:@selector(handleContextMenuItem:)
                                                   keyEquivalent:@""];
      item.target = self;
      item.tag = static_cast<NSInteger>(command);
      item.representedObject = path;
      [menu addItem:item];
    };
    add(NSLocalizedString(@"Open", @"Path bar context: open directory in panel"),
        nc::panel::NCPanelPathBarContextCommand::Open);
    add(NSLocalizedString(@"Open in New Tab", @"Path bar context: open directory in a new tab"),
        nc::panel::NCPanelPathBarContextCommand::OpenInNewTab);
    if( m_IsNativeFS && self.externalTerminalMenuTitleProvider )
        add(self.externalTerminalMenuTitleProvider(), nc::panel::NCPanelPathBarContextCommand::OpenInTerminal);
    [menu addItem:[NSMenuItem separatorItem]];
    add(NSLocalizedString(@"Copy Path", @"Path bar context: copy POSIX path"),
        nc::panel::NCPanelPathBarContextCommand::CopyPath);
    return menu;
}

- (void)handleContextMenuItem:(NSMenuItem *)item
{
    NSString *const path = nc::objc_cast<NSString>(item.representedObject);
    if( path.length == 0 || !self.contextMenuAction )
        return;
    self.contextMenuAction(path, static_cast<nc::panel::NCPanelPathBarContextCommand>(item.tag));
}

- (void)activateOwningPanelIfNeeded
{
    if( m_View.window != nil && self.defaultResponder != nil )
        [m_View.window makeFirstResponder:self.defaultResponder];
}

- (void)breadcrumbsViewWillHandleMouseDown:(NCPanelBreadcrumbsView *) [[maybe_unused]] view
{
    [self activateOwningPanelIfNeeded];
}

- (void)breadcrumbsView:(NCPanelBreadcrumbsView *) [[maybe_unused]] view didActivatePOSIXPath:(NSString *)path
{
    if( path.length == 0 )
        return;
    const char *const raw = path.UTF8String;
    if( raw == nullptr )
        return;
    if( self.navigateToVFSPathCallback )
        self.navigateToVFSPathCallback(std::string{raw});
}

- (void)breadcrumbsViewDidActivateCurrentSegment:(NCPanelBreadcrumbsView *) [[maybe_unused]] view
{
    [self beginFullPathSelection];
}

- (void)breadcrumbsViewDidRequestFullPathSelection:(NCPanelBreadcrumbsView *) [[maybe_unused]] view
{
    [self beginFullPathSelection];
}

- (void)breadcrumbsViewDidClickEmptySpace:(NCPanelBreadcrumbsView *) [[maybe_unused]] view
{
    [self beginPathEditing];
}

@end
