// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#pragma once
#include <Cocoa/Cocoa.h>
#include <WebKit/WebKit.h>

NS_ASSUME_NONNULL_BEGIN

// Implemented in TableModeHost.swift.
@interface NCViewerTableFileHandle : NSObject
@property(nonatomic, readonly) int64_t size;
- (instancetype)initWithSize:(int64_t)_size
                      reader:(NSInteger (^)(int64_t _offset, void *_buffer, NSInteger _count))_reader
                       error:(NSString *_Nullable (^)())_error NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
@end

@interface NCViewerTableModeHost : NSView

@property(class, nonatomic, copy, nullable) NSURL *resourceDirectory;
@property(nonatomic, copy, nullable) void (^firstRowsPainted)(double _milliseconds);
@property(nonatomic, copy, nullable) void (^indexProgressed)(NSInteger _rows, BOOL _complete);
// The table's web view while the host is in a window. Hosts that leave their window park it for
// the next host.
@property(nonatomic, readonly, nullable) WKWebView *webView;
@property(class, nonatomic, readonly) BOOL hasParkedWebView;
+ (void)dropParkedWebView;
@property(nonatomic, readonly) BOOL filterHasFocus;
@property(nonatomic, copy, nullable) void (^cannotShowTable)(NSString *_reason);
- (void)simulateFileChangeForTests;
@property(nonatomic, readonly) BOOL lastPaintWasLayoutOnly;

- (instancetype)initWithFrame:(NSRect)_frame NS_DESIGNATED_INITIALIZER;
- (nullable instancetype)initWithCoder:(NSCoder *)_coder NS_UNAVAILABLE;
- (void)openWithName:(NSString *)_name opener:(NCViewerTableFileHandle * (^)(BOOL (^_is_cancelled)()))_opener;
@property(class, nonatomic, readonly) NSInteger maxConcurrentQueries;
+ (void)resetQueryStatistics;
- (void)close;
- (void)setThemeWithBackground:(NSString *)_background
                          text:(NSString *)_text
                     selection:(NSString *)_selection
                    fontFamily:(NSString *)_font_family
                      fontSize:(double)_font_size
                        isDark:(BOOL)_is_dark;
- (void)focusFilter;

@end

NS_ASSUME_NONNULL_END
