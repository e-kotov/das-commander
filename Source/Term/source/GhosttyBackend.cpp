// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "GhosttyBackend.h"

#include <algorithm>
#include <cstddef>

namespace nc::term {

namespace {

[[nodiscard]] char AsciiLower(char _c) noexcept
{
    if( _c >= 'A' && _c <= 'Z' )
        return static_cast<char>((_c - 'A') + 'a');
    return _c;
}

[[nodiscard]] bool AsciiEqualsIgnoreCase(std::string_view _lhs, std::string_view _rhs) noexcept
{
    if( _lhs.size() != _rhs.size() )
        return false;
    for( size_t i = 0; i < _lhs.size(); ++i ) {
        if( AsciiLower(_lhs[i]) != AsciiLower(_rhs[i]) )
            return false;
    }
    return true;
}

[[nodiscard]] std::string_view TrimAsciiWhitespace(std::string_view _value) noexcept
{
    while( !_value.empty() &&
           (_value.front() == ' ' || _value.front() == '\t' || _value.front() == '\n' || _value.front() == '\r') ) {
        _value.remove_prefix(1);
    }
    while( !_value.empty() &&
           (_value.back() == ' ' || _value.back() == '\t' || _value.back() == '\n' || _value.back() == '\r') ) {
        _value.remove_suffix(1);
    }
    return _value;
}

[[nodiscard]] std::optional<TerminalBackend> ParseBackendToken(std::string_view _raw, bool _allow_bool_aliases) noexcept
{
    const std::string_view token = TrimAsciiWhitespace(_raw);
    if( token.empty() )
        return std::nullopt;
    if( AsciiEqualsIgnoreCase(token, "ghostty") )
        return TerminalBackend::Ghostty;
    if( AsciiEqualsIgnoreCase(token, "legacy") )
        return TerminalBackend::Legacy;
    if( _allow_bool_aliases ) {
        if( AsciiEqualsIgnoreCase(token, "1") || AsciiEqualsIgnoreCase(token, "true") ||
            AsciiEqualsIgnoreCase(token, "yes") ) {
            return TerminalBackend::Ghostty;
        }
        if( AsciiEqualsIgnoreCase(token, "0") || AsciiEqualsIgnoreCase(token, "false") ||
            AsciiEqualsIgnoreCase(token, "no") ) {
            return TerminalBackend::Legacy;
        }
    }
    return std::nullopt;
}

} // namespace

bool IsGhosttyBackendCompiledIn() noexcept
{
#if defined(DAS_ENABLE_GHOSTTY) && DAS_ENABLE_GHOSTTY
    return true;
#else
    return false;
#endif
}

bool IsGhosttyBackendDefault() noexcept
{
#if defined(DAS_ENABLE_GHOSTTY) && DAS_ENABLE_GHOSTTY && defined(DAS_GHOSTTY_DEFAULT_BACKEND) &&                       \
    DAS_GHOSTTY_DEFAULT_BACKEND
    return true;
#else
    return false;
#endif
}

TerminalBackend ResolveTerminalBackendForBuild(std::string_view _configured_value,
                                               std::optional<std::string_view> _env_override,
                                               bool _compiled_in,
                                               bool _default_enabled) noexcept
{
    if( !_compiled_in )
        return TerminalBackend::Legacy;

    if( _env_override.has_value() ) {
        if( const auto env_choice = ParseBackendToken(*_env_override, true); env_choice.has_value() )
            return *env_choice;
    }

    if( const auto config_choice = ParseBackendToken(_configured_value, false); config_choice.has_value() )
        return *config_choice;

    return _default_enabled ? TerminalBackend::Ghostty : TerminalBackend::Legacy;
}

TerminalBackend ResolveTerminalBackend(std::string_view _configured_value,
                                       std::optional<std::string_view> _env_override) noexcept
{
    return ResolveTerminalBackendForBuild(
        _configured_value, _env_override, IsGhosttyBackendCompiledIn(), IsGhosttyBackendDefault());
}

} // namespace nc::term
