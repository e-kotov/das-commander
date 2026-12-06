// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#pragma once

#include <Cocoa/Cocoa.h>

namespace nc::config {
class Config;
}

void ShowViewerFileTypeSettings(NSWindow *_window, nc::config::Config &_config);
