// Copyright (C) 2015-2025 Michael Kazakov. Subject to GNU General Public License version 3.
#include <Base/CommonPaths.h>
#include <Term/ShellTask.h>
#include <Term/Screen.h>
#include <Term/ParserImpl.h>
#include <Term/View.h>
#include <Term/ScrollView.h>
#include <Term/InputTranslatorImpl.h>
#include <Term/InterpreterImpl.h>
#include <NimbleCommander/Bootstrap/Config.h>
#include <NimbleCommander/States/Terminal/GhosttyShellViewHost.h>
#include <NimbleCommander/States/Terminal/SettingsAdaptor.h>
#include <NimbleCommander/States/Terminal/TerminalBackend.h>
#include <NimbleCommander/States/Terminal/TerminalLaunch.h>
#include <NimbleCommander/Core/Theming/Theme.h>
#include "FilePanelOverlappedTerminal.h"
#include "../Helpers/PanelCommandLine.h"
#include <Base/dispatch_cpp.h>
#include <Utility/StringExtras.h>
#include <Utility/ObjCpp.h>
#include <algorithm>
#include <atomic>
#include <vector>

using namespace nc;
using namespace nc::term;
using namespace std::literals;

static const auto g_BashPromptInputDelay = 10ms;
static const auto g_TaskStartInputDelay = 50ms;
static const auto g_LongProcessDelay = 100ms;
static const auto g_HintBarHeight = 20.;

using nc::panel::cmdline::RunResult;

static nc::panel::cmdline::ShellKind ShellKindOf(ShellTask::ShellType _type) noexcept
{
    switch( _type ) {
        case ShellTask::ShellType::Bash:
            return nc::panel::cmdline::ShellKind::Bash;
        case ShellTask::ShellType::ZSH:
            return nc::panel::cmdline::ShellKind::ZSH;
        case ShellTask::ShellType::TCSH:
            return nc::panel::cmdline::ShellKind::TCSH;
        case ShellTask::ShellType::Unknown:
            return nc::panel::cmdline::ShellKind::Unknown;
    }
    return nc::panel::cmdline::ShellKind::Unknown;
}

@implementation FilePanelOverlappedTerminal {
    NCTermScrollView *m_TermScrollView;
    NCGhosttyShellViewHost *m_GhosttyHost;
    NSLayoutConstraint *m_TermScrollViewBottom;
    NSTextField *m_HintLabel;
    NSBox *m_HintBar;
    std::unique_ptr<ShellTask> m_Task;
    std::unique_ptr<Parser> m_Parser;
    std::unique_ptr<InputTranslator> m_InputTranslator;
    std::unique_ptr<Interpreter> m_Interpreter;
    std::string m_InitalWD;
    std::function<void()> m_OnShellCWDChanged;
    std::function<void()> m_OnShellFirstPrompt;
    std::function<void()> m_OnLongTaskStarted;
    std::function<void()> m_OnLongTaskFinished;
    std::function<void()> m_OnShellDied;
    int m_BashCommandStartX;
    int m_BashCommandStartY;
    std::vector<char32_t> m_PromptLineTail;
    std::string m_PendingChDir;
    uint64_t m_PendingChDirInputSeq;
    uint64_t m_PendingChDirOwnerId;
    uint64_t m_NextChDirId;
    uint64_t m_RunShellChDirIdBase;
    std::atomic_bool m_HasUserInputSincePrompt;
    std::atomic_uint64_t m_ActiveChDirId;
    std::atomic_uint64_t m_PromptSeq;
    std::atomic_uint64_t m_UserInputSeq;
    std::atomic_uint64_t m_ChDirCancelSeq;
    // Like m_HasUserInputSincePrompt, for commands from the command line, which check it rather than isShellVirgin: it
    // also keeps text typed before the first prompt of a new shell, and a command line that couldn't be written whole.
    nc::panel::cmdline::TypedAtPrompt m_TypedAtPrompt;
    volatile bool m_RunningLongTask;
}

@synthesize onShellCWDChanged = m_OnShellCWDChanged;
@synthesize onShellFirstPrompt = m_OnShellFirstPrompt;
@synthesize onLongTaskStarted = m_OnLongTaskStarted;
@synthesize onLongTaskFinished = m_OnLongTaskFinished;
@synthesize onShellDied = m_OnShellDied;

- (id)initWithFrame:(NSRect)frameRect
{
    self = [super initWithFrame:frameRect];
    if( self ) {
        m_BashCommandStartX = m_BashCommandStartY = 0;
        m_PendingChDirInputSeq = 0;
        m_PendingChDirOwnerId = 0;
        m_NextChDirId = 1;
        m_RunShellChDirIdBase = 1;
        m_HasUserInputSincePrompt = false;
        m_ActiveChDirId = 0;
        m_PromptSeq = 0;
        m_UserInputSeq = 0;
        m_ChDirCancelSeq = 0;
        m_RunningLongTask = false;
        m_InitalWD = nc::base::CommonPaths::Home();
        __weak FilePanelOverlappedTerminal *weak_self = self;

        m_Task = std::make_unique<ShellTask>();
        m_Task->SetOnChildOutput([weak_self](const std::span<const std::byte> _data) {
            [static_cast<FilePanelOverlappedTerminal *>(weak_self) onChildOutput:_data];
        });
        m_Task->SetOnPwdPrompt([weak_self](const std::string_view _cwd, bool _changed) {
            [static_cast<FilePanelOverlappedTerminal *>(weak_self) onBashPrompt:_cwd cwdChanged:_changed];
        });
        m_Task->SetOnStateChange([weak_self](ShellTask::TaskState _state) {
            [static_cast<FilePanelOverlappedTerminal *>(weak_self) onTaskStateChanged:_state];
        });

        if( [self setupGhosttyTerminalIfSelected] )
            return self;

        m_TermScrollView = [[NCTermScrollView alloc] initWithFrame:self.bounds
                                                       attachToTop:false
                                                          settings:TerminalSettings()];
        m_TermScrollView.translatesAutoresizingMaskIntoConstraints = false;
        m_TermScrollView.view.reportsSizeByOccupiedContent = true;
        m_TermScrollView.overlapped = true;
        [self addSubview:m_TermScrollView];
        [self addConstraints:[NSLayoutConstraint
                                 constraintsWithVisualFormat:@"|-(==0)-[m_TermScrollView]-(==0)-|"
                                                     options:0
                                                     metrics:nil
                                                       views:NSDictionaryOfVariableBindings(m_TermScrollView)]];
        [m_TermScrollView.topAnchor constraintEqualToAnchor:self.topAnchor].active = true;
        m_TermScrollViewBottom = [m_TermScrollView.bottomAnchor constraintEqualToAnchor:self.bottomAnchor];
        m_TermScrollViewBottom.active = true;

        // input translator
        m_InputTranslator = std::make_unique<InputTranslatorImpl>();
        m_InputTranslator->SetOuput([weak_self](std::span<const std::byte> _bytes) {
            FilePanelOverlappedTerminal *const me = weak_self;
            if( me == nil || !me->m_Task )
                return;
            if( !_bytes.empty() ) {
                const bool is_ctrl_c_at_prompt = _bytes.size() == 1 && _bytes[0] == std::byte{0x03} &&
                                                 me->m_Task->State() == ShellTask::TaskState::Shell;
                [me recordUserInputWithHasText:!is_ctrl_c_at_prompt];
                // Text typed at the prompt would become a part of a command from the command line.
                me->m_TypedAtPrompt.Typed(
                    std::string_view(reinterpret_cast<const char *>(_bytes.data()), _bytes.size()),
                    me->m_Task->State() == ShellTask::TaskState::Shell,
                    _bytes.size() != 1 || _bytes[0] != std::byte{0x03} || me->m_Task->IsAtIdlePrompt());
            }
            me->m_Task->WriteChildInput(std::string_view(reinterpret_cast<const char *>(_bytes.data()), _bytes.size()));
        });

        // parser
        ParserImpl::Params parser_params;
        parser_params.error_log = [](std::string_view _error) { std::cerr << _error << '\n'; };
        m_Parser = std::make_unique<ParserImpl>(parser_params);

        // interpreter
        m_Interpreter = std::make_unique<InterpreterImpl>(m_TermScrollView.screen);
        m_Interpreter->SetOuput([weak_self](std::span<const std::byte> _bytes) {
            if( FilePanelOverlappedTerminal *const me = weak_self; me != nil && me->m_Task )
                me->m_Task->WriteChildInput(
                    std::string_view(reinterpret_cast<const char *>(_bytes.data()), _bytes.size()));
        });
        m_Interpreter->SetBell([] { NSBeep(); });
        m_Interpreter->SetTitle([](const std::string &, Interpreter::TitleKind) { /* deliberately nothing*/ });
        m_Interpreter->SetInputTranslator(m_InputTranslator.get());
        m_Interpreter->SetShowCursorChanged([weak_self](bool _show) {
            if( FilePanelOverlappedTerminal *const me = weak_self )
                me->m_TermScrollView.view.showCursor = _show;
        });
        m_Interpreter->SetRequstedMouseEventsChanged([weak_self](Interpreter::RequestedMouseEvents _events) {
            if( FilePanelOverlappedTerminal *const me = weak_self )
                me->m_TermScrollView.view.mouseEvents = _events;
        });
        m_Interpreter->SetScreenResizeAllowed(false);

        [m_TermScrollView.view AttachToInputTranslator:m_InputTranslator.get()];
        m_TermScrollView.onScreenResized = [weak_self](int _sx, int _sy) {
            FilePanelOverlappedTerminal *const me = weak_self;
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

- (bool)setupGhosttyTerminalIfSelected
{
    if( SelectedTerminalBackend() != TerminalBackend::Ghostty )
        return false;
    m_Task->SetAdvertisesTrueColor(true); // Ghostty renders 24-bit colour exactly
    __weak FilePanelOverlappedTerminal *weak_self = self;
    GhosttyShellCallbacks cbs = {
        .on_user_input =
            [weak_self](std::span<const std::byte> _bytes) {
                FilePanelOverlappedTerminal *const me = weak_self;
                if( me == nil )
                    return;
                if( !_bytes.empty() ) {
                    const bool is_ctrl_c_at_prompt = _bytes.size() == 1 && _bytes[0] == std::byte{0x03} &&
                                                     me->m_Task->State() == ShellTask::TaskState::Shell;
                    [me recordUserInputWithHasText:!is_ctrl_c_at_prompt];
                    // Text typed at the prompt would become a part of a command from the command line.
                    me->m_TypedAtPrompt.Typed(
                        std::string_view(reinterpret_cast<const char *>(_bytes.data()), _bytes.size()),
                        me->m_Task->State() == ShellTask::TaskState::Shell,
                        _bytes.size() != 1 || _bytes[0] != std::byte{0x03} || me->m_Task->IsAtIdlePrompt());
                }
                me->m_Task->WriteChildInput(
                    std::string_view(reinterpret_cast<const char *>(_bytes.data()), _bytes.size()));
            },
        .on_terminal_reply =
            [weak_self](std::span<const std::byte> _bytes) {
                if( FilePanelOverlappedTerminal *const me = weak_self ) {
                    me->m_Task->WriteChildInput(
                        std::string_view(reinterpret_cast<const char *>(_bytes.data()), _bytes.size()));
                }
            },
        .on_title_changed = {},
        .on_screen_resized =
            [weak_self](int _sx, int _sy) {
                if( FilePanelOverlappedTerminal *const me = weak_self )
                    me->m_Task->ResizeWindow(_sx, _sy);
            },
    };
    m_GhosttyHost = [NCGhosttyShellViewHost createWithFrame:self.bounds
                                                   settings:TerminalSettings()
                                                  callbacks:std::move(cbs)];
    if( m_GhosttyHost == nil )
        return false;
    m_GhosttyHost.attachToBottom = true;
    NSView *const ghostty_view = m_GhosttyHost.view;
    ghostty_view.translatesAutoresizingMaskIntoConstraints = false;
    [self addSubview:ghostty_view];
    [self addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"|-(==0)-[ghostty_view]-(==0)-|"
                                                                 options:0
                                                                 metrics:nil
                                                                   views:NSDictionaryOfVariableBindings(ghostty_view)]];
    [ghostty_view.topAnchor constraintEqualToAnchor:self.topAnchor].active = true;
    m_TermScrollViewBottom = [ghostty_view.bottomAnchor constraintEqualToAnchor:self.bottomAnchor];
    m_TermScrollViewBottom.active = true;
    return true;
}

- (NSString *)hint
{
    return m_HintLabel ? m_HintLabel.stringValue : nil;
}

- (void)setHint:(NSString *)_hint
{
    if( _hint == nil ) {
        [m_HintBar removeFromSuperview];
        m_HintBar = nil;
        m_HintLabel = nil;
        m_TermScrollViewBottom.constant = 0.;
        return;
    }

    if( m_HintBar == nil ) {
        const auto theme = nc::CurrentTheme();
        m_HintBar = [[NSBox alloc] initWithFrame:NSMakeRect(0, 0, 100, g_HintBarHeight)];
        m_HintBar.translatesAutoresizingMaskIntoConstraints = false;
        m_HintBar.boxType = NSBoxCustom;
        m_HintBar.borderWidth = 0.;
        m_HintBar.contentViewMargins = NSMakeSize(0, 0);
        m_HintBar.fillColor = theme->FilePanelsFooterInactiveBackgroundColor();

        m_HintLabel = [NSTextField labelWithString:@""];
        m_HintLabel.translatesAutoresizingMaskIntoConstraints = false;
        m_HintLabel.font = theme->FilePanelsFooterFont();
        m_HintLabel.textColor = theme->FilePanelsFooterTextColor();
        m_HintLabel.alignment = NSTextAlignmentCenter;
        m_HintLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        [m_HintLabel setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                              forOrientation:NSLayoutConstraintOrientationHorizontal];
        [m_HintBar addSubview:m_HintLabel];
        [self addSubview:m_HintBar];

        [NSLayoutConstraint activateConstraints:@[
            [m_HintBar.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
            [m_HintBar.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
            [m_HintBar.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
            [m_HintBar.heightAnchor constraintEqualToConstant:g_HintBarHeight],
            [m_HintLabel.leadingAnchor constraintEqualToAnchor:m_HintBar.leadingAnchor constant:6.],
            [m_HintLabel.trailingAnchor constraintEqualToAnchor:m_HintBar.trailingAnchor constant:-6.],
            [m_HintLabel.centerYAnchor constraintEqualToAnchor:m_HintBar.centerYAnchor]
        ]];
        m_TermScrollViewBottom.constant = -g_HintBarHeight;
    }
    m_HintLabel.stringValue = _hint;
}

- (void)onChildOutput:(std::span<const std::byte>)_data
{
    dispatch_assert_background_queue();

    if( m_GhosttyHost != nil ) {
        [m_GhosttyHost feedChildOutput:_data];
        if( !m_HasUserInputSincePrompt.load(std::memory_order_acquire) &&
            m_Task->State() == ShellTask::TaskState::Shell ) {
            [m_GhosttyHost capturePromptSnapshot];
        }
        return;
    }

    auto cmds = m_Parser->Parse(_data);
    if( cmds.empty() )
        return;

    __weak FilePanelOverlappedTerminal *weak_self = self;

    dispatch_to_main_queue([weak_self, cmds = std::move(cmds)] {
        FilePanelOverlappedTerminal *const me = weak_self;
        if( !me )
            return;
        if( const auto lock = me->m_TermScrollView.screen.AcquireLock() ) {
            me->m_Interpreter->Interpret(cmds);
            if( !me->m_HasUserInputSincePrompt.load(std::memory_order_acquire) &&
                me->m_Task->State() == ShellTask::TaskState::Shell ) {
                [me capturePromptPositionLocked];
            }
        }
        [me->m_TermScrollView.view.fpsDrawer invalidate];
        [me->m_TermScrollView.view adjustSizes:false];
    });
}

- (void)recordUserInputWithHasText:(bool)_has_text
{
    m_ChDirCancelSeq.fetch_add(1, std::memory_order_acq_rel);
    if( _has_text ) {
        m_UserInputSeq.fetch_add(1, std::memory_order_acq_rel);
        m_HasUserInputSincePrompt.store(true, std::memory_order_release);
    }
    else {
        m_HasUserInputSincePrompt.store(false, std::memory_order_release);
    }
    if( dispatch_is_main_queue() ) {
        m_PendingChDir.clear();
        m_PendingChDirInputSeq = 0;
        m_PendingChDirOwnerId = 0;
    }
    else {
        __weak FilePanelOverlappedTerminal *weak_self = self;
        dispatch_to_main_queue([weak_self] {
            if( FilePanelOverlappedTerminal *const me = weak_self ) {
                me->m_PendingChDir.clear();
                me->m_PendingChDirInputSeq = 0;
                me->m_PendingChDirOwnerId = 0;
            }
        });
    }
}

- (void)onBashPrompt:(std::string_view) [[maybe_unused]] _cwd cwdChanged:(bool)_changed
{
    dispatch_assert_background_queue();
    // Sample cancellation and user-input baselines before publishing first-prompt readiness so a command
    // sent immediately after m_PromptSeq becomes non-zero is guaranteed to advance m_ChDirCancelSeq past it.
    const uint64_t cancel_seq_at_prompt = m_ChDirCancelSeq.load(std::memory_order_acquire);
    const uint64_t input_seq_at_prompt = m_UserInputSeq.load(std::memory_order_acquire);
    const bool is_first_prompt = (m_PromptSeq.fetch_add(1, std::memory_order_acq_rel) == 0);
    const bool had_input_before_prompt = m_HasUserInputSincePrompt.exchange(false, std::memory_order_acq_rel);
    const uint64_t input_seq_after_exchange = m_UserInputSeq.load(std::memory_order_acquire);
    if( input_seq_after_exchange != input_seq_at_prompt )
        m_HasUserInputSincePrompt.store(true, std::memory_order_release);
    const bool had_input_before_this_prompt =
        had_input_before_prompt || input_seq_after_exchange != input_seq_at_prompt;
    const bool had_input_before_first_prompt = is_first_prompt && had_input_before_this_prompt;
    m_TypedAtPrompt.Prompt();
    const uint64_t completed_chdir_id = m_ActiveChDirId.exchange(0, std::memory_order_acq_rel);

    __weak FilePanelOverlappedTerminal *weak_self = self;
    dispatch_to_main_queue_after(g_BashPromptInputDelay, [weak_self] {
        if( FilePanelOverlappedTerminal *const me = weak_self ) {
            if( !me->m_HasUserInputSincePrompt.load(std::memory_order_acquire) )
                [me guessWhereCommandLineIs];
        }
    });

    if( is_first_prompt ) {
        dispatch_to_main_queue([weak_self, had_input_before_first_prompt, cancel_seq_at_prompt] {
            if( FilePanelOverlappedTerminal *const me = weak_self ) {
                bool replayed = false;
                if( !me->m_PendingChDir.empty() && me->m_PendingChDirOwnerId == 0 ) {
                    auto next = std::move(me->m_PendingChDir);
                    const uint64_t pending_seq = me->m_PendingChDirInputSeq;
                    me->m_PendingChDir.clear();
                    me->m_PendingChDirInputSeq = 0;
                    me->m_PendingChDirOwnerId = 0;
                    if( !had_input_before_first_prompt && pending_seq == cancel_seq_at_prompt &&
                        me->m_ChDirCancelSeq.load(std::memory_order_acquire) == pending_seq && me.isShellVirgin ) {
                        [me changeWorkingDirectory:next];
                        replayed = true;
                    }
                }
                if( !replayed && !had_input_before_first_prompt && me->m_NextChDirId == me->m_RunShellChDirIdBase &&
                    me->m_ChDirCancelSeq.load(std::memory_order_acquire) == cancel_seq_at_prompt &&
                    me->m_OnShellFirstPrompt ) {
                    me->m_OnShellFirstPrompt();
                }
            }
        });
    }
    else if( completed_chdir_id != 0 ) {
        dispatch_to_main_queue([weak_self, had_input_before_this_prompt, cancel_seq_at_prompt, completed_chdir_id] {
            if( FilePanelOverlappedTerminal *const me = weak_self ) {
                if( !me->m_PendingChDir.empty() && me->m_PendingChDirOwnerId == completed_chdir_id ) {
                    auto next = std::move(me->m_PendingChDir);
                    const uint64_t pending_seq = me->m_PendingChDirInputSeq;
                    me->m_PendingChDir.clear();
                    me->m_PendingChDirInputSeq = 0;
                    me->m_PendingChDirOwnerId = 0;
                    if( !had_input_before_this_prompt && pending_seq == cancel_seq_at_prompt &&
                        me->m_ChDirCancelSeq.load(std::memory_order_acquire) == pending_seq && me.isShellVirgin ) {
                        [me changeWorkingDirectory:next];
                    }
                }
            }
        });
    }
    else if( _changed ) {
        dispatch_to_main_queue([weak_self] {
            if( FilePanelOverlappedTerminal *const me = weak_self ) {
                if( me->m_OnShellCWDChanged )
                    me->m_OnShellCWDChanged();
            }
        });
    }
}

- (void)onTaskStateChanged:(ShellTask::TaskState)_state
{
    __weak FilePanelOverlappedTerminal *weak_self = self;
    if( _state == ShellTask::TaskState::Dead ) {
        dispatch_to_main_queue([weak_self] {
            FilePanelOverlappedTerminal *const me = weak_self;
            if( me ) {
                // The callback can terminate this terminal and clear its handlers.
                const auto on_died = me->m_OnShellDied;
                if( on_died )
                    on_died();
            }
        });
    }
    if( _state == ShellTask::TaskState::ProgramInternal || _state == ShellTask::TaskState::ProgramExternal ) {
        dispatch_to_main_queue_after(g_TaskStartInputDelay, [weak_self] {
            FilePanelOverlappedTerminal *const me = weak_self;
            if( me == nil )
                return;
            const int task_pid = me->m_Task->ShellChildPID();
            if( task_pid >= 0 )
                dispatch_to_main_queue_after(g_LongProcessDelay, [weak_self, task_pid] {
                    FilePanelOverlappedTerminal *const strong = weak_self;
                    if( strong == nil )
                        return;
                    if( (strong->m_Task->State() == ShellTask::TaskState::ProgramInternal ||
                         strong->m_Task->State() == ShellTask::TaskState::ProgramExternal) &&
                        strong->m_Task->ShellChildPID() == task_pid ) {
                        strong->m_RunningLongTask = true;
                        if( strong->m_OnLongTaskStarted )
                            strong->m_OnLongTaskStarted();
                    }
                });
        });
    }
    else {
        if( m_RunningLongTask ) {
            m_RunningLongTask = false;
            dispatch_to_main_queue([weak_self] {
                if( FilePanelOverlappedTerminal *const me = weak_self ) {
                    if( me->m_OnLongTaskFinished )
                        me->m_OnLongTaskFinished();
                }
            });
        }
    }
}

- (void)capturePromptPositionLocked
{
    m_BashCommandStartX = m_TermScrollView.screen.CursorX();
    m_BashCommandStartY = m_TermScrollView.screen.CursorY();
    m_PromptLineTail.clear();
    if( const auto line = m_TermScrollView.screen.Buffer().LineFromNo(m_BashCommandStartY); !line.empty() ) {
        const auto start_x = std::clamp(m_BashCommandStartX, 0, static_cast<int>(line.size()));
        m_PromptLineTail.reserve(line.size() - static_cast<size_t>(start_x));
        for( size_t i = static_cast<size_t>(start_x); i != line.size(); ++i )
            m_PromptLineTail.push_back(line[i].l);
    }
}

- (void)guessWhereCommandLineIs
{
    if( m_GhosttyHost != nil ) {
        [m_GhosttyHost capturePromptSnapshot];
        return;
    }
    auto lock = m_TermScrollView.screen.AcquireLock();
    [self capturePromptPositionLocked];
}

- (double)bottomGapForLines:(int)_lines_amount
{
    if( m_GhosttyHost != nil )
        return [m_GhosttyHost bottomGapForLines:_lines_amount inContainerHeight:self.frame.size.height];

    if( _lines_amount < 1 )
        return 0;

    const auto screen_lines_amount = m_TermScrollView.screen.Height();
    const auto screen_line_index = screen_lines_amount - _lines_amount;
    if( screen_line_index < 0 )
        return m_TermScrollView.bounds.size.height;

    auto view_pt = [m_TermScrollView.view beginningOfScreenLine:screen_line_index];
    const auto local_pt = NSMakePoint(view_pt.x, self.frame.size.height - view_pt.y - m_TermScrollView.viewInsets.top);
    const auto gap = local_pt.y;
    return std::clamp(gap, 0., self.bounds.size.height);
}

- (int)totalScreenLines
{
    return m_GhosttyHost != nil ? m_GhosttyHost.rows : m_TermScrollView.screen.Height();
}

- (ShellTask::TaskState)state
{
    return m_Task->State();
}

- (NCTermView *)termView
{
    return m_TermScrollView.view;
}

- (NCTermScrollView *)termScrollView
{
    return m_TermScrollView;
}

- (bool)isTerminalFocused
{
    NSResponder *const responder = self.window.firstResponder;
    if( responder == nil )
        return false;
    return responder == (m_GhosttyHost != nil ? m_GhosttyHost.view : m_TermScrollView.view);
}

- (bool)runShell:(const std::string &)_initial_wd
{
    if( !_initial_wd.empty() )
        m_InitalWD = _initial_wd;

    const auto s = m_Task->State();
    if( s == ShellTask::TaskState::Inactive || s == ShellTask::TaskState::Dead ) {
        m_PromptSeq.store(0, std::memory_order_release);
        m_UserInputSeq.store(0, std::memory_order_release);
        m_ChDirCancelSeq.fetch_add(1, std::memory_order_acq_rel);
        m_HasUserInputSincePrompt.store(false, std::memory_order_release);
        m_ActiveChDirId.store(0, std::memory_order_release);
        m_RunShellChDirIdBase = m_NextChDirId;
        m_PendingChDir.clear();
        m_PendingChDirInputSeq = 0;
        m_PendingChDirOwnerId = 0;
        if( m_GhosttyHost != nil && self.superview != nil )
            [self layoutSubtreeIfNeeded];
        ConfigureTerminalShell(*m_Task);
        const int cols = m_GhosttyHost != nil ? m_GhosttyHost.cols : m_TermScrollView.screen.Width();
        const int rows = m_GhosttyHost != nil ? m_GhosttyHost.rows : m_TermScrollView.screen.Height();
        m_Task->ResizeWindow(cols, rows);
        m_TypedAtPrompt.Launched();
        return m_Task->Launch(m_InitalWD.c_str());
    }
    return true;
}

- (bool)hasSupportedShell
{
    return m_Task->GetShellType() != ShellTask::ShellType::Unknown;
}

- (void)changeWorkingDirectory:(const std::string &)_new_dir
{
    if( const uint64_t active_id = m_ActiveChDirId.load(std::memory_order_acquire); active_id != 0 ) {
        if( !m_HasUserInputSincePrompt.load(std::memory_order_acquire) ) {
            m_PendingChDir = _new_dir;
            m_PendingChDirInputSeq = m_ChDirCancelSeq.load(std::memory_order_acquire);
            m_PendingChDirOwnerId = active_id;
        }
        return;
    }
    if( m_Task->State() == ShellTask::TaskState::Shell ) {
        const auto seq = m_PromptSeq.load(std::memory_order_acquire);
        if( seq == 0 ) {
            // Defer programmatic chdir until the first prompt arrives; keep only the latest target folder.
            if( !m_HasUserInputSincePrompt.load(std::memory_order_acquire) ) {
                m_PendingChDir = _new_dir;
                m_PendingChDirInputSeq = m_ChDirCancelSeq.load(std::memory_order_acquire);
                m_PendingChDirOwnerId = 0;
            }
            return;
        }
        m_PendingChDir.clear();
        m_PendingChDirInputSeq = 0;
        m_PendingChDirOwnerId = 0;
        const uint64_t chdir_id = m_NextChDirId++;
        m_ActiveChDirId.store(chdir_id, std::memory_order_release);
        if( !m_Task->ChDir(_new_dir.c_str()) ) {
            uint64_t expected = chdir_id;
            m_ActiveChDirId.compare_exchange_strong(expected, 0, std::memory_order_acq_rel);
        }
    }
}

- (bool)hasSeenFirstPrompt
{
    return m_PromptSeq.load(std::memory_order_acquire) != 0;
}

- (bool)isChDirInProgress
{
    return m_ActiveChDirId.load(std::memory_order_acquire) != 0;
}

- (void)focusTerminal
{
    [self.window makeFirstResponder:(m_GhosttyHost != nil ? m_GhosttyHost.view : m_TermScrollView.view)];
}

- (void)setNonOverlappedHeight:(double)_height
{
    if( m_GhosttyHost != nil ) {
        m_GhosttyHost.overlapped = true;
        m_GhosttyHost.nonOverlappedHeight = _height;
    }
    else {
        m_TermScrollView.nonOverlappedHeight = _height;
    }
}

- (void)setFullNonOverlappedHeight
{
    if( m_GhosttyHost != nil ) {
        m_GhosttyHost.overlapped = true;
        m_GhosttyHost.nonOverlappedHeight = m_GhosttyHost.view.bounds.size.height;
    }
    else {
        m_TermScrollView.nonOverlappedHeight = m_TermScrollView.bounds.size.height;
    }
}

- (void)terminate
{
    dispatch_assert_main_queue();
    m_OnShellCWDChanged = {};
    m_OnShellFirstPrompt = {};
    m_OnLongTaskStarted = {};
    m_OnLongTaskFinished = {};
    m_OnShellDied = {};
    m_ChDirCancelSeq.fetch_add(1, std::memory_order_acq_rel);
    m_ActiveChDirId.store(0, std::memory_order_release);
    m_PendingChDir.clear();
    m_PendingChDirInputSeq = 0;
    m_PendingChDirOwnerId = 0;
    [self teardownTerminal];
}

// Stops the shell and detaches every callback that could reach this object or its task, so that a view or
// a queued block outliving the terminal finds nothing to call.
- (void)teardownTerminal
{
    if( m_Task ) {
        m_Task->SetOnChildOutput({});
        m_Task->SetOnPwdPrompt({});
        m_Task->SetOnStateChange({});
        m_Task->Terminate();
    }
    if( m_InputTranslator )
        m_InputTranslator->SetOuput({});
    if( m_TermScrollView ) {
        [m_TermScrollView.view AttachToInputTranslator:nullptr];
        m_TermScrollView.onScreenResized = nil;
    }
    [m_GhosttyHost clearCallbacks];
}

- (std::string)cwd
{
    return m_Task->CWD();
}

- (void)feedShellWithInput:(const std::string &)_input
{
    if( self.state != ShellTask::TaskState::Shell )
        return;

    if( !Task::IsSafeForShellFeed(_input) ) {
        NSBeep();
        return;
    }

    auto esc = Task::EscapeShellFeed(_input);
    if( !esc.empty() ) {
        esc += ' ';
        [self recordUserInputWithHasText:true];
        m_TypedAtPrompt.Typed(esc, true);
        m_Task->WriteChildInput(esc);
    }
}

- (void)commitShell
{
    if( self.state != ShellTask::TaskState::Shell )
        return;
    [self recordUserInputWithHasText:true];
    m_TypedAtPrompt.Typed("\n", true);
    m_Task->WriteChildInput("\n");
}

- (std::optional<RunResult>)commandLineRefusal
{
    if( self.state != ShellTask::TaskState::Shell || m_PromptSeq.load(std::memory_order_acquire) == 0 ||
        self.isChDirInProgress || !m_Task->IsAtIdlePrompt() )
        return RunResult::Busy;
    // Any input since the prompt counts, also keys that leave the screen as it was, e.g. Escape switching a vi-mode
    // line editor to command mode, or the Ctrl+X prefix: the command would be taken as keys of the editor. Hence not
    // isShellVirgin, which compares the screen.
    if( m_TypedAtPrompt.Any() )
        return RunResult::TextAtPrompt;
    return std::nullopt;
}

- (RunResult)runCommandLine:(const std::string &)_command inFolder:(const std::string &)_folder
{
    dispatch_assert_main_queue();
    if( const std::optional<RunResult> refusal = self.commandLineRefusal )
        return *refusal;
    const auto input = nc::panel::cmdline::ComposeShellInput(
        _command, _folder, m_Task->IsCurrentWD(_folder), ShellKindOf(m_Task->GetShellType()));
    if( !input )
        return input.error();
    // Checked once more together with writing, so that nothing can change in between.
    switch( m_Task->WriteCommandAtIdlePrompt(*input) ) {
        case ShellTask::CommandResult::Sent:
            // Invalidate any deferred chdir without marking the next prompt as having unsubmitted user text:
            // the whole command was already written and a fast command's prompt callback may already have run.
            m_ChDirCancelSeq.fetch_add(1, std::memory_order_acq_rel);
            m_PendingChDir.clear();
            m_PendingChDirInputSeq = 0;
            m_PendingChDirOwnerId = 0;
            return RunResult::Sent;
        case ShellTask::CommandResult::Busy:
            return RunResult::Busy;
        case ShellTask::CommandResult::Failed:
            m_TypedAtPrompt.WriteFailed();
            return RunResult::NotReady;
    }
    return RunResult::NotReady;
}

- (bool)isShellVirgin
{
    if( self.state != ShellTask::TaskState::Shell )
        return false;

    if( !m_HasUserInputSincePrompt.load(std::memory_order_acquire) )
        return true;

    if( m_GhosttyHost != nil )
        return [m_GhosttyHost isPromptLineClean];

    auto lock = m_TermScrollView.screen.AcquireLock();
    if( m_TermScrollView.screen.CursorY() != m_BashCommandStartY ||
        m_TermScrollView.screen.CursorX() != m_BashCommandStartX )
        return false;

    const auto line = m_TermScrollView.screen.Buffer().LineFromNo(m_BashCommandStartY);
    if( line.empty() )
        return false;

    const auto start_x = std::clamp(m_BashCommandStartX, 0, static_cast<int>(line.size()));
    const auto tail_len = line.size() - static_cast<size_t>(start_x);
    if( m_PromptLineTail.size() == tail_len ) {
        for( size_t i = 0; i != tail_len; ++i ) {
            const char32_t cur = line[static_cast<size_t>(start_x) + i].l;
            const char32_t orig = m_PromptLineTail[i];
            const bool cur_blank = (cur == 0 || cur == ' ');
            const bool orig_blank = (orig == 0 || orig == ' ');
            if( cur_blank && orig_blank )
                continue;
            if( cur != orig )
                return false;
        }
        return true;
    }

    return std::all_of(std::begin(line) + start_x, std::end(line), [](const ScreenBuffer::Space &sp) {
        return sp.l == 0 || sp.l == ' ';
    });
}

- (void)runPasteMenu:(const std::vector<std::string> &)_strings
{
    NSMenu *menu = [[NSMenu alloc] init];

    menu.font = m_GhosttyHost != nil ? m_GhosttyHost.font : m_TermScrollView.view.font;

    for( auto &i : _strings ) {
        NSMenuItem *it = [[NSMenuItem alloc] init];
        it.title = [NSString stringWithUTF8StdString:i];
        it.target = self;
        it.action = @selector(handlePasteMenuItem:);
        [menu addItem:it];
    }

    [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(0, 0) inView:self];
}

- (void)handlePasteMenuItem:(id)_sender
{
    if( auto it = objc_cast<NSMenuItem>(_sender) )
        [self feedShellWithInput:it.title.fileSystemRepresentationSafe];
}

- (bool)canFeedShellWithKeyDown:(NSEvent *)event
{
    if( self.state != ShellTask::TaskState::Shell )
        return false;

    static NSCharacterSet *chars;
    static std::once_flag once;
    std::call_once(once, [] {
        NSMutableCharacterSet *const un = [NSMutableCharacterSet new];
        [un formUnionWithCharacterSet:[NSCharacterSet alphanumericCharacterSet]];
        [un formUnionWithCharacterSet:[NSCharacterSet punctuationCharacterSet]];
        [un formUnionWithCharacterSet:[NSCharacterSet symbolCharacterSet]];
        [un formUnionWithCharacterSet:[NSCharacterSet whitespaceCharacterSet]];
        [un formUnionWithCharacterSet:[NSCharacterSet characterSetWithCharactersInString:@"\u007f"]];
        chars = un;
    });

    NSString *str = event.characters;
    if( str.length == 0 )
        return false;

    bool isin = [chars characterIsMember:[str characterAtIndex:0]]; // consider uing UTF-32 here
    return isin;
}

- (bool)feedShellWithKeyDown:(NSEvent *)event
{
    if( [self canFeedShellWithKeyDown:event] ) {
        if( m_GhosttyHost != nil )
            [m_GhosttyHost.view keyDown:event];
        else
            [m_TermScrollView.view keyDown:event];
        return true;
    }

    return false;
}

@end
