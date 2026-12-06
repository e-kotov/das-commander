// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "Tests.h"
#include <Viewer/FileTypeMode.h>
#include <Config/ConfigImpl.h>
#include <Config/NonPersistentOverwritesStorage.h>

namespace ViewerFileTypeModeTests {
using namespace nc::viewer;
using nc::config::ConfigImpl;
using nc::config::NonPersistentOverwritesStorage;

constexpr auto g_Defaults = R"({"viewer":{
    "typeDefaults":{"text":0,"pdfAndImage":2,"documentAndMedia":2,"other":-1},
    "rememberTypeModes":true,"rememberedTypeModes":{}
}})";

TEST_CASE("Viewer file types choose text, preview, or detection")
{
    ConfigImpl config(g_Defaults, std::make_shared<NonPersistentOverwritesStorage>("{}"));
    CHECK(InitialFileTypeMode(config, "/in/code.CPP", {}) == ViewMode::Text);
    CHECK(InitialFileTypeMode(config, "/in/Dockerfile", {}) == ViewMode::Text);
    CHECK(InitialFileTypeMode(config, "/in/table.csv", {}) == ViewMode::Text);
    CHECK(InitialFileTypeMode(config, "/in/report.PDF", ViewMode::Hex) == ViewMode::Preview);
    CHECK(InitialFileTypeMode(config, "/in/photo.png", {}) == ViewMode::Preview);
    CHECK(InitialFileTypeMode(config, "/in/formatted.rtf", {}) == ViewMode::Preview);
    CHECK(InitialFileTypeMode(config, "/in/slides.pptx", {}) == ViewMode::Preview);
    CHECK(InitialFileTypeMode(config, "/in/video.mp4", {}) == ViewMode::Preview);
    CHECK(InitialFileTypeMode(config, "/in/data.unregisteredformat", {}) == std::nullopt);
    CHECK(InitialFileTypeMode(config, "/in/.hidden", ViewMode::Hex) == ViewMode::Hex);

    config.Set(FileTypePresets[1].key, AutomaticFileTypeMode);
    CHECK(InitialFileTypeMode(config, "/in/report.pdf", ViewMode::Hex) == ViewMode::Hex);
    CHECK(InitialFileTypeMode(config, "/in/report.pdf", {}) == std::nullopt);
    config.Set(FileTypePresets[1].key, static_cast<int>(ViewMode::Text));
    CHECK(InitialFileTypeMode(config, "/in/report.pdf", {}) == ViewMode::Text);
}

TEST_CASE("Viewer remembers only manual choices for each extension")
{
    const auto storage = std::make_shared<NonPersistentOverwritesStorage>("{}");
    {
        ConfigImpl config(g_Defaults, storage);
        CHECK(InitialFileTypeMode(config, "/source/first.pdf", {}) == ViewMode::Preview);
        CHECK(config.Get("viewer.rememberedTypeModes").ObjectEmpty());
        RememberFileTypeMode(config, "/source/first.PDF", ViewMode::Hex);
        RememberFileTypeMode(config, "/source/.unknown", ViewMode::Hex);
        config.Commit();
    }

    ConfigImpl reopened(g_Defaults, storage);
    CHECK(InitialFileTypeMode(reopened, "/else/second.pdf", ViewMode::Text) == ViewMode::Hex);
    CHECK(InitialFileTypeMode(reopened, "/else/image.png", {}) == ViewMode::Preview);
    CHECK(InitialFileTypeMode(reopened, "/else/.unknown", {}) == std::nullopt);
    reopened.Set(RememberFileTypeModesKey, false);
    RememberFileTypeMode(reopened, "/else/third.pdf", ViewMode::Text);
    CHECK(InitialFileTypeMode(reopened, "/else/third.pdf", {}) == ViewMode::Preview);
    reopened.Set(RememberFileTypeModesKey, true);
    CHECK(InitialFileTypeMode(reopened, "/else/third.pdf", {}) == ViewMode::Hex);
    ClearRememberedFileTypeModes(reopened);
    CHECK(InitialFileTypeMode(reopened, "/else/third.pdf", {}) == ViewMode::Preview);
}
TEST_CASE("Viewer can open every file in one mode and restore type choices afterwards")
{
    ConfigImpl config(g_Defaults, std::make_shared<NonPersistentOverwritesStorage>("{}"));
    RememberFileTypeMode(config, "/in/first.pdf", ViewMode::Text);
    CHECK(ForcedViewerMode(config) == std::nullopt); // a missing value is off

    config.Set(ForcedViewerModeKey, static_cast<int>(ViewMode::Hex));
    CHECK(InitialFileTypeMode(config, "/in/code.cpp", {}) == ViewMode::Hex);
    CHECK(InitialFileTypeMode(config, "/in/photo.png", {}) == ViewMode::Hex);
    CHECK(InitialFileTypeMode(config, "/in/second.pdf", {}) == ViewMode::Hex);
    CHECK(InitialFileTypeMode(config, "/in/data.unregisteredformat", ViewMode::Text) == ViewMode::Hex);
    CHECK(FileTypeOnlyMode(config, "/in/second.pdf", {}) == ViewMode::Text);
    CHECK(FileTypeOnlyMode(config, "/in/data.unregisteredformat", {}) == std::nullopt);

    // Manual switches while forced must not leak into the remembered choices.
    RememberFileTypeMode(config, "/in/second.pdf", ViewMode::Preview);
    RememberFileTypeMode(config, "/in/photo.png", ViewMode::Hex);

    config.Set(ForcedViewerModeKey, static_cast<int>(ViewMode::Preview));
    CHECK(InitialFileTypeMode(config, "/in/code.cpp", {}) == ViewMode::Preview);
    config.Set(ForcedViewerModeKey, 7);
    CHECK(ForcedViewerMode(config) == std::nullopt);
    CHECK(InitialFileTypeMode(config, "/in/code.cpp", {}) == ViewMode::Text);

    config.Set(ForcedViewerModeKey, AutomaticFileTypeMode);
    CHECK(InitialFileTypeMode(config, "/in/second.pdf", {}) == ViewMode::Text);
    CHECK(InitialFileTypeMode(config, "/in/photo.png", {}) == ViewMode::Preview);
    CHECK(InitialFileTypeMode(config, "/in/code.cpp", {}) == ViewMode::Text);
}
} // namespace ViewerFileTypeModeTests
