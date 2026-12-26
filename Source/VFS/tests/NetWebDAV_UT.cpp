// Copyright (C) 2026 Das Commander contributors. Subject to GNU General Public License version 3.
#include "Tests.h"
#include "../source/NetWebDAV/Cache.h"
#include "../source/NetWebDAV/ConnectionsPool.h"
#include "../source/NetWebDAV/Internal.h"
#include "../source/NetWebDAV/ReadBuffer.h"
#include "../source/NetWebDAV/WriteBuffer.h"
#include <algorithm>
#include <cstring>
#include <set>
#include <string>
#include <vector>

#define PREFIX "nc::vfs::webdav::"

using namespace nc::vfs::webdav;

TEST_CASE(PREFIX "ReadBuffer advances head and compacts correctly")
{
    ReadBuffer buf;
    CHECK(buf.Empty());
    CHECK(buf.Size() == 0);

    std::string chunk(1024, 'a');
    for( int i = 0; i < 64; ++i ) {
        std::fill(chunk.begin(), chunk.end(), static_cast<char>('a' + (i % 26)));
        CHECK(ReadBuffer::Write(chunk.data(), 1, chunk.size(), &buf) == chunk.size());

        std::string out(512, '\0');
        CHECK(buf.Read(out.data(), out.size()) == out.size());
        CHECK(out == chunk.substr(0, 512));
        CHECK(buf.Discard(256) == 256);
    }

    CHECK(buf.Size() == 64 * 256);
    const std::string rest = buf.ReadAllAsString();
    CHECK(rest.size() == 64 * 256);
    CHECK(buf.Empty());
    CHECK(buf.Size() == 0);

    // Ensure compaction on reuse after partial drains works identically.
    std::string payload = "hello world";
    CHECK(ReadBuffer::Write(payload.data(), 1, payload.size(), &buf) == payload.size());
    buf.Clear();
    CHECK(buf.Empty());
}

TEST_CASE(PREFIX "WriteBuffer advances head and compacts correctly")
{
    WriteBuffer buf;
    CHECK(buf.Empty());
    CHECK(buf.Size() == 0);

    std::string chunk(1024, 'x');
    for( int i = 0; i < 64; ++i ) {
        std::fill(chunk.begin(), chunk.end(), static_cast<char>('A' + (i % 26)));
        buf.Write(chunk.data(), chunk.size());

        std::string out(512, '\0');
        CHECK(WriteBuffer::ReadCURL(out.data(), 1, out.size(), &buf) == out.size());
        CHECK(out == chunk.substr(0, 512));
        CHECK(buf.Discard(256) == 256);
    }

    CHECK(buf.Size() == 64 * 256);
    std::string tail(buf.Size(), '\0');
    CHECK(buf.Read(tail.data(), tail.size()) == tail.size());
    CHECK(buf.Empty());

    buf.Write("abc", 3);
    buf.Clear();
    CHECK(buf.Empty());
}

TEST_CASE(PREFIX "Cache::CommitMove survives map rehash and preserves contents")
{
    Cache cache;

    PropFindResponse child;
    child.filename = "inside.txt";
    child.is_directory = false;
    child.size = 42;

    std::vector<PropFindResponse> root_items;
    for( int i = 0; i < 64; ++i ) {
        PropFindResponse dir;
        dir.filename = "dir" + std::to_string(i);
        dir.is_directory = true;
        root_items.push_back(dir);
        cache.CommitListing("/" + dir.filename + "/", {child});
    }
    cache.CommitListing("/", root_items);

    cache.CommitMove("/dir0", "/dir_renamed_0");
    CHECK(!cache.Listing("/dir0/").has_value());
    const auto moved = cache.Listing("/dir_renamed_0/");
    REQUIRE(moved.has_value());
    REQUIRE(moved->size() == 1);
    CHECK((*moved)[0].filename == "inside.txt");
    CHECK((*moved)[0].size == 42);
}

TEST_CASE(PREFIX "ConnectionsPool caps idle connections")
{
    HostConfiguration cfg;
    cfg.server_url = "127.0.0.1";
    cfg.port = 80;
    cfg.https = false;
    cfg.full_url = "http://127.0.0.1:80/";
    cfg.host_header = "127.0.0.1";

    ConnectionsPool pool{cfg};
    std::vector<std::unique_ptr<Connection>> borrowed;
    std::set<Connection *> original_ptrs;
    borrowed.reserve(12);
    for( int i = 0; i < 12; ++i ) {
        auto c = pool.GetRaw();
        original_ptrs.insert(c.get());
        borrowed.push_back(std::move(c));
    }

    for( auto &c : borrowed )
        pool.Return(std::move(c));

    // Only kMaxPooledConnections (8) should be retained; the extra 4 were dropped on Return.
    std::vector<std::unique_ptr<Connection>> reborrowed;
    reborrowed.reserve(12);
    size_t reused_count = 0;
    for( int i = 0; i < 12; ++i ) {
        auto c = pool.GetRaw();
        if( original_ptrs.contains(c.get()) )
            ++reused_count;
        reborrowed.push_back(std::move(c));
    }
    CHECK(reused_count <= 8);
}

#undef PREFIX
