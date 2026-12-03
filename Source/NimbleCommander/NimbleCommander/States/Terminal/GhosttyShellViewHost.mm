// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "GhosttyShellViewHost.h"

#include <Base/dispatch_cpp.h>
#include <Term/GhosttyBackend.h>

#if defined(DAS_ENABLE_GHOSTTY) && DAS_ENABLE_GHOSTTY

#include <Term/GhosttyView.h>

#include <algorithm>
#include <mutex>
#include <string>
#include <utility>

@implementation NCGhosttyShellViewHost {
    NCGhosttyTermView *m_View;
    std::mutex m_PromptSnapshotMutex;
    nc::term::ghostty::PromptLineSnapshot m_PromptSnapshot;
}

+ (nullable instancetype)createWithFrame:(NSRect)_frameRect
                                settings:(std::shared_ptr<nc::term::Settings>)_settings
                               callbacks:(nc::term::GhosttyShellCallbacks)_callbacks
{
    NCGhosttyTermView *const term_view = [[NCGhosttyTermView alloc] initWithFrame:_frameRect
                                                                         settings:std::move(_settings)];
    if( term_view == nil || !term_view.adapter.IsValid() )
        return nil;

    auto title_cb = std::move(_callbacks.on_title_changed);
    nc::term::ghostty::AdapterCallbacks adapter_cbs = {
        .on_user_input = std::move(_callbacks.on_user_input),
        .on_terminal_reply = std::move(_callbacks.on_terminal_reply),
        .on_bell = [] { dispatch_to_main_queue([] { NSBeep(); }); },
        .on_title_changed =
            [cb = std::move(title_cb)](std::string_view _title) {
                if( !cb )
                    return;
                std::string owned_title(_title);
                dispatch_to_main_queue([cb, owned_title = std::move(owned_title)] { cb(owned_title); });
            },
        .on_render_hold_changed = {},
    };
    [term_view setCallbacks:std::move(adapter_cbs)];
    term_view.onScreenResized = std::move(_callbacks.on_screen_resized);

    NCGhosttyShellViewHost *const host = [[NCGhosttyShellViewHost alloc] init];
    host->m_View = term_view;
    return host;
}

- (nullable NSView *)view
{
    return m_View;
}

- (nullable NSFont *)font
{
    return m_View.font;
}

- (int)cols
{
    return m_View.cols;
}

- (int)rows
{
    return m_View.rows;
}

- (double)charHeight
{
    return m_View.charHeight;
}

- (NSEdgeInsets)contentInsets
{
    return m_View.contentInsets;
}

- (bool)attachToBottom
{
    return m_View.attachToBottom;
}

- (void)setAttachToBottom:(bool)_attachToBottom
{
    m_View.attachToBottom = _attachToBottom;
}

- (bool)overlapped
{
    return m_View.overlapped;
}

- (void)setOverlapped:(bool)_overlapped
{
    m_View.overlapped = _overlapped;
}

- (double)nonOverlappedHeight
{
    return m_View.nonOverlappedHeight;
}

- (void)setNonOverlappedHeight:(double)_nonOverlappedHeight
{
    m_View.nonOverlappedHeight = _nonOverlappedHeight;
}

- (double)bottomGapForLines:(int)_lines_amount inContainerHeight:(double)_containerHeight
{
    if( _lines_amount < 1 || m_View == nil )
        return 0.0;

    const int screen_lines_amount = m_View.rows;
    const int screen_line_index = screen_lines_amount - _lines_amount;
    if( screen_line_index < 0 )
        return m_View.bounds.size.height;

    const double line_y = screen_line_index <= 0 ? 0.0 : (static_cast<double>(screen_line_index) * m_View.charHeight);
    const double gap = _containerHeight - line_y - m_View.contentInsets.top;
    return std::clamp(gap, 0.0, std::max(0.0, _containerHeight));
}

- (void)capturePromptSnapshot
{
    if( m_View == nil )
        return;
    auto snap = m_View.adapter.CapturePromptLine();
    const std::lock_guard lock(m_PromptSnapshotMutex);
    m_PromptSnapshot = std::move(snap);
}

- (bool)isPromptLineClean
{
    if( m_View == nil )
        return false;
    nc::term::ghostty::PromptLineSnapshot captured;
    {
        const std::lock_guard lock(m_PromptSnapshotMutex);
        captured = m_PromptSnapshot;
    }
    const auto current = m_View.adapter.CapturePromptLine();
    return nc::term::ghostty::GhosttyVTAdapter::IsPromptLineClean(captured, current);
}

- (void)feedChildOutput:(std::span<const std::byte>)_data
{
    [m_View feedOutput:_data];
}

- (void)scrollToBottom
{
    [m_View scrollToBottom];
}

- (void)clearCallbacks
{
    [m_View clearCallbacks];
    m_View.onScreenResized = {};
}

@end

#else

@implementation NCGhosttyShellViewHost

+ (nullable instancetype)createWithFrame:(NSRect) [[maybe_unused]] _frameRect
                                settings:(std::shared_ptr<nc::term::Settings>) [[maybe_unused]] _settings
                               callbacks:(nc::term::GhosttyShellCallbacks) [[maybe_unused]] _callbacks
{
    return nil;
}

- (nullable NSView *)view
{
    return nil;
}

- (nullable NSFont *)font
{
    return nil;
}

- (int)cols
{
    return 0;
}

- (int)rows
{
    return 0;
}

- (double)charHeight
{
    return 0.0;
}

- (NSEdgeInsets)contentInsets
{
    return NSEdgeInsetsZero;
}

- (bool)attachToBottom
{
    return false;
}

- (void)setAttachToBottom:(bool) [[maybe_unused]] _attachToBottom
{
}

- (bool)overlapped
{
    return false;
}

- (void)setOverlapped:(bool) [[maybe_unused]] _overlapped
{
}

- (double)nonOverlappedHeight
{
    return 0.0;
}

- (void)setNonOverlappedHeight:(double) [[maybe_unused]] _nonOverlappedHeight
{
}

- (double)bottomGapForLines:(int) [[maybe_unused]] _lines_amount
          inContainerHeight:(double) [[maybe_unused]] _containerHeight
{
    return 0.0;
}

- (void)capturePromptSnapshot
{
}

- (bool)isPromptLineClean
{
    return false;
}

- (void)feedChildOutput:(std::span<const std::byte>) [[maybe_unused]] _data
{
}

- (void)scrollToBottom
{
}

- (void)clearCallbacks
{
}

@end

#endif
