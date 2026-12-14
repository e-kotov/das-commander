// Copyright (C) 2017-2019 Michael Kazakov. Subject to GNU General Public License version 3.
#include "ViewFile.h"
#include "../Helpers/FolderBriefInfo.h"
#include "../PanelController.h"
#include "../PanelView.h"
#include "../MainWindowFilePanelState.h"
#include "../../InternalViewer/ViewerPresentation.h"
#include <NimbleCommander/Bootstrap/Config.h>
#include <NimbleCommander/States/MainWindowController.h>

namespace nc::panel::actions {

bool ViewFile::Predicate(PanelController *_target) const
{
    const auto item = _target.view.item;
    return (item && !item.IsDir()) || [_target.state hasFileViewerForPanel:_target] ||
           (viewer::ConfiguredViewerPresentation(GlobalConfig()) == viewer::Presentation::OppositePanel &&
            !_target.state.anyPanelCollapsed && !_target.state.terminalInOppositePanel &&
            ShouldShowFolderBriefInfo(item));
}

void ViewFile::Perform(PanelController *_target, id /*_sender*/) const
{
    if( [_target.state hasFileViewerForPanel:_target] ||
        viewer::ConfiguredViewerPresentation(GlobalConfig()) == viewer::Presentation::OppositePanel ) {
        if( [_target.state toggleFileViewerForPanel:_target] )
            return;
    }

    const auto item = _target.view.item;
    if( item && !item.IsDir() )
        [_target.mainWindowController requestViewerFor:item.Path() at:item.Host()];
}

} // namespace nc::panel::actions
