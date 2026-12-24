// Copyright (C) 2026 Michael Kazakov and Nimble Commander-Fork contributors.
// Subject to GNU General Public License version 3.
#include "Tests.h"
#include "ConfigImpl.h"
#include "ConfigWriteSchedule.h"
#include "FileOverwritesStorage.h"
#include "NonPersistentOverwritesStorage.h"
#include <Base/algo.h>
#include <CoreFoundation/CoreFoundation.h>
#include <atomic>
#include <chrono>
#include <cstdlib>
#include <fcntl.h>
#include <filesystem>
#include <fstream>
#include <future>
#include <mutex>
#include <stdexcept>
#include <sys/stat.h>
#include <utility>
#include <vector>

using nc::config::ConfigImpl;
using nc::config::NonPersistentOverwritesStorage;
using nc::config::Token;
using namespace std::chrono_literals;

namespace {
struct ManualExecutor final : nc::config::Executor {
    std::vector<std::function<void()>> pending;

    void Execute(std::function<void()> _block) override { pending.emplace_back(std::move(_block)); }

    void Flush()
    {
        auto jobs = std::exchange(pending, {});
        for( auto &job : jobs )
            job();
    }
};

struct RejectOnceExecutor final : nc::config::Executor {
    bool reject = true;

    void Execute(std::function<void()> _block) override
    {
        if( std::exchange(reject, false) )
            throw std::runtime_error{"Executor rejected write"};
        _block();
    }
};

struct TestStorage final : nc::config::OverwritesStorage {
    std::optional<std::string> data;
    mutable int reads = 0;
    int writes = 0;
    std::function<void()> on_change;
    std::function<void()> during_write;

    std::optional<std::string> Read() const override
    {
        ++reads;
        return data;
    }

    void Write(std::string_view _json) override
    {
        ++writes;
        if( auto hook = std::exchange(during_write, {}) )
            hook();
        data = std::string{_json};
    }

    void SetExternalChangeCallback(std::function<void()> _callback) override { on_change = std::move(_callback); }
};

struct BlockingStorage final : nc::config::OverwritesStorage {
    mutable std::mutex mutex;
    std::optional<std::string> data;
    std::atomic_int writes{0};
    std::promise<void> write_entered;
    std::promise<void> release_write;
    std::shared_future<void> can_write = release_write.get_future().share();
    std::promise<void> callback_cleared;

    std::optional<std::string> Read() const override
    {
        const std::lock_guard lock{mutex};
        return data;
    }

    void Write(std::string_view _json) override
    {
        if( writes.fetch_add(1) == 0 ) {
            write_entered.set_value();
            can_write.wait();
        }
        const std::lock_guard lock{mutex};
        data = std::string{_json};
    }

    void SetExternalChangeCallback(std::function<void()> _callback) override
    {
        if( !_callback )
            callback_cleared.set_value();
    }
};
} // namespace

TEST_CASE("Config writer owns scheduling across the empty-check and release window")
{
    nc::config::detail::ConfigWriteSchedule schedule;
    CHECK(schedule.MarkDirtyAndClaim());
    schedule.Claim();
    CHECK(schedule.TakeDirty());
    CHECK_FALSE(schedule.TakeDirty());

    // A setter arrives between the empty check and release. It must not schedule a recursive
    // writer, and the original writer must not release ownership while the dirty bit is set.
    CHECK_FALSE(schedule.MarkDirtyAndClaim());
    CHECK_FALSE(schedule.TryRelease());
    CHECK(schedule.TakeDirtyOrRelease());
    CHECK_FALSE(schedule.MarkDirtyAndClaim()); // mutation from within the next storage write
    CHECK(schedule.TakeDirtyOrRelease());
    CHECK_FALSE(schedule.TakeDirtyOrRelease());
    CHECK(schedule.MarkDirtyAndClaim());

    // An exception consumes dirty work but must leave both the old and racing writes retryable.
    schedule.Claim();
    CHECK(schedule.TakeDirty());
    CHECK_FALSE(schedule.MarkDirtyAndClaim());
    schedule.RetryLater();
    schedule.Claim(); // explicit retry without any further mutation
    CHECK(schedule.TakeDirtyOrRelease());
    CHECK_FALSE(schedule.TakeDirtyOrRelease());
    CHECK(schedule.MarkDirtyAndClaim());
    CHECK(schedule.TakeDirtyOrRelease());
    CHECK_FALSE(schedule.TakeDirtyOrRelease());
}

TEST_CASE("Config clean Commit leaves future automatic writes enabled")
{
    const auto storage = std::make_shared<NonPersistentOverwritesStorage>("");
    {
        ConfigImpl config{R"({"x": 0})", storage};
        config.Commit();
        config.Set("x", 1);
    }
    const ConfigImpl reopened{R"({"x": 0})", storage};
    CHECK(reopened.GetInt("x") == 1);
}

TEST_CASE("Config mutation during a storage write is persisted without another Commit")
{
    const auto storage = std::make_shared<TestStorage>();
    {
        ConfigImpl config{R"({"x": 0})", storage};
        storage->during_write = [&] { config.Set("x", 2); };
        config.Set("x", 1);
        CHECK(storage->writes == 2);
    }
    const ConfigImpl reopened{R"({"x": 0})", storage};
    CHECK(reopened.GetInt("x") == 2);
}

TEST_CASE("Config persists mutation during a forced reset write")
{
    const auto storage = std::make_shared<TestStorage>();
    storage->data = R"({"x": 1})";
    {
        ConfigImpl config{R"({"x": 0})", storage};
        storage->during_write = [&] { config.Set("x", 2); };
        config.ResetToDefaults();
        CHECK(storage->writes == 2);
    }
    const ConfigImpl reopened{R"({"x": 0})", storage};
    CHECK(reopened.GetInt("x") == 2);
}

TEST_CASE("Config retries dirty work after a storage exception")
{
    const auto storage = std::make_shared<TestStorage>();
    {
        ConfigImpl config{R"({"x": 0})", storage};
        storage->during_write = [&] {
            config.Set("x", 2);
            throw std::runtime_error{"Storage write failed"};
        };
        CHECK_THROWS_AS(config.Set("x", 1), std::runtime_error);
        CHECK(storage->writes == 1);
        CHECK_FALSE(storage->data.has_value());

        SECTION("Explicit Commit retries the latest mutation")
        {
            config.Commit();
        }
        SECTION("A new mutation schedules another automatic write")
        {
            config.Set("x", 3);
            config.Set("x", 2);
        }
        CHECK(storage->writes >= 2);
    }
    const ConfigImpl reopened{R"({"x": 0})", storage};
    CHECK(reopened.GetInt("x") == 2);
}

TEST_CASE("Config can schedule another write after executor submission fails")
{
    const auto storage = std::make_shared<TestStorage>();
    const auto executor = std::make_shared<RejectOnceExecutor>();
    {
        ConfigImpl config{R"({"x": 0})", storage, executor};
        CHECK_THROWS_AS(config.Set("x", 1), std::runtime_error);
        CHECK(storage->writes == 0);
        config.Set("x", 2);
        CHECK(storage->writes == 1);
    }
    const ConfigImpl reopened{R"({"x": 0})", storage};
    CHECK(reopened.GetInt("x") == 2);
}

TEST_CASE("Config pending work is safely drained or discarded")
{
    const auto storage = std::make_shared<TestStorage>();
    const auto writer = std::make_shared<ManualExecutor>();
    const auto reader = std::make_shared<ManualExecutor>();
    std::function<void()> old_callback;
    {
        ConfigImpl config{R"({"x": 0})", storage, writer, reader};
        config.Set("x", 1);
        config.Set("x", 2);
        config.Commit();
        CHECK(storage->writes == 1);
        writer->Flush();
        CHECK(storage->writes == 1);
        config.Set("x", 3);
        old_callback = storage->on_change;
        old_callback();
        REQUIRE(reader->pending.size() == 1);
        REQUIRE(writer->pending.size() == 1);
    }
    const auto reads = storage->reads;
    const auto writes = storage->writes;
    old_callback();
    reader->Flush();
    writer->Flush();
    CHECK(storage->reads == reads);
    CHECK(storage->writes == writes);
    const ConfigImpl reopened{R"({"x": 0})", storage};
    CHECK(reopened.GetInt("x") == 2);
}

TEST_CASE("Config Commit waits for the active writer and persists a concurrent mutation")
{
    const auto storage = std::make_shared<BlockingStorage>();
    const auto writer = std::make_shared<ManualExecutor>();
    ConfigImpl config{R"({"x": 0})", storage, writer};
    auto entered = storage->write_entered.get_future();
    config.Set("x", 1);
    REQUIRE(writer->pending.size() == 1);
    auto job = std::move(writer->pending.front());
    writer->pending.clear();
    auto running = std::async(std::launch::async, std::move(job));
    if( entered.wait_for(2s) != std::future_status::ready ) {
        storage->release_write.set_value();
        running.get();
        FAIL("Storage write did not start");
        return;
    }

    config.Set("x", 2);
    std::promise<void> committing;
    auto commit_started = committing.get_future();
    auto committer = std::async(std::launch::async, [&] {
        committing.set_value();
        config.Commit();
    });
    const auto start_status = commit_started.wait_for(2s);
    const auto commit_status = committer.wait_for(100ms);
    storage->release_write.set_value();
    committer.get();
    running.get();

    CHECK(start_status == std::future_status::ready);
    CHECK(commit_status == std::future_status::timeout);
    CHECK(storage->writes.load() == 2);
    auto json = storage->Read();
    REQUIRE(json.has_value());
    rapidjson::Document saved;
    saved.Parse(json->c_str());
    REQUIRE(saved.IsObject());
    REQUIRE(saved.HasMember("x"));
    CHECK(saved["x"].GetInt() == 2);
}

TEST_CASE("Config destruction waits for an active executor callback")
{
    const auto storage = std::make_shared<BlockingStorage>();
    const auto writer = std::make_shared<ManualExecutor>();
    auto config = std::make_unique<ConfigImpl>(R"({"x": 0})", storage, writer);
    auto entered = storage->write_entered.get_future();
    auto cleared = storage->callback_cleared.get_future();
    config->Set("x", 1);
    REQUIRE(writer->pending.size() == 1);
    auto job = std::move(writer->pending.front());
    writer->pending.clear();
    auto running = std::async(std::launch::async, std::move(job));
    if( entered.wait_for(2s) != std::future_status::ready ) {
        storage->release_write.set_value();
        running.get();
        FAIL("Storage write did not start");
        return;
    }

    auto destroyer = std::async(std::launch::async, [&] { config.reset(); });
    const auto cleared_status = cleared.wait_for(2s);
    const auto destroy_status = destroyer.wait_for(100ms);
    storage->release_write.set_value();
    running.get();
    destroyer.get();
    CHECK(cleared_status == std::future_status::ready);
    CHECK(destroy_status == std::future_status::timeout);
}

TEST_CASE("An in-flight observer can be removed without blocking unrelated observer registration")
{
    const auto storage = std::make_shared<NonPersistentOverwritesStorage>("");
    ConfigImpl config{R"({"a": 0, "b": 0})", storage};
    std::promise<void> entered;
    auto callback_entered = entered.get_future();
    std::promise<void> release;
    const auto callback_release = release.get_future().share();
    std::atomic_int calls{0};
    auto token = config.Observe("a", [&] {
        if( calls.fetch_add(1) == 0 ) {
            entered.set_value();
            callback_release.wait();
        }
    });
    auto setter = std::async(std::launch::async, [&] { config.Set("a", 1); });
    if( callback_entered.wait_for(2s) != std::future_status::ready ) {
        release.set_value();
        setter.get();
        FAIL("Observer callback did not start");
        return;
    }

    std::promise<void> dropping;
    auto drop_started = dropping.get_future();
    auto dropper = std::async(std::launch::async, [&] {
        dropping.set_value();
        token = Token{};
    });
    const auto drop_status = drop_started.wait_for(2s);
    const auto premature_drop = dropper.wait_for(100ms);
    auto sibling = std::async(std::launch::async, [&] { return config.Observe("b", [] {}); });
    const auto sibling_status = sibling.wait_for(2s);
    release.set_value();
    setter.get();
    dropper.get();
    auto sibling_token = sibling.get();

    CHECK(drop_status == std::future_status::ready);
    CHECK(premature_drop == std::future_status::timeout);
    CHECK(sibling_status == std::future_status::ready);
    config.Set("a", 2);
    CHECK(calls.load() == 1);
}

TEST_CASE("File config storage observes distinct modification times within one second")
{
    namespace fs = std::filesystem;
    auto directory_template = (fs::temp_directory_path() / "DasCommanderConfigTest.XXXXXX").string();
    REQUIRE(::mkdtemp(directory_template.data()) != nullptr);
    const fs::path directory{directory_template};
    const auto cleanup = at_scope_end([&] {
        std::error_code ec;
        fs::remove_all(directory, ec);
    });
    const auto file = directory / "Config.json";
    const auto replace = [&](std::string_view _json, long _nsec) {
        {
            std::ofstream out{file};
            out << _json;
            REQUIRE(out.good());
        }
        const timespec times[] = {{.tv_sec = 1700000000, .tv_nsec = _nsec}, {.tv_sec = 1700000000, .tv_nsec = _nsec}};
        REQUIRE(::utimensat(AT_FDCWD, file.c_str(), times, 0) == 0);
    };

    replace(R"({"x": 1})", 100000000);
    std::optional<std::string> reloaded;
    nc::config::FileOverwritesStorage storage{file};
    CHECK(storage.Read() == R"({"x": 1})");
    storage.SetExternalChangeCallback([&] { reloaded = storage.Read(); });
    replace(R"({"x": 2})", 200000000);

    const auto deadline = std::chrono::steady_clock::now() + 5s;
    while( !reloaded && std::chrono::steady_clock::now() < deadline )
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.01, false);
    CHECK(reloaded == R"({"x": 2})");
    storage.SetExternalChangeCallback(nullptr);
}
