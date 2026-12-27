// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "Tests.h"

#include <GhosttyBackend.h>

#if defined(DAS_ENABLE_GHOSTTY) && DAS_ENABLE_GHOSTTY
#include <GhosttyVTAdapter.h>
#include <ShellTask.h>
#include <SingleTask.h>

#include <Carbon/Carbon.h>

#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstddef>
#include <filesystem>
#include <fstream>
#include <mutex>
#include <span>
#include <string>
#include <string_view>
#endif

#pragma clang diagnostic ignored "-Wframe-larger-than="

#define PREFIX "nc::term::GhosttyShellTask "

#if defined(DAS_ENABLE_GHOSTTY) && DAS_ENABLE_GHOSTTY

TEST_CASE(PREFIX "Live zsh ShellTask preserves CWD, idle !command, ChDir, resize, and DSR reply isolation")
{
    using namespace nc::term;
    using namespace nc::term::ghostty;
    using namespace std::chrono_literals;

    @autoreleasepool {
        const TempTestDir temp_dir;
        const std::filesystem::path dir_path = std::filesystem::weakly_canonical(temp_dir.directory);
        const std::filesystem::path subdir = dir_path / "subdir";
        REQUIRE(std::filesystem::create_directory(subdir));

        std::mutex signal_mtx;
        std::condition_variable signal_cv;
        auto notify = [&] {
            const std::lock_guard lock(signal_mtx);
            signal_cv.notify_all();
        };

        auto wait_until = [&](std::chrono::seconds _timeout, const auto &_pred) -> bool {
            std::unique_lock lock(signal_mtx);
            return signal_cv.wait_for(lock, _timeout, _pred);
        };

        // Callback state must outlive the shell and the adapter if a REQUIRE unwinds the test.
        std::atomic<bool> user_typed_at_prompt{false};
        std::atomic<size_t> terminal_reply_count{0};
        std::atomic<size_t> prompt_count{0};

        GhosttyVTAdapter adapter(60, 12, 8.0, 16.0, 2.0);
        REQUIRE(adapter.IsValid());

        ShellTask shell;
        shell.SetShellPath("/bin/zsh");
        shell.SetEnvVar("PS1", "DC> ");
        shell.AddCustomShellArgument("zsh");
        shell.AddCustomShellArgument("-f");
        shell.ResizeWindow(60, 12);

        adapter.SetCallbacks({
            .on_user_input =
                [&](std::span<const std::byte> _bytes) {
                    if( !_bytes.empty() ) {
                        user_typed_at_prompt.store(true, std::memory_order_release);
                        shell.WriteChildInput(
                            std::string_view(reinterpret_cast<const char *>(_bytes.data()), _bytes.size()));
                    }
                },
            .on_terminal_reply =
                [&](std::span<const std::byte> _bytes) {
                    if( !_bytes.empty() ) {
                        terminal_reply_count.fetch_add(1, std::memory_order_acq_rel);
                        shell.WriteChildInput(
                            std::string_view(reinterpret_cast<const char *>(_bytes.data()), _bytes.size()));
                    }
                },
        });

        shell.SetOnChildOutput([&](std::span<const std::byte> _data) {
            adapter.FeedOutput(_data);
            notify();
        });
        shell.SetOnPwdPrompt([&](std::string_view /*_cwd*/, bool /*_changed*/) {
            user_typed_at_prompt.store(false, std::memory_order_release);
            prompt_count.fetch_add(1, std::memory_order_acq_rel);
            notify();
        });
        shell.SetOnStateChange([&](ShellTask::TaskState /*_state*/) { notify(); });

        REQUIRE(shell.Launch(dir_path));

        // 1. Initial prompt & CWD tracking.
        REQUIRE(wait_until(10s, [&] {
            return prompt_count.load(std::memory_order_acquire) >= 1 && shell.IsAtIdlePrompt() &&
                   adapter.ViewportText().contains("DC>");
        }));
        CHECK(shell.IsCurrentWD(dir_path.string()));

        // 2. Terminal DSR reply routes through on_terminal_reply without tripping user_typed_at_prompt.
        adapter.FeedOutput("\x1b[5n");
        CHECK(terminal_reply_count.load(std::memory_order_acquire) >= 1);
        CHECK(!user_typed_at_prompt.load(std::memory_order_acquire));

        // 3. Idle !command executes cleanly and renders through GhosttyVTAdapter.
        const size_t prompts_before_cmd = prompt_count.load(std::memory_order_acquire);
        CHECK(shell.WriteCommandAtIdlePrompt("printf 'GHOSTTY_SHELLTASK_OK\\n'\n") == ShellTask::CommandResult::Sent);
        REQUIRE(wait_until(10s, [&] {
            return prompt_count.load(std::memory_order_acquire) > prompts_before_cmd && shell.IsAtIdlePrompt() &&
                   adapter.ViewportText().contains("GHOSTTY_SHELLTASK_OK");
        }));

        // 4. ShellTask::ChDir updates CWD cleanly while Ghostty consumes PTY output.
        const size_t prompts_before_cd = prompt_count.load(std::memory_order_acquire);
        shell.ChDir(subdir);
        REQUIRE(wait_until(10s, [&] {
            return prompt_count.load(std::memory_order_acquire) > prompts_before_cd &&
                   shell.IsCurrentWD(subdir.string()) && shell.IsAtIdlePrompt();
        }));

        // 5. Coordinated resize matches stty size.
        REQUIRE(adapter.Resize(72, 18, 8.0, 16.0, 2.0));
        shell.ResizeWindow(72, 18);
        const size_t prompts_before_stty = prompt_count.load(std::memory_order_acquire);
        CHECK(shell.WriteCommandAtIdlePrompt("stty size\n") == ShellTask::CommandResult::Sent);
        REQUIRE(wait_until(10s, [&] {
            return prompt_count.load(std::memory_order_acquire) > prompts_before_stty && shell.IsAtIdlePrompt() &&
                   adapter.ViewportText().contains("18 72");
        }));

        shell.Terminate();
    }
}

TEST_CASE(PREFIX "Side-terminal workflow preserves prompt-clean checks, occupied rows, folder sync, and teardown")
{
    using namespace nc::term;
    using namespace nc::term::ghostty;
    using namespace std::chrono_literals;

    @autoreleasepool {
        const TempTestDir temp_dir;
        const std::filesystem::path dir_path = std::filesystem::weakly_canonical(temp_dir.directory);
        const std::filesystem::path subdir = dir_path / "sync_target";
        REQUIRE(std::filesystem::create_directory(subdir));

        std::mutex signal_mtx;
        std::condition_variable signal_cv;
        auto notify = [&] {
            const std::lock_guard lock(signal_mtx);
            signal_cv.notify_all();
        };
        auto wait_until = [&](std::chrono::seconds _timeout, const auto &_pred) -> bool {
            std::unique_lock lock(signal_mtx);
            return signal_cv.wait_for(lock, _timeout, _pred);
        };

        std::atomic<bool> user_typed{false};
        std::atomic<size_t> prompt_count{0};
        std::atomic<size_t> late_callbacks{0};
        std::atomic<bool> torn_down{false};

        GhosttyVTAdapter adapter(60, 12, 8.0, 16.0, 2.0);
        REQUIRE(adapter.IsValid());

        ShellTask shell;
        shell.SetShellPath("/bin/zsh");
        shell.SetEnvVar("PS1", "DC> ");
        shell.AddCustomShellArgument("zsh");
        shell.AddCustomShellArgument("-f");
        shell.ResizeWindow(60, 12);

        adapter.SetCallbacks({
            .on_user_input =
                [&](std::span<const std::byte> _bytes) {
                    if( !_bytes.empty() ) {
                        user_typed.store(true, std::memory_order_release);
                        shell.WriteChildInput(
                            std::string_view(reinterpret_cast<const char *>(_bytes.data()), _bytes.size()));
                    }
                },
            .on_terminal_reply =
                [&](std::span<const std::byte> _bytes) {
                    if( !_bytes.empty() ) {
                        shell.WriteChildInput(
                            std::string_view(reinterpret_cast<const char *>(_bytes.data()), _bytes.size()));
                    }
                },
        });

        shell.SetOnChildOutput([&](std::span<const std::byte> _data) {
            if( torn_down.load(std::memory_order_acquire) )
                late_callbacks.fetch_add(1, std::memory_order_acq_rel);
            adapter.FeedOutput(_data);
            notify();
        });
        shell.SetOnPwdPrompt([&](std::string_view /*_cwd*/, bool /*_changed*/) {
            if( torn_down.load(std::memory_order_acquire) )
                late_callbacks.fetch_add(1, std::memory_order_acq_rel);
            user_typed.store(false, std::memory_order_release);
            prompt_count.fetch_add(1, std::memory_order_acq_rel);
            notify();
        });
        shell.SetOnStateChange([&](ShellTask::TaskState /*_state*/) { notify(); });

        REQUIRE(shell.Launch(dir_path));

        // Wait for initial clean prompt and verify occupied row count is strictly below full height.
        REQUIRE(wait_until(10s, [&] {
            return prompt_count.load(std::memory_order_acquire) >= 1 && shell.IsAtIdlePrompt() &&
                   adapter.ViewportText().contains("DC>");
        }));
        const PromptLineSnapshot initial_prompt = adapter.CapturePromptLine();
        REQUIRE(initial_prompt.valid);
        CHECK(adapter.OccupiedViewportRows() < 12);
        CHECK(GhosttyVTAdapter::IsPromptLineClean(initial_prompt, adapter.CapturePromptLine()));

        // Typing partial input marks prompt dirty; backspacing restores clean prompt display.
        REQUIRE(adapter.CommitText("hi"));
        CHECK(user_typed.load(std::memory_order_acquire));
        REQUIRE(wait_until(10s, [&] { return adapter.ViewportText().contains("DC> hi"); }));
        CHECK(!GhosttyVTAdapter::IsPromptLineClean(initial_prompt, adapter.CapturePromptLine()));

        for( int i = 0; i < 2; ++i ) {
            REQUIRE(adapter.EncodeKeyEvent({
                .action = GHOSTTY_KEY_ACTION_PRESS,
                .mac_key_code = kVK_Delete,
            }));
        }
        REQUIRE(wait_until(
            10s, [&] { return GhosttyVTAdapter::IsPromptLineClean(initial_prompt, adapter.CapturePromptLine()); }));

        // Moving cursor back to prompt start with text still to its right stays dirty.
        REQUIRE(adapter.CommitText("ab"));
        REQUIRE(wait_until(10s, [&] { return adapter.ViewportText().contains("DC> ab"); }));
        for( int i = 0; i < 2; ++i ) {
            REQUIRE(adapter.EncodeKeyEvent({
                .action = GHOSTTY_KEY_ACTION_PRESS,
                .mac_key_code = kVK_LeftArrow,
            }));
        }
        REQUIRE(wait_until(10s, [&] {
            const auto cur = adapter.CaptureCursor();
            return cur.in_viewport && static_cast<int>(cur.x) == initial_prompt.cursor_x;
        }));
        CHECK(!GhosttyVTAdapter::IsPromptLineClean(initial_prompt, adapter.CapturePromptLine()));

        // Ctrl+C cancels the line and draws a fresh prompt on the next row; ChDir then synchronizes folder cleanly.
        REQUIRE(adapter.EncodeKeyEvent({
            .action = GHOSTTY_KEY_ACTION_PRESS,
            .mac_key_code = kVK_ANSI_C,
            .modifier_flags = NSEventModifierFlagControl,
            .unshifted_codepoint = 'c',
        }));
        REQUIRE(wait_until(10s, [&] {
            const auto cur = adapter.CaptureCursor();
            return cur.in_viewport && static_cast<int>(cur.y) > initial_prompt.cursor_y &&
                   static_cast<int>(cur.x) == initial_prompt.cursor_x && shell.IsAtIdlePrompt();
        }));
        const size_t prompts_before_cd = prompt_count.load(std::memory_order_acquire);
        shell.ChDir(subdir);
        REQUIRE(wait_until(10s, [&] {
            return prompt_count.load(std::memory_order_acquire) > prompts_before_cd &&
                   shell.IsCurrentWD(subdir.string()) && shell.IsAtIdlePrompt();
        }));

        // Fill scrollback so occupied rows reach full height, then drain callbacks and terminate cleanly.
        const size_t prompts_before_seq = prompt_count.load(std::memory_order_acquire);
        CHECK(shell.WriteCommandAtIdlePrompt("seq 1 40\n") == ShellTask::CommandResult::Sent);
        REQUIRE(wait_until(10s, [&] {
            return prompt_count.load(std::memory_order_acquire) > prompts_before_seq &&
                   adapter.OccupiedViewportRows() == 12;
        }));

        shell.SetOnChildOutput({});
        shell.SetOnPwdPrompt({});
        shell.SetOnStateChange({});
        torn_down.store(true, std::memory_order_release);
        shell.Terminate();
        adapter.SetCallbacks({});
        CHECK(late_callbacks.load(std::memory_order_acquire) == 0);
    }
}

TEST_CASE(PREFIX "SingleTask external editor flow preserves output, title, input, resize, and exit")
{
    using namespace nc::term;
    using namespace nc::term::ghostty;
    using namespace std::chrono_literals;

    @autoreleasepool {
        const TempTestDir temp_dir;
        const std::filesystem::path script_path = temp_dir.directory / "single_task_editor.sh";
        {
            std::ofstream script(script_path);
            REQUIRE(script.is_open());
            script << "#!/bin/sh\n"
                      "printf '\\033]2;editor-title\\007READY\\n'\n"
                      "IFS= read -r line\n"
                      "printf 'ECHO:%s\\n' \"$line\"\n";
        }

        std::mutex signal_mtx;
        std::condition_variable signal_cv;
        auto notify = [&] {
            const std::lock_guard lock(signal_mtx);
            signal_cv.notify_all();
        };
        auto wait_until = [&](std::chrono::seconds _timeout, const auto &_pred) -> bool {
            std::unique_lock lock(signal_mtx);
            return signal_cv.wait_for(lock, _timeout, _pred);
        };

        std::string observed_title;
        std::atomic<bool> child_died{false};

        GhosttyVTAdapter adapter(50, 10, 8.0, 16.0, 2.0);
        REQUIRE(adapter.IsValid());

        SingleTask task;
        adapter.SetCallbacks({
            .on_user_input =
                [&](std::span<const std::byte> _bytes) {
                    if( !_bytes.empty() )
                        task.WriteChildInput(_bytes.data(), _bytes.size());
                },
            .on_terminal_reply =
                [&](std::span<const std::byte> _bytes) {
                    if( !_bytes.empty() )
                        task.WriteChildInput(_bytes.data(), _bytes.size());
                },
            .on_title_changed =
                [&](std::string_view _title) {
                    {
                        const std::lock_guard lock(signal_mtx);
                        observed_title.assign(_title);
                    }
                    signal_cv.notify_all();
                },
        });

        task.SetOnChildOutput([&](const void *_data, size_t _sz) {
            adapter.FeedOutput({static_cast<const std::byte *>(_data), _sz});
            notify();
        });
        task.SetOnChildDied([&] {
            child_died.store(true, std::memory_order_release);
            notify();
        });

        REQUIRE(task.Launch("/bin/sh", script_path.c_str(), 50, 10));

        REQUIRE(wait_until(
            10s, [&] { return observed_title == "editor-title" && adapter.ViewportText().contains("READY"); }));

        SECTION("The editor receives keyboard text after resizing and exits")
        {
            CHECK(adapter.Resize(64, 16, 8.0, 16.0, 2.0));
            task.ResizeWindow(64, 16);
            CHECK(adapter.CommitText("saved\r"));
            CHECK(wait_until(10s, [&] {
                return child_died.load(std::memory_order_acquire) && adapter.ViewportText().contains("ECHO:saved");
            }));
        }

        SECTION("Explicit teardown drains the reader while the editor is waiting for input")
        {
            task.Terminate();
            CHECK_FALSE(child_died.load(std::memory_order_acquire));
        }

        task.SetOnChildOutput({});
        adapter.SetCallbacks({});
    }
}

#else

TEST_CASE(PREFIX "Legacy build omits Ghostty backend")
{
    CHECK(!nc::term::IsGhosttyBackendCompiledIn());
}

#endif // defined(DAS_ENABLE_GHOSTTY) && DAS_ENABLE_GHOSTTY
