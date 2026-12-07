// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#pragma once

#include <Cocoa/Cocoa.h>
#include <swiftToCxx/_SwiftCxxInteroperability.h>
#include <NimbleCommanderCommon-Swift.h>

// Settings > Viewer Modes: how the Internal Viewer opens each kind of file (Text, Hex or Preview).
@interface PreferencesWindowViewerModesTab
    : NSViewController <PreferencesViewControllerProtocol, NSTableViewDataSource, NSTableViewDelegate>
@end
