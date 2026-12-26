// Copyright (C) 2024-2025 Michael Kazakov. Subject to GNU General Public License version 3.
#include "Tests.h"
#include "../source/Highlighting/ClientInternal.h"
#include <Base/CFString.h>
#include <Base/algo.h>
#include <Base/mach_time.h>
#include <CoreFoundation/CoreFoundation.h>
#include <ankerl/unordered_dense.h>
#include <array>
#include <chrono>
#include <condition_variable>
#include <fmt/format.h>
#include <memory>
#include <mutex>
#include <thread>
#include <utility>
#include <vector>

#define PREFIX "hl::Client "

namespace HLClientTests {

using namespace nc::viewer::hl;

[[clang::no_destroy]] static const ankerl::unordered_dense::map<char, nc::viewer::hl::Style> m{
    {'D', nc::viewer::hl::Style::Default},
    {'C', nc::viewer::hl::Style::Comment},
    {'W', nc::viewer::hl::Style::Keyword},
    {'P', nc::viewer::hl::Style::Preprocessor},
    {'N', nc::viewer::hl::Style::Number},
    {'O', nc::viewer::hl::Style::Operator},
    {'I', nc::viewer::hl::Style::Identifier},
    {'S', nc::viewer::hl::Style::String},
};

static bool
WaitWithRunloop(std::chrono::nanoseconds _timeout, std::chrono::nanoseconds _slice, std::function<bool()> _done)
{
    const auto deadline = nc::base::machtime() + _timeout;
    do {
        if( _done() ) {
            return true;
        }
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, std::chrono::duration<double>(_slice).count(), false);
    } while( deadline > nc::base::machtime() );
    return false;
}

TEST_CASE(PREFIX "Bundled Highlighter has a Das Commander sandbox identity")
{
    using nc::base::CFPtr;
    const auto bundle_url = CFPtr<CFURLRef>::adopt(CFBundleCopyBundleURL(CFBundleGetMainBundle()));
    REQUIRE(bundle_url);
    const auto service_url = CFPtr<CFURLRef>::adopt(CFURLCreateWithFileSystemPathRelativeToBase(
        nullptr, CFSTR("Contents/XPCServices/Highlighter.xpc"), kCFURLPOSIXPathStyle, true, bundle_url.get()));
    REQUIRE(service_url);
    const auto info = CFPtr<CFDictionaryRef>::adopt(CFBundleCopyInfoDictionaryForURL(service_url.get()));
    REQUIRE(info);
    const auto identifier = static_cast<CFStringRef>(CFDictionaryGetValue(info.get(), kCFBundleIdentifierKey));
    REQUIRE(identifier != nullptr);
    const auto name = nc::base::CFStringGetUTF8StdString(identifier);
    CHECK((name == "pro.ekotov.dascommander.Highlighter" || name == "pro.ekotov.dascommander.Highlighter.Debug"));
}

TEST_CASE(PREFIX "Connectivity test")
{
    const std::string settings = R"({
        "lexer": "cpp",
        "wordlists": ["int"],
        "mapping": {
            "SCE_C_WORD": "keyword",
            "SCE_C_PREPROCESSOR": "preprocessor",
            "SCE_C_NUMBER": "number",
            "SCE_C_OPERATOR": "operator",
            "SCE_C_IDENTIFIER": "identifier",
            "SCE_C_COMMENT": "comment"
        }
    })";
    const std::string text =
        R"(#pragma once
/*Hey!*/
int hello = 10;)";
    const std::string hl_exp = "PPPPPPPPPPPPP"
                               "CCCCCCCCD"
                               "WWWDIIIIIDODNNO";
    REQUIRE(text.length() == hl_exp.length());

    auto hl = Client::Highlight(text, settings).value();

    REQUIRE(hl.size() == hl_exp.size());

    for( size_t i = 0; i < hl.size(); ++i ) {
        CHECK(hl[i] == m.at(hl_exp[i]));
    }
}

TEST_CASE(PREFIX "Async connectivity test")
{
    const std::string settings = R"({
        "lexer": "cpp",
        "wordlists": ["int"],
        "mapping": {
            "SCE_C_WORD": "keyword",
            "SCE_C_PREPROCESSOR": "preprocessor",
            "SCE_C_NUMBER": "number",
            "SCE_C_OPERATOR": "operator",
            "SCE_C_IDENTIFIER": "identifier",
            "SCE_C_COMMENT": "comment"
        }
    })";
    const std::string text =
        R"(#pragma once
/*Hey!*/
int hello = 10;)";
    const std::string hl_exp = "PPPPPPPPPPPPP"
                               "CCCCCCCCD"
                               "WWWDIIIIIDODNNO";
    REQUIRE(text.length() == hl_exp.length());

    std::expected<std::vector<nc::viewer::hl::Style>, std::string> hl;
    bool done = false;

    Client::HighlightAsync(text, settings, [&](std::expected<std::vector<nc::viewer::hl::Style>, std::string> _styles) {
        hl = std::move(_styles);
        done = true;
    });

    REQUIRE(WaitWithRunloop(std::chrono::seconds{60}, std::chrono::milliseconds{1}, [&] { return done; }));
    REQUIRE(hl);
    REQUIRE(hl->size() == hl_exp.size());
    for( size_t i = 0; i < hl->size(); ++i ) {
        CHECK(hl->at(i) == m.at(hl_exp[i]));
    }
}

TEST_CASE(PREFIX "Reacting to broken JSON")
{
    const std::string settings = "definitely not a JSON";
    const std::string text;
    auto hl = Client::Highlight(text, settings);
    REQUIRE(!hl.has_value());
    CHECK(hl.error().contains("Unable to parse the lexing settings"));
}

TEST_CASE(PREFIX "Reacting to non-existing lexer")
{
    const std::string settings = R"({
        "lexer": "I don't exist!"
    })";
    const std::string text;
    auto hl = Client::Highlight(text, settings);
    REQUIRE(!hl.has_value());
    CHECK(hl.error().contains("Unable to highlight the document"));
}

TEST_CASE(PREFIX "Reacting to non-existing option")
{
    const std::string settings = R"({
        "lexer": "cpp",
        "wordlists": ["int"],
        "properties": {
            "lexer.json.escape.sequence": "1",
            "lexer.json.allow.comments": "1"
        },
        "mapping": {
            "SCE_C_WORD": "keyword",
            "SCE_C_PREPROCESSOR": "preprocessor",
            "SCE_C_NUMBER": "number",
            "SCE_C_OPERATOR": "operator",
            "SCE_C_IDENTIFIER": "identifier",
            "SCE_C_COMMENT": "comment"
        }
    })";
    const std::string text;
    auto hl = Client::Highlight(text, settings);
    REQUIRE(!hl.has_value());
    CHECK(hl.error().contains("Unable to highlight the document"));
}

TEST_CASE(PREFIX "Reacting to non-existing mapping source")
{
    const std::string settings = R"({
        "lexer": "cpp",
        "mapping": {
            "Hey!": "keyword"
        }
    })";
    const std::string text;
    auto hl = Client::Highlight(text, settings);
    REQUIRE(!hl.has_value());
    CHECK(hl.error().contains("Unable to parse the lexing settings"));
}

TEST_CASE(PREFIX "Reacting to non-existing mapping target")
{
    const std::string settings = R"({
        "lexer": "cpp",
        "mapping": {
            "SCE_C_COMMENT": "Hey!"
        }
    })";
    const std::string text;
    auto hl = Client::Highlight(text, settings);
    REQUIRE(!hl.has_value());
    CHECK(hl.error().contains("Unable to parse the lexing settings"));
}

enum class PeerMode : uint8_t {
    EchoReply,
    Silent,
    Drop,
};

struct AnonymousXPCPeer {
    struct State {
        PeerMode mode = PeerMode::EchoReply;
        std::mutex lock;
        std::condition_variable cv;
        bool closed = false;
        size_t received_count = 0;
        std::vector<xpc_connection_t> peers;
        std::vector<std::pair<xpc_connection_t, xpc_object_t>> retained_msgs;
    };

    dispatch_queue_t queue = dispatch_queue_create("pro.ekotov.dascommander.hlclient.ut.peer", DISPATCH_QUEUE_SERIAL);
    xpc_connection_t listener = nullptr;
    std::shared_ptr<State> state = std::make_shared<State>();

    explicit AnonymousXPCPeer(PeerMode _mode)
    {
        state->mode = _mode;
        listener = xpc_connection_create(nullptr, queue);
        const auto st = state;
        const dispatch_queue_t target_queue = queue;
        xpc_connection_set_event_handler(listener, ^(xpc_object_t _event) {
          if( xpc_get_type(_event) != XPC_TYPE_CONNECTION )
              return;
          auto peer = static_cast<xpc_connection_t>(_event);
          {
              const std::lock_guard guard{st->lock};
              if( st->closed ) {
                  xpc_connection_cancel(peer);
                  return;
              }
              xpc_retain(peer);
              st->peers.push_back(peer);
          }
          xpc_connection_set_target_queue(peer, target_queue);
          xpc_connection_set_event_handler(peer, ^(xpc_object_t _msg) {
            if( xpc_get_type(_msg) != XPC_TYPE_DICTIONARY )
                return;
            {
                const std::lock_guard guard{st->lock};
                ++st->received_count;
                if( st->mode == PeerMode::Silent && !st->closed ) {
                    xpc_retain(peer);
                    xpc_retain(_msg);
                    st->retained_msgs.emplace_back(peer, _msg);
                }
            }
            st->cv.notify_all();
            if( st->mode == PeerMode::Silent )
                return;
            if( st->mode == PeerMode::Drop ) {
                xpc_connection_cancel(peer);
                return;
            }
            xpc_object_t reply = xpc_dictionary_create_reply(_msg);
            if( reply != nullptr ) {
                xpc_dictionary_set_int64(reply, "echo", xpc_dictionary_get_int64(_msg, "value"));
                xpc_connection_send_message(peer, reply);
                xpc_release(reply);
            }
          });
          xpc_connection_resume(peer);
        });
        xpc_connection_resume(listener);
    }

    ~AnonymousXPCPeer()
    {
        xpc_connection_cancel(listener);
        {
            const std::lock_guard guard{state->lock};
            state->closed = true;
            for( auto &[peer, msg] : state->retained_msgs ) {
                xpc_release(msg);
                xpc_release(peer);
            }
            state->retained_msgs.clear();
            for( auto peer : state->peers ) {
                xpc_connection_cancel(peer);
                xpc_release(peer);
            }
            state->peers.clear();
        }
        dispatch_sync(queue,
                      ^{
                      });
        xpc_release(listener);
#if !OS_OBJECT_USE_OBJC
        dispatch_release(queue);
#endif
    }

    [[nodiscard]] bool WaitForReceivedCount(size_t _expected, std::chrono::milliseconds _timeout) const
    {
        std::unique_lock lock{state->lock};
        return state->cv.wait_for(lock, _timeout, [&] { return state->received_count >= _expected; });
    }

    void SendLateReplies() const
    {
        const auto st = state;
        dispatch_sync(queue, ^{
          std::vector<std::pair<xpc_connection_t, xpc_object_t>> msgs;
          {
              const std::lock_guard guard{st->lock};
              msgs.swap(st->retained_msgs);
          }
          for( auto &[peer, msg] : msgs ) {
              xpc_object_t reply = xpc_dictionary_create_reply(msg);
              if( reply != nullptr ) {
                  xpc_dictionary_set_int64(reply, "echo", xpc_dictionary_get_int64(msg, "value"));
                  xpc_connection_send_message(peer, reply);
                  xpc_release(reply);
              }
              xpc_release(msg);
              xpc_release(peer);
          }
        });
    }

    [[nodiscard]] xpc_connection_t RetainedListener() const
    {
        xpc_retain(listener);
        return listener;
    }

    [[nodiscard]] xpc_connection_t Connect() const
    {
        xpc_endpoint_t endpoint = xpc_endpoint_create(listener);
        xpc_connection_t conn = xpc_connection_create_from_endpoint(endpoint);
        xpc_release(endpoint);
        xpc_connection_set_event_handler(conn,
                                         ^(xpc_object_t){
                                         });
        xpc_connection_resume(conn);
        return conn;
    }
};

static xpc_object_t AsXPCObject(const void *_obj) noexcept
{
    return const_cast<void *>(_obj);
}

TEST_CASE(PREFIX "DecodeStylesRLE edge cases")
{
    using detail::DecodeStylesRLE;
    using detail::kMaxDecodedStylesBytes;

    // Empty RLE and expected length
    {
        const auto res = DecodeStylesRLE(nullptr, 0, 0);
        REQUIRE(res.has_value());
        CHECK(res->empty());
    }

    // Valid multi-run including multi-byte varint (128 = 0x80, 0x01)
    {
        const std::array<uint8_t, 5> rle = {
            static_cast<uint8_t>(nc::viewer::hl::Style::Keyword),
            0x80,
            0x01,
            static_cast<uint8_t>(nc::viewer::hl::Style::Comment),
            3,
        };
        const auto res = DecodeStylesRLE(rle.data(), rle.size(), 131);
        REQUIRE(res.has_value());
        REQUIRE(res->size() == 131);
        CHECK((*res)[0] == nc::viewer::hl::Style::Keyword);
        CHECK((*res)[127] == nc::viewer::hl::Style::Keyword);
        CHECK((*res)[128] == nc::viewer::hl::Style::Comment);
        CHECK((*res)[130] == nc::viewer::hl::Style::Comment);
    }

    // Invalid style value
    {
        const std::array<uint8_t, 2> rle = {static_cast<uint8_t>(nc::viewer::hl::Style::String) + 1, 1};
        CHECK_FALSE(DecodeStylesRLE(rle.data(), rle.size(), 1).has_value());
    }

    // Unterminated varint / zero run / length mismatch / overflow past limit / null non-empty
    {
        const std::array<uint8_t, 2> unterminated = {static_cast<uint8_t>(nc::viewer::hl::Style::Default), 0x80};
        CHECK_FALSE(DecodeStylesRLE(unterminated.data(), unterminated.size(), 1).has_value());

        const std::array<uint8_t, 2> zero_run = {static_cast<uint8_t>(nc::viewer::hl::Style::Default), 0};
        CHECK_FALSE(DecodeStylesRLE(zero_run.data(), zero_run.size(), 1).has_value());

        const std::array<uint8_t, 2> too_short = {static_cast<uint8_t>(nc::viewer::hl::Style::Number), 2};
        CHECK_FALSE(DecodeStylesRLE(too_short.data(), too_short.size(), 3).has_value());

        const std::array<uint8_t, 2> too_long = {static_cast<uint8_t>(nc::viewer::hl::Style::Number), 4};
        CHECK_FALSE(DecodeStylesRLE(too_long.data(), too_long.size(), 3).has_value());

        CHECK_FALSE(DecodeStylesRLE(nullptr, 0, kMaxDecodedStylesBytes + 1).has_value());
        CHECK_FALSE(DecodeStylesRLE(nullptr, 4, 4).has_value());
    }
}

TEST_CASE(PREFIX "IsRetryableXPCError classification")
{
    using detail::IsRetryableXPCError;

    CHECK_FALSE(IsRetryableXPCError(nullptr));
    xpc_object_t dict = xpc_dictionary_create(nullptr, nullptr, 0);
    CHECK_FALSE(IsRetryableXPCError(dict));
    xpc_release(dict);

    CHECK(IsRetryableXPCError(AsXPCObject(XPC_ERROR_CONNECTION_INTERRUPTED)));
    CHECK(IsRetryableXPCError(AsXPCObject(XPC_ERROR_CONNECTION_INVALID)));
    CHECK_FALSE(IsRetryableXPCError(AsXPCObject(XPC_ERROR_TERMINATION_IMMINENT)));
}

TEST_CASE(PREFIX "SendMessageWithReplyTimeout with anonymous XPC peer")
{
    using detail::SendMessageWithReplyTimeout;

    // Normal reply
    {
        AnonymousXPCPeer peer(PeerMode::EchoReply);
        xpc_connection_t conn = peer.Connect();
        const auto release_conn = at_scope_end([&] {
            xpc_connection_cancel(conn);
            xpc_release(conn);
        });
        xpc_object_t msg = xpc_dictionary_create(nullptr, nullptr, 0);
        const auto release_msg = at_scope_end([&] { xpc_release(msg); });
        xpc_dictionary_set_int64(msg, "value", 123);

        auto [reply, timed_out] = SendMessageWithReplyTimeout(conn, msg, 2LL * NSEC_PER_SEC);
        const auto release_reply = at_scope_end([&] {
            if( reply != nullptr )
                xpc_release(reply);
        });

        CHECK_FALSE(timed_out);
        REQUIRE(reply != nullptr);
        CHECK(xpc_get_type(reply) == XPC_TYPE_DICTIONARY);
        CHECK(xpc_dictionary_get_int64(reply, "echo") == 123);
    }

    // Silent peer receives request, times out (~100ms), and client receives late reply before cancel
    {
        struct SilentScenarioState {
            std::mutex handle_lock;
            bool handles_cancelled = false;
            xpc_connection_t active_conn = nullptr;
            xpc_connection_t active_listener = nullptr;

            std::mutex late_lock;
            std::condition_variable late_cv;
            bool late_reply_arrived = false;
            bool late_reply_is_dict = false;
            int64_t late_reply_echo = 0;

            std::mutex done_lock;
            std::condition_variable done_cv;
            bool finished = false;

            bool timed_out = false;
            bool reply_was_null = false;
            std::chrono::steady_clock::duration elapsed{};
            bool peer_received = false;
            bool observed_late_reply = false;
            bool observed_late_reply_is_dict = false;
            int64_t observed_late_reply_echo = 0;

            void CancelActiveHandles()
            {
                xpc_connection_t conn = nullptr;
                xpc_connection_t listener = nullptr;
                {
                    const std::lock_guard lock{handle_lock};
                    handles_cancelled = true;
                    conn = std::exchange(active_conn, nullptr);
                    listener = std::exchange(active_listener, nullptr);
                }
                if( conn != nullptr ) {
                    xpc_connection_cancel(conn);
                    xpc_release(conn);
                }
                if( listener != nullptr ) {
                    xpc_connection_cancel(listener);
                    xpc_release(listener);
                }
            }
        };

        auto scenario = std::make_shared<SilentScenarioState>();
        std::thread worker([scenario] {
            const auto mark_finished = at_scope_end([&] {
                {
                    const std::lock_guard lock{scenario->done_lock};
                    scenario->finished = true;
                }
                scenario->done_cv.notify_all();
            });
            const auto clear_active_handles = at_scope_end([&] {
                xpc_connection_t conn = nullptr;
                xpc_connection_t listener = nullptr;
                {
                    const std::lock_guard lock{scenario->handle_lock};
                    conn = std::exchange(scenario->active_conn, nullptr);
                    listener = std::exchange(scenario->active_listener, nullptr);
                }
                if( conn != nullptr )
                    xpc_release(conn);
                if( listener != nullptr )
                    xpc_release(listener);
            });

            AnonymousXPCPeer peer(PeerMode::Silent);
            {
                const std::lock_guard lock{scenario->handle_lock};
                if( scenario->handles_cancelled )
                    return;
                scenario->active_listener = peer.RetainedListener();
            }

            xpc_connection_t conn = peer.Connect();
            const auto release_conn = at_scope_end([&] {
                xpc_connection_cancel(conn);
                xpc_release(conn);
            });
            {
                const std::lock_guard lock{scenario->handle_lock};
                if( scenario->handles_cancelled )
                    return;
                xpc_retain(conn);
                scenario->active_conn = conn;
            }

            xpc_object_t msg = xpc_dictionary_create(nullptr, nullptr, 0);
            const auto release_msg = at_scope_end([&] { xpc_release(msg); });
            xpc_dictionary_set_int64(msg, "value", 456);

            const auto late_observer = [scenario](xpc_object_t _reply) {
                {
                    const std::lock_guard lock{scenario->late_lock};
                    scenario->late_reply_arrived = true;
                    scenario->late_reply_is_dict = (_reply != nullptr && xpc_get_type(_reply) == XPC_TYPE_DICTIONARY);
                    scenario->late_reply_echo =
                        scenario->late_reply_is_dict ? xpc_dictionary_get_int64(_reply, "echo") : -1;
                }
                scenario->late_cv.notify_all();
            };

            const auto started = std::chrono::steady_clock::now();
            auto [reply, timed_out] = SendMessageWithReplyTimeout(conn, msg, 100LL * NSEC_PER_MSEC, late_observer);
            const auto elapsed = std::chrono::steady_clock::now() - started;
            const auto release_reply = at_scope_end([&] {
                if( reply != nullptr )
                    xpc_release(reply);
            });

            scenario->timed_out = timed_out;
            scenario->reply_was_null = (reply == nullptr);
            scenario->elapsed = elapsed;
            scenario->peer_received = peer.WaitForReceivedCount(1, std::chrono::seconds(5));
            if( scenario->peer_received ) {
                peer.SendLateReplies();
                std::unique_lock lock{scenario->late_lock};
                const auto arrived = [&] { return scenario->late_reply_arrived; };
                scenario->observed_late_reply = scenario->late_cv.wait_for(lock, std::chrono::seconds(5), arrived);
                if( scenario->observed_late_reply ) {
                    scenario->observed_late_reply_is_dict = scenario->late_reply_is_dict;
                    scenario->observed_late_reply_echo = scenario->late_reply_echo;
                }
            }
        });

        bool watchdog_tripped = false;
        bool finished = false;
        {
            std::unique_lock lock{scenario->done_lock};
            finished = scenario->done_cv.wait_for(lock, std::chrono::seconds(10), [&] { return scenario->finished; });
        }
        if( !finished ) {
            watchdog_tripped = true;
            scenario->CancelActiveHandles();
            std::unique_lock lock{scenario->done_lock};
            finished = scenario->done_cv.wait_for(lock, std::chrono::seconds(2), [&] { return scenario->finished; });
        }

        bool joined = false;
        if( finished ) {
            worker.join();
            joined = true;
        }
        else {
            worker.detach();
        }

        REQUIRE_FALSE(watchdog_tripped);
        REQUIRE(joined);
        CHECK(scenario->timed_out);
        CHECK(scenario->reply_was_null);
        CHECK(scenario->elapsed >= std::chrono::milliseconds(80));
        CHECK(scenario->peer_received);
        CHECK(scenario->observed_late_reply);
        CHECK(scenario->observed_late_reply_is_dict);
        CHECK(scenario->observed_late_reply_echo == 456);
    }

    // Dropped peer returns XPC error promptly
    {
        AnonymousXPCPeer peer(PeerMode::Drop);
        xpc_connection_t conn = peer.Connect();
        const auto release_conn = at_scope_end([&] {
            xpc_connection_cancel(conn);
            xpc_release(conn);
        });
        xpc_object_t msg = xpc_dictionary_create(nullptr, nullptr, 0);
        const auto release_msg = at_scope_end([&] { xpc_release(msg); });

        auto [reply, timed_out] = SendMessageWithReplyTimeout(conn, msg, 2LL * NSEC_PER_SEC);
        const auto release_reply = at_scope_end([&] {
            if( reply != nullptr )
                xpc_release(reply);
        });

        CHECK_FALSE(timed_out);
        REQUIRE(reply != nullptr);
        CHECK(xpc_get_type(reply) == XPC_TYPE_ERROR);
    }
}

} // namespace HLClientTests

#undef PREFIX
