// Copyright (C) 2014-2024 Michael Kazakov. Subject to GNU General Public License version 3.
#include "ExternalEditorState.h"
#include "GhosttyShellViewHost.h"
#include "TerminalBackend.h"
#include "../../../NimbleCommander/States/MainWindowController.h"
#include <Term/SingleTask.h>
#include <Term/Screen.h>
#include <Term/InterpreterImpl.h>
#include <Term/Parser.h>
#include <Term/ParserImpl.h>
#include <Term/View.h>
#include <Term/ScrollView.h>
#include <Term/InputTranslatorImpl.h>
#include "SettingsAdaptor.h"
#include <NimbleCommander/Core/Theming/Theme.h>
#include <Base/dispatch_cpp.h>
#include <Utility/StringExtras.h>

using namespace nc;
using namespace nc::term;

@implementation NCTermExternalEditorState {
    std::unique_ptr<SingleTask> m_Task;
    std::unique_ptr<Parser> m_Parser;
    std::unique_ptr<InputTranslator> m_InputTranslator;
    std::unique_ptr<Interpreter> m_Interpreter;
    NCTermScrollView *m_TermScrollView;
    NCGhosttyShellViewHost *m_GhosttyHost;
    std::filesystem::path m_BinaryPath;
    std::string m_Params;
    std::string m_FileTitle;
    NSLayoutConstraint *m_TopLayoutConstraint;
    std::string m_Title;
}

- (id)initWithFrameAndParams:(NSRect)frameRect
                      binary:(const std::filesystem::path &)_binary_path
                      params:(const std::string &)_params
                   fileTitle:(const std::string &)_file_title
{
    self = [super initWithFrame:frameRect];
    if( self ) {
        m_BinaryPath = _binary_path;
        m_Params = _params;
        m_FileTitle = _file_title;

        __weak NCTermExternalEditorState *weak_self = self;

        m_Task = std::make_unique<SingleTask>();
        m_Task->SetOnChildDied([weak_self] {
            dispatch_to_main_queue([weak_self] {
                if( const auto strongself = weak_self ) {
                    if( strongself.window != nil ) {
                        [static_cast<NCMainWindowController *>(strongself.window.delegate)
                            ResignAsWindowState:strongself];
                    }
                }
            });
        });

        if( [self setupGhosttyTerminalIfSelected] ) {
            m_Task->SetOnChildOutput([host = m_GhosttyHost](const void *_d, size_t _sz) {
                [host feedChildOutput:{static_cast<const std::byte *>(_d), _sz}];
            });
            return self;
        }

        m_TermScrollView = [[NCTermScrollView alloc] initWithFrame:self.bounds
                                                       attachToTop:true
                                                          settings:term::TerminalSettings()];
        m_TermScrollView.translatesAutoresizingMaskIntoConstraints = false;
        [self addSubview:m_TermScrollView];
        const auto views = NSDictionaryOfVariableBindings(m_TermScrollView);
        [self addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"|-(==0)-[m_TermScrollView]-(==0)-|"
                                                                     options:0
                                                                     metrics:nil
                                                                       views:views]];
        [self addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"V:|-(==0@250)-[m_TermScrollView]-(==0)-|"
                                                                     options:0
                                                                     metrics:nil
                                                                       views:views]];

        m_InputTranslator = std::make_unique<InputTranslatorImpl>();
        m_InputTranslator->SetOuput([weak_self](std::span<const std::byte> _bytes) {
            if( NCTermExternalEditorState *const me = weak_self; me != nil && me->m_Task )
                me->m_Task->WriteChildInput(static_cast<const void *>(_bytes.data()), _bytes.size());
        });

        ParserImpl::Params parser_params;
        parser_params.error_log = [](std::string_view _error) { std::cerr << _error << '\n'; };
        m_Parser = std::make_unique<ParserImpl>(parser_params);
        m_Task->SetOnChildOutput([parser = m_Parser.get(), weak_self](const void *_d, size_t _sz) {
            auto cmds = parser->Parse({static_cast<const std::byte *>(_d), _sz});
            if( cmds.empty() )
                return;
            dispatch_to_main_queue([weak_self, cmds = std::move(cmds)] {
                if( NCTermExternalEditorState *const me = weak_self ) {
                    if( const auto lock = me->m_TermScrollView.screen.AcquireLock() )
                        me->m_Interpreter->Interpret(cmds);
                    [me->m_TermScrollView.view.fpsDrawer invalidate];
                    [me->m_TermScrollView.view adjustSizes:false];
                }
            });
        });

        m_Interpreter = std::make_unique<InterpreterImpl>(m_TermScrollView.screen);
        m_Interpreter->SetOuput([weak_self](std::span<const std::byte> _bytes) {
            if( NCTermExternalEditorState *const me = weak_self; me != nil && me->m_Task )
                me->m_Task->WriteChildInput(static_cast<const void *>(_bytes.data()), _bytes.size());
        });
        m_Interpreter->SetBell([] { NSBeep(); });
        m_Interpreter->SetTitle([weak_self](const std::string &_title, Interpreter::TitleKind) {
            dispatch_to_main_queue([weak_self, _title] {
                if( NCTermExternalEditorState *const me = weak_self ) {
                    me->m_Title = _title;
                    [me updateTitle];
                }
            });
        });
        m_Interpreter->SetInputTranslator(m_InputTranslator.get());
        m_Interpreter->SetShowCursorChanged([weak_self](bool _show) {
            if( NCTermExternalEditorState *const me = weak_self )
                me->m_TermScrollView.view.showCursor = _show;
        });
        m_Interpreter->SetRequstedMouseEventsChanged([weak_self](Interpreter::RequestedMouseEvents _events) {
            if( NCTermExternalEditorState *const me = weak_self )
                me->m_TermScrollView.view.mouseEvents = _events;
        });
        m_Interpreter->SetScreenResizeAllowed(false);

        [m_TermScrollView.view AttachToInputTranslator:m_InputTranslator.get()];
        m_TermScrollView.onScreenResized = [weak_self](int _sx, int _sy) {
            NCTermExternalEditorState *const me = weak_self;
            if( me == nil )
                return;
            me->m_Interpreter->NotifyScreenResized();
            me->m_Task->ResizeWindow(_sx, _sy);
        };
    }
    return self;
}

- (void)dealloc
{
    [self teardownTerminal];
}

// Stops the editor and detaches every callback that could reach this object or its task, so that a view or
// a queued block outliving the terminal finds nothing to call.
- (void)teardownTerminal
{
    if( m_Task )
        m_Task->Terminate();
    if( m_InputTranslator )
        m_InputTranslator->SetOuput({});
    if( m_TermScrollView ) {
        [m_TermScrollView.view AttachToInputTranslator:nullptr];
        m_TermScrollView.onScreenResized = nil;
    }
    [m_GhosttyHost clearCallbacks];
}

- (bool)setupGhosttyTerminalIfSelected
{
    if( SelectedTerminalBackend() != TerminalBackend::Ghostty )
        return false;
    m_Task->SetAdvertisesTrueColor(true); // Ghostty renders 24-bit colour exactly
    __weak NCTermExternalEditorState *weak_self = self;
    GhosttyShellCallbacks cbs = {
        .on_user_input =
            [weak_self](std::span<const std::byte> _bytes) {
                if( NCTermExternalEditorState *const me = weak_self )
                    me->m_Task->WriteChildInput(static_cast<const void *>(_bytes.data()), _bytes.size());
            },
        .on_terminal_reply =
            [task = m_Task.get()](std::span<const std::byte> _bytes) {
                task->WriteChildInput(_bytes.data(), _bytes.size());
            },
        .on_title_changed =
            [weak_self](std::string_view _title) {
                if( NCTermExternalEditorState *const me = weak_self ) {
                    me->m_Title.assign(_title);
                    [me updateTitle];
                }
            },
        .on_screen_resized =
            [weak_self](int _sx, int _sy) {
                if( NCTermExternalEditorState *const me = weak_self )
                    me->m_Task->ResizeWindow(_sx, _sy);
            },
    };
    m_GhosttyHost = [NCGhosttyShellViewHost createWithFrame:self.bounds
                                                   settings:term::TerminalSettings()
                                                  callbacks:std::move(cbs)];
    if( m_GhosttyHost == nil )
        return false;
    NSView *const ghostty_view = m_GhosttyHost.view;
    ghostty_view.translatesAutoresizingMaskIntoConstraints = false;
    [self addSubview:ghostty_view];
    const auto views = NSDictionaryOfVariableBindings(ghostty_view);
    [self addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"|-(==0)-[ghostty_view]-(==0)-|"
                                                                 options:0
                                                                 metrics:nil
                                                                   views:views]];
    [self addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"V:|-(==0@250)-[ghostty_view]-(==0)-|"
                                                                 options:0
                                                                 metrics:nil
                                                                   views:views]];
    return true;
}

- (NSView *)windowStateContentView
{
    return self;
}

- (NSToolbar *)windowStateToolbar
{
    return nil;
}

- (void)windowStateDidBecomeAssigned
{
    NSView *const active_container = m_GhosttyHost != nil ? m_GhosttyHost.view : m_TermScrollView;
    m_TopLayoutConstraint = [NSLayoutConstraint constraintWithItem:active_container
                                                         attribute:NSLayoutAttributeTop
                                                         relatedBy:NSLayoutRelationEqual
                                                            toItem:self.window.contentLayoutGuide
                                                         attribute:NSLayoutAttributeTop
                                                        multiplier:1
                                                          constant:0];
    m_TopLayoutConstraint.active = true;
    // The title bar is transparent and this view draws no background of its own.
    self.window.backgroundColor = CurrentTheme()->TerminalOverlayColor();
    [self layoutSubtreeIfNeeded];

    const int cols = m_GhosttyHost != nil ? m_GhosttyHost.cols : m_TermScrollView.screen.Width();
    const int rows = m_GhosttyHost != nil ? m_GhosttyHost.rows : m_TermScrollView.screen.Height();
    if( !m_Task->Launch(m_BinaryPath.c_str(), m_Params.c_str(), cols, rows) ) {
        NSBeep();
        __weak NCTermExternalEditorState *weak_self = self;
        dispatch_to_main_queue([weak_self] {
            if( NCTermExternalEditorState *const me = weak_self; me != nil && me.window != nil ) {
                [static_cast<NCMainWindowController *>(me.window.delegate) ResignAsWindowState:me];
            }
        });
        return;
    }

    [self.window makeFirstResponder:(m_GhosttyHost != nil ? m_GhosttyHost.view : m_TermScrollView.view)];
    [self updateTitle];
}

- (void)windowStateWillClose
{
    [self teardownTerminal];
}

- (void)windowStateDidResign
{
    m_TopLayoutConstraint.active = false;
    [self teardownTerminal];
}

- (void)updateTitle
{
    //    auto lock = m_TermScrollView.screen.AcquireLock();
    ////    NSString *title = [NSString stringWithUTF8StdString:m_TermScrollView.screen.Title()];
    //    NSString *title = @"";
    //
    //    if(title.length == 0)
    //        title = [NSString stringWithFormat:@"%@ - %@",
    //                 [NSString stringWithUTF8StdString:m_Task->TaskBinaryName()],
    //                 [NSString stringWithUTF8StdString:m_FileTitle]];
    //
    //    dispatch_or_run_in_main_queue([=]{
    //        self.window.title = title;
    //    });
    const auto &screen_title = m_Title;
    const auto title = [NSString
        stringWithUTF8StdString:screen_title.empty() ? (m_Task->TaskBinaryName() + " - " + m_FileTitle) : screen_title];
    dispatch_or_run_in_main_queue([=] { self.window.title = title; });
}

- (bool)windowStateShouldClose:(NCMainWindowController *) [[maybe_unused]] _sender
{
    return false;
}

@end
