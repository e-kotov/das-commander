// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#pragma once

#include <cstdint>
#include <optional>
#include <string_view>

#ifndef DAS_ENABLE_GHOSTTY
#define DAS_ENABLE_GHOSTTY 0
#endif

#ifndef DAS_GHOSTTY_DEFAULT_BACKEND
#define DAS_GHOSTTY_DEFAULT_BACKEND 0
#endif

namespace nc::term {

enum class TerminalBackend : uint8_t {
    Legacy = 0,
    Ghostty = 1,
};

[[nodiscard]] bool IsGhosttyBackendCompiledIn() noexcept;
[[nodiscard]] bool IsGhosttyBackendDefault() noexcept;

[[nodiscard]] TerminalBackend ResolveTerminalBackendForBuild(std::string_view _configured_value,
                                                             std::optional<std::string_view> _env_override,
                                                             bool _compiled_in,
                                                             bool _default_enabled) noexcept;

[[nodiscard]] TerminalBackend
ResolveTerminalBackend(std::string_view _configured_value,
                       std::optional<std::string_view> _env_override = std::nullopt) noexcept;

} // namespace nc::term
