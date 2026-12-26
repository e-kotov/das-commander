// Copyright (C) 2026 Michael Kazakov and Nimble Commander-Fork contributors. Subject to GNU General Public License
// version 3.
#pragma once

#include <Viewer/Highlighting/Client.h>
#include <cstdint>
#include <functional>
#include <string>
#include <utility>
#include <vector>
#include <xpc/xpc.h>

namespace nc::viewer::hl::detail {

inline constexpr size_t kMaxDecodedStylesBytes = 64ULL * 1024 * 1024;

// Internal helpers shared by the client and regression tests, not the public Viewer API.
std::expected<std::vector<Style>, std::string>
DecodeStylesRLE(const uint8_t *_data, size_t _size, size_t _expected_len);
std::expected<std::vector<Style>, std::string> DecodeHighlightReply(xpc_object_t _reply);
bool IsRetryableXPCError(xpc_object_t _reply) noexcept;
using LateReplyObserver = std::function<void(xpc_object_t)>;

std::pair<xpc_object_t, bool> SendMessageWithReplyTimeout(xpc_connection_t _connection,
                                                          xpc_object_t _message,
                                                          int64_t _timeout_ns,
                                                          LateReplyObserver _late_reply_observer = {});

} // namespace nc::viewer::hl::detail
