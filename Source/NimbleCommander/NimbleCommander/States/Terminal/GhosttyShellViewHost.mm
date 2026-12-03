// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "GhosttyShellViewHost.h"

#include <Base/dispatch_cpp.h>
#include <Term/GhosttyBackend.h>

#if defined(DAS_ENABLE_GHOSTTY) && DAS_ENABLE_GHOSTTY

#include <Term/GhosttyView.h>

#include <string>
#include <utility>

@implementation NCGhosttyShellViewHost {
    NCGhosttyTermView *m_View;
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

- (int)cols
{
    return m_View.cols;
}

- (int)rows
{
    return m_View.rows;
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

- (int)cols
{
    return 0;
}

- (int)rows
{
    return 0;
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
