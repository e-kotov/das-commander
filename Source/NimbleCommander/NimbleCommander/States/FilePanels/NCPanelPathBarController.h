// Copyright (C) 2016-2026 Michael Kazakov. Subject to GNU General Public License version 3.
#pragma once

#import <Cocoa/Cocoa.h>

#include "NCPanelPathBarTypes.h"
#include "Helpers/PathBarEditing.h"
#include "PanelViewHeaderTheme.h"
#import "NCPanelBreadcrumbsView.h"

NS_ASSUME_NONNULL_BEGIN

@interface NCPanelPathBarController : NSObject <NCPanelBreadcrumbsViewDelegate>

@property(nonatomic, readonly) NSView *view;
@property(nonatomic, weak, nullable) NSResponder *defaultResponder;
@property(nonatomic) std::function<std::optional<nc::panel::PanelPathContext>()> directoryContextProvider;
@property(nonatomic) std::function<std::optional<nc::panel::PathBarEditContext>()> pathEditContextProvider;
@property(nonatomic) std::function<void(const std::string &)> navigateToVFSPathCallback;
@property(nonatomic) nc::panel::PathBarEditNavigationHandler navigateFromPathEditCallback;
@property(nonatomic) nc::panel::NCPanelPathBarContextMenuAction contextMenuAction;
@property(nonatomic) std::function<NSString *_Nonnull()> externalTerminalMenuTitleProvider;
@property(nonatomic, readonly) bool fullPathSelectionActive;
@property(nonatomic, readonly) bool pathEditingActive;

- (instancetype)init;
- (void)applyTheme:(const nc::panel::HeaderTheme &)theme active:(bool)active;
- (void)setDisplayPath:(NSString *)displayPath;
- (bool)cancelFullPathSelectionIfActive;
- (void)beginPathEditing;
- (bool)cancelPathEditingIfActive;
- (void)invalidate;

@end

NS_ASSUME_NONNULL_END
