// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#pragma once

#include "../PanelViewImplementationProtocol.h"

@class NCPanelListView;
@class PanelView;

// The current column uses the regular List presentation. Adjacent columns navigate that same panel.
@interface NCPanelColumnsView : NSView <NCPanelViewPresentationProtocol>

- (instancetype)initWithPanel:(PanelView *)_panel activeColumn:(NCPanelListView *)_active;
- (bool)moveToAdjacentFolder:(bool)_right;

@end
