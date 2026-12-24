// Copyright (C) 2026 Michael Kazakov and Nimble Commander-Fork contributors. Subject to GNU General Public License
// version 3.
#pragma once

#include <Viewer/Highlighting/Client.h>
#include <string>
#include <vector>
#include <xpc/xpc.h>

namespace nc::viewer::hl::detail {

// Internal reply decoder shared by the client and regression tests, not the public Viewer API.
std::expected<std::vector<Style>, std::string> DecodeHighlightReply(xpc_object_t _reply);

} // namespace nc::viewer::hl::detail
