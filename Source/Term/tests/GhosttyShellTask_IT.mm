// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "Tests.h"

#include <GhosttyBackend.h>

#if defined(DAS_ENABLE_GHOSTTY) && DAS_ENABLE_GHOSTTY
#include <GhosttyVTAdapter.h>
#include <ShellTask.h>

#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstddef>
#include <filesystem>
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
                   adapter.ViewportText().find("DC>") != std::string::npos;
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
                   adapter.ViewportText().find("GHOSTTY_SHELLTASK_OK") != std::string::npos;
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
                   adapter.ViewportText().find("18 72") != std::string::npos;
        }));

        shell.Terminate();
    }
}

#else

TEST_CASE(PREFIX "Legacy build omits Ghostty backend")
{
    CHECK(!nc::term::IsGhosttyBackendCompiledIn());
}

#endif // defined(DAS_ENABLE_GHOSTTY) && DAS_ENABLE_GHOSTTY
