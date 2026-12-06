// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include <Viewer/PreviewWarmer.h>
#include <Viewer/FileTypeMode.h>
#include <Viewer/PreviewTiming.h>
#include <Config/Config.h>
#include <Base/dispatch_cpp.h>
#include <Quartz/Quartz.h>
#include <QuartzCore/QuartzCore.h>
#include <os/log.h>
#include <chrono>
#include <optional>

namespace {

using Clock = std::chrono::steady_clock;
using nc::viewer::PreviewEngine;

// Long enough for the previewer to start and draw the stand-in once.
constexpr std::chrono::seconds g_WarmViewLifetime{3};

bool IsUserEvent(NSEvent *_event)
{
    switch( _event.type ) {
        case NSEventTypeKeyDown:
        case NSEventTypeLeftMouseDown:
        case NSEventTypeLeftMouseUp:
        case NSEventTypeRightMouseDown:
        case NSEventTypeOtherMouseDown:
            return true;
        default:
            return false;
    }
}

// A one-paragraph Word document, written once per session to the app's temporary folder.
// Apple's Office previewer warms best from a small valid document: an empty file or an HTML page
// leaves the first real preview several times slower.
NSURL *OfficeStandIn()
{
    dispatch_assert_background_queue();
    NSURL *const folder = [NSURL
        fileURLWithPath:[NSTemporaryDirectory()
                            stringByAppendingPathComponent:[NSString
                                                               stringWithFormat:@"%@.PreviewWarmup",
                                                                                NSBundle.mainBundle.bundleIdentifier
                                                                                    ?: @"DasCommander"]]
            isDirectory:true];
    NSURL *const url = [folder URLByAppendingPathComponent:@"warm.docx"];
    if( [NSFileManager.defaultManager fileExistsAtPath:url.path] )
        return url;
    NSAttributedString *const text = [[NSAttributedString alloc] initWithString:@" "];
    NSData *const data = [text dataFromRange:NSMakeRange(0, text.length)
                          documentAttributes:@{NSDocumentTypeDocumentAttribute: NSOfficeOpenXMLTextDocumentType}
                                       error:nil];
    if( !data )
        return nil;
    [NSFileManager.defaultManager createDirectoryAtURL:folder
                           withIntermediateDirectories:true
                                            attributes:nil
                                                 error:nil];
    return [data writeToURL:url atomically:true] ? url : nil;
}

} // namespace

@implementation NCViewerPreviewWarmer {
    uint64_t m_Ticket;
    std::optional<Clock::time_point> m_LastOfficeWarmup;
    QLPreviewView *m_Warming;
}

+ (NCViewerPreviewWarmer *)shared
{
    static NCViewerPreviewWarmer *const warmer = [NCViewerPreviewWarmer new];
    return warmer;
}

- (void)cursorMovedTo:(const VFSListingItem &)_item config:(const nc::config::Config &)_config
{
    using namespace nc::viewer;
    dispatch_assert_main_queue();
    const auto ticket = ++m_Ticket;
    if( !_item || !_item.IsReg() )
        return;
    const std::string path = _item.Path();
    if( PreviewEngineForPath(path) == PreviewEngine::None )
        return;
    const bool native_host = _item.Host()->IsNativeFS();
    const bool user_initiated = IsUserEvent(NSApp.currentEvent);
    const nc::config::Config *const config = &_config;
    // Settings and Low Power Mode can change while waiting, so check again before each step.
    __weak NCViewerPreviewWarmer *const weak_self = self;
    auto eligible = [weak_self, path, native_host, user_initiated, config, ticket] {
        NCViewerPreviewWarmer *const warmer = weak_self;
        if( !warmer || warmer->m_Ticket != ticket )
            return false;
        // The mode set for the file type or extension; a mode remembered for one file isn't considered.
        return ShouldWarmPreview({.enabled = config->GetBool(PrepareOfficePreviewsKey),
                                  .low_power = NSProcessInfo.processInfo.lowPowerModeEnabled,
                                  .native_host = native_host,
                                  .user_initiated = user_initiated,
                                  .engine = PreviewEngineForPath(path),
                                  .mode = InitialFileTypeMode(*config, path, std::nullopt),
                                  .since_last_warmup = warmer->m_LastOfficeWarmup
                                                           ? std::optional{Clock::now() - *warmer->m_LastOfficeWarmup}
                                                           : std::nullopt});
    };
    if( !eligible() )
        return;

    // Wait for the cursor to rest, so scrolling through a folder starts nothing.
    dispatch_to_main_queue_after(WarmupRestDelay, [eligible] {
        if( !eligible() )
            return;
        dispatch_to_background([eligible] {
            NSURL *const stand_in = OfficeStandIn();
            if( !stand_in )
                return;
            dispatch_to_main_queue([eligible, stand_in] {
                if( eligible() )
                    [NCViewerPreviewWarmer.shared preview:stand_in];
            });
        });
    });
}

- (void)cancelPending
{
    dispatch_assert_main_queue();
    ++m_Ticket;
}

- (void)preview:(NSURL *)_url
{
    m_LastOfficeWarmup = Clock::now();
    // The view never enters a window, so it must not be closed: Quick Look aborts on that.
    // Clearing its item and releasing it is enough.
    m_Warming.previewItem = nil;
    QLPreviewView *const view = [[QLPreviewView alloc] initWithFrame:NSMakeRect(0, 0, 400, 500)
                                                               style:QLPreviewViewStyleNormal];
    view.previewItem = _url;
    m_Warming = view;
    os_log_debug(
        os_log_create("pro.ekotov.dascommander", "PreviewTiming"), "t=%.3f warm office", CACurrentMediaTime() * 1000.);
    __weak NCViewerPreviewWarmer *const weak_self = self;
    dispatch_to_main_queue_after(g_WarmViewLifetime, [weak_self, view] {
        NCViewerPreviewWarmer *const warmer = weak_self;
        if( !warmer || warmer->m_Warming != view )
            return;
        view.previewItem = nil;
        warmer->m_Warming = nil;
    });
}

@end
