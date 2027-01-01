// Copyright (C) 2026 Marian Vid. Subject to GNU General Public License version 3.
#include "Addressing.h"
#include "Encoding.h"
#include "SigV4.h"
#include <charconv>
#include <algorithm>

namespace nc::vfs::s3 {

std::optional<Endpoint> ParseEndpoint(std::string_view _input)
{
    std::string_view s = TrimWhitespace(_input);
    Endpoint ep;
    if( s.starts_with("https://") ) {
        ep.https = true;
        s.remove_prefix(8);
    }
    else if( s.starts_with("http://") ) {
        ep.https = false;
        s.remove_prefix(7);
    }
    else if( s.contains("://") ) {
        return std::nullopt; // unsupported scheme
    }

    if( s.ends_with('/') )
        s.remove_suffix(1);
    if( s.empty() || s.find_first_of("/?#@\\ \t\r\n") != std::string_view::npos )
        return std::nullopt;

    // IPv6 addresses use brackets in a URL. An optional port follows the closing bracket.
    const auto bracket = s.starts_with('[') ? s.find(']') : std::string_view::npos;
    const auto colon = bracket == std::string_view::npos ? s.rfind(':') : s.find(':', bracket + 1);
    if( colon != std::string_view::npos ) {
        const std::string_view port = s.substr(colon + 1);
        int value = 0;
        const auto [ptr, ec] = std::from_chars(port.data(), port.data() + port.size(), value);
        if( ec != std::errc{} || ptr != port.data() + port.size() || value <= 0 || value > 65535 )
            return std::nullopt;
        ep.port = value;
        s = s.substr(0, colon);
    }
    if( s.empty() || (bracket != std::string_view::npos && bracket != s.size() - 1) ||
        (bracket == std::string_view::npos && s.find_first_of("[]:") != std::string_view::npos) )
        return std::nullopt;
    ep.host = std::string(s);
    return ep;
}

Endpoint AWSRegionalEndpoint(std::string_view _region)
{
    const auto region = _region.empty() ? std::string_view{"us-east-1"} : _region;
    return {.https = true,
            .host = "s3." + std::string(region) + (region.starts_with("cn-") ? ".amazonaws.com.cn" : ".amazonaws.com"),
            .port = -1};
}

Addressing::Addressing(std::optional<Endpoint> _custom_endpoint, bool _path_style)
    : m_Custom(std::move(_custom_endpoint)), m_PathStyle(_path_style)
{
}

bool Addressing::UsePathStyle(std::string_view _bucket) const noexcept
{
    if( _bucket.empty() )
        return true;
    if( m_PathStyle )
        return true;
    // Only simple DNS labels can be safely placed before the service hostname.
    return !std::ranges::all_of(
        _bucket, [](const char c) { return (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '-'; });
}

RequestTarget Addressing::Make(std::string_view _bucket,
                               std::string_view _key,
                               std::string_view _region,
                               const std::vector<std::pair<std::string, std::string>> &_query) const
{
    const auto [https, service_host, port] = m_Custom ? *m_Custom : AWSRegionalEndpoint(_region);
    std::string host = service_host;

    const bool path_style = UsePathStyle(_bucket);
    if( !path_style )
        host = std::string(_bucket) + "." + host;

    RequestTarget t;
    const bool default_port = port < 0 || (https && port == 443) || (!https && port == 80);
    t.host_header = default_port ? host : host + ":" + std::to_string(port);

    t.canonical_uri = "/";
    if( path_style && !_bucket.empty() ) {
        t.canonical_uri += UriEncode(_bucket, false);
        if( !_key.empty() )
            t.canonical_uri += '/';
    }
    t.canonical_uri += UriEncode(_key, true);

    SignableRequest q;
    q.query = _query;
    const std::string query = SigV4Signer::CanonicalQuery(q);

    t.url = (https ? "https://" : "http://") + t.host_header + t.canonical_uri;
    if( !query.empty() )
        t.url += "?" + query;
    return t;
}

} // namespace nc::vfs::s3
