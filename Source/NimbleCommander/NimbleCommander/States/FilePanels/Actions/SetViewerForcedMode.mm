// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "SetViewerForcedMode.h"
#include "../MainWindowFilePanelState.h"
#include "../PanelController.h"
#include "../Views/FilePanelMainSplitView.h"
#include "../Views/FileViewerOverlay.h"
#include <NimbleCommander/Bootstrap/Config.h>
#include <Utility/ObjCpp.h>
#include <Viewer/FileTypeMode.h>
#include <utility>

namespace nc::panel::actions {

SetViewerForcedMode::SetViewerForcedMode(int _mode) noexcept : m_Mode(_mode)
{
}

bool SetViewerForcedMode::ValidateMenuItem([[maybe_unused]] PanelController *_target, NSMenuItem *_item) const
{
    const auto forced = viewer::ForcedViewerMode(GlobalConfig());
    const int current = forced ? std::to_underlying(*forced) : viewer::AutomaticFileTypeMode;
    _item.state = current == m_Mode ? NSControlStateValueOn : NSControlStateValueOff;
    return true;
}

void SetViewerForcedMode::Perform([[maybe_unused]] PanelController *_target, [[maybe_unused]] id _sender) const
{
    GlobalConfig().Set(viewer::ForcedViewerModeKey, m_Mode);
}

// The Viewer on screen in the opposite panel of this window, preferably the one following _target. A
// Viewer belongs to the window's split view rather than to a tab, and a window shows its own only.
static NCFileViewerOverlay *VisibleFileViewer(PanelController *_target)
{
    FilePanelMainSplitView *const split = _target.state.splitView;
    if( !split )
        return nil;
    NCFileViewerOverlay *visible = nil;
    for( NSView *view : {split.leftOverlay, split.rightOverlay} ) {
        NCFileViewerOverlay *const overlay = objc_cast<NCFileViewerOverlay>(view);
        if( !overlay || !overlay.window || overlay.hiddenOrHasHiddenAncestor || !overlay.canSwitchViewerMode )
            continue;
        if( overlay.sourcePanel == _target )
            return overlay;
        visible = overlay;
    }
    return visible;
}

bool FileViewerShown(PanelController *_target)
{
    FilePanelMainSplitView *const split = _target.state.splitView;
    if( !split )
        return false;
    for( NSView *view : {split.leftOverlay, split.rightOverlay} ) {
        NCFileViewerOverlay *const overlay = objc_cast<NCFileViewerOverlay>(view);
        if( overlay && overlay.window && !overlay.hiddenOrHasHiddenAncestor )
            return true;
    }
    return false;
}

bool NextViewerMode::Predicate(PanelController *_target) const
{
    return VisibleFileViewer(_target) != nil;
}

void NextViewerMode::Perform(PanelController *_target, [[maybe_unused]] id _sender) const
{
    [VisibleFileViewer(_target) selectNextViewerMode];
}

} // namespace nc::panel::actions
