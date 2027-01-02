// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#pragma once

#include <Cocoa/Cocoa.h>

namespace nc::config {
class Config;
}

NS_ASSUME_NONNULL_BEGIN

@class NCSettingsFormView;

// Owns the "External Terminal" section of Settings > Terminal: the application used by "Open in Terminal".
@interface NCSettingsExternalTerminal : NSObject

@property(nonatomic, readonly) NSPopUpButton *popup;

- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithConfig:(nc::config::Config &)_config NS_DESIGNATED_INITIALIZER;

- (void)addSectionToForm:(NCSettingsFormView *)_form;

// Looks for installed terminals again and shows the configured one.
- (void)refresh;

@end

NS_ASSUME_NONNULL_END
