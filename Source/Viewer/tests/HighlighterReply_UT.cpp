// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "Tests.h"
#include "../source/Highlighting/ClientInternal.h"
#include <Base/algo.h>
#include <array>
#include <cstdint>

namespace HighlighterReplyTests {

namespace hl = nc::viewer::hl;

TEST_CASE("Highlighter accepts empty data, not absent or wrong-type reply fields")
{
    const auto reply = xpc_dictionary_create(nullptr, nullptr, 0);
    const auto release = at_scope_end([&] { xpc_release(reply); });
    CHECK_FALSE(hl::detail::DecodeHighlightReply(reply).has_value());
    xpc_dictionary_set_string(reply, "response", "");
    CHECK_FALSE(hl::detail::DecodeHighlightReply(reply).has_value());
    xpc_dictionary_set_data(reply, "response", "", 0);
    const auto empty = hl::detail::DecodeHighlightReply(reply);
    REQUIRE(empty.has_value());
    CHECK(empty->empty());
}

TEST_CASE("Highlighter decodes raw and compressed styles with the correct reply fields")
{
    const auto reply = xpc_dictionary_create(nullptr, nullptr, 0);
    const auto release = at_scope_end([&] { xpc_release(reply); });
    const auto raw = std::array{hl::Style::Keyword, hl::Style::String};
    xpc_dictionary_set_data(reply, "response", raw.data(), raw.size());
    const auto raw_result = hl::detail::DecodeHighlightReply(reply);
    REQUIRE(raw_result.has_value());
    CHECK(*raw_result == std::vector<hl::Style>{hl::Style::Keyword, hl::Style::String});

    const auto rle = std::array<uint8_t, 2>{static_cast<uint8_t>(hl::Style::Comment), 2};
    xpc_dictionary_set_data(reply, "response_rle", rle.data(), rle.size());
    CHECK_FALSE(hl::detail::DecodeHighlightReply(reply).has_value());
    xpc_dictionary_set_uint64(reply, "response_len", 2);
    const auto decoded = hl::detail::DecodeHighlightReply(reply);
    REQUIRE(decoded.has_value());
    CHECK(*decoded == std::vector<hl::Style>{hl::Style::Comment, hl::Style::Comment});
    xpc_dictionary_set_string(reply, "response_rle", "");
    CHECK_FALSE(hl::detail::DecodeHighlightReply(reply).has_value());
}

} // namespace HighlighterReplyTests
