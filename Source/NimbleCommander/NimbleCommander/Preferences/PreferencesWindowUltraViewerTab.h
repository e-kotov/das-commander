// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#pragma once

#include <Cocoa/Cocoa.h>
#include <swiftToCxx/_SwiftCxxInteroperability.h>
#include <NimbleCommanderCommon-Swift.h>

// Settings > UltraViewer: keeping slow Quick Look previews ready for the Viewer.
@interface PreferencesWindowUltraViewerTab : NSViewController <PreferencesViewControllerProtocol>
@end
