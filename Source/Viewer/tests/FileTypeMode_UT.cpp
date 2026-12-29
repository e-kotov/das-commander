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
    "typeDefaults":{"text":0,"pdfAndImage":2,"documentAndMedia":2,"table":3,"archive":4,"other":-1},
    "rememberTypeModes":true,"rememberedTypeModes":{}
}})";

TEST_CASE("Viewer file types choose text, preview, or detection")
{
    ConfigImpl config(g_Defaults, std::make_shared<NonPersistentOverwritesStorage>("{}"));
    CHECK(InitialFileTypeMode(config, "/in/code.CPP", {}) == ViewMode::Text);
    CHECK(InitialFileTypeMode(config, "/in/Dockerfile", {}) == ViewMode::Text);
    CHECK(InitialFileTypeMode(config, "/in/notes.txt", {}) == ViewMode::Text);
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
    // With remembering off, a switch in the Viewer adds no rule, but existing rules still apply.
    reopened.Set(RememberFileTypeModesKey, false);
    RememberFileTypeMode(reopened, "/else/third.pdf", ViewMode::Text);
    RememberFileTypeMode(reopened, "/else/photo.png", ViewMode::Text);
    CHECK(InitialFileTypeMode(reopened, "/else/third.pdf", {}) == ViewMode::Hex);
    CHECK(InitialFileTypeMode(reopened, "/else/photo.png", {}) == ViewMode::Preview);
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
TEST_CASE("Viewer extension rules can be listed, added, changed and removed")
{
    ConfigImpl config(g_Defaults, std::make_shared<NonPersistentOverwritesStorage>("{}"));
    CHECK(NormalizedExtension("PDF") == "pdf");
    CHECK(NormalizedExtension(" *.CSV ") == "csv");
    CHECK(NormalizedExtension(".tar.gz").empty());
    CHECK(NormalizedExtension("").empty());
    CHECK(NormalizedExtension("*.").empty());
    CHECK(NormalizedExtension("a/b").empty());

    SetExtensionMode(config, "csv", ViewMode::Hex);
    RememberFileTypeMode(config, "/in/Makefile", ViewMode::Hex);
    RememberFileTypeMode(config, "/in/report.pdf", ViewMode::Text);
    const auto rules = ExtensionModes(config);
    REQUIRE(rules.size() == 3);
    CHECK(rules[0].key == "@makefile");
    CHECK(rules[0].mode == ViewMode::Hex);
    CHECK(rules[1].key == "csv");
    CHECK(rules[2].key == "pdf");
    CHECK(InitialFileTypeMode(config, "/in/table.CSV", {}) == ViewMode::Hex);
    CHECK(InitialFileTypeMode(config, "/in/makefile", {}) == ViewMode::Hex);

    SetExtensionMode(config, "csv", ViewMode::Preview);
    CHECK(InitialFileTypeMode(config, "/in/table.csv", {}) == ViewMode::Preview);
    SetExtensionMode(config, "csv", std::nullopt);
    SetExtensionMode(config, "never-added", std::nullopt);
    CHECK(ExtensionModes(config).size() == 2);
    CHECK(InitialFileTypeMode(config, "/in/table.csv", {}) == ViewMode::Table);

    config.Set(ForcedViewerModeKey, static_cast<int>(ViewMode::Hex));
    config.Set(FileTypePresets[1].key, static_cast<int>(ViewMode::Text));
    config.Set(RememberFileTypeModesKey, false);
    ResetViewerModeSettings(config);
    CHECK(ForcedViewerMode(config) == std::nullopt);
    CHECK(config.GetBool(RememberFileTypeModesKey));
    CHECK(ExtensionModes(config).empty());
    CHECK(InitialFileTypeMode(config, "/in/report.pdf", {}) == ViewMode::Preview);
}

TEST_CASE("Next Viewer Mode cycles Text, Hex and Preview")
{
    CHECK(NextViewMode(ViewMode::Text, "/in/report.pdf") == ViewMode::Hex);
    CHECK(NextViewMode(ViewMode::Hex, "/in/report.pdf") == ViewMode::Preview);
    CHECK(NextViewMode(ViewMode::Preview, "/in/report.pdf") == ViewMode::Text);
    ViewMode mode = ViewMode::Preview;
    for( int i = 0; i < 3; ++i )
        mode = NextViewMode(mode, "/in/report.pdf");
    CHECK(mode == ViewMode::Preview);

    CHECK(NextViewMode(ViewMode::Preview, "/in/bundle.zip") == ViewMode::Archive);
    CHECK(NextViewMode(ViewMode::Archive, "/in/bundle.zip") == ViewMode::Text);
    CHECK(NextViewMode(ViewMode::Archive, "/in/report.pdf") == ViewMode::Text);
}

TEST_CASE("Viewer routes archive formats to Archive mode while keeping Office ZIPs in Preview")
{
    ConfigImpl config(g_Defaults, std::make_shared<NonPersistentOverwritesStorage>("{}"));
    CHECK(ClassifyViewerFileType("/tmp/bundle.zip") == FileTypeGroup::Archive);
    CHECK(InitialFileTypeMode(config, "/tmp/bundle.zip", {}) == ViewMode::Archive);
    CHECK(InitialFileTypeMode(config, "/tmp/backup.tar", {}) == ViewMode::Archive);
    CHECK(InitialFileTypeMode(config, "/tmp/src.tar.gz", {}) == ViewMode::Archive);
    CHECK(InitialFileTypeMode(config, "/tmp/src.tgz", {}) == ViewMode::Archive);
    CHECK(InitialFileTypeMode(config, "/tmp/pack.7z", {}) == ViewMode::Archive);
    CHECK(InitialFileTypeMode(config, "/tmp/pack.rar", {}) == ViewMode::Archive);
    CHECK(InitialFileTypeMode(config, "/tmp/data.xz", {}) == ViewMode::Archive);
    CHECK(InitialFileTypeMode(config, "/tmp/data.bz2", {}) == ViewMode::Archive);
    CHECK(InitialFileTypeMode(config, "/tmp/data.zst", {}) == ViewMode::Archive);
    CHECK(InitialFileTypeMode(config, "/tmp/disk.iso", {}) == ViewMode::Archive);
    CHECK(InitialFileTypeMode(config, "/tmp/app.jar", {}) == ViewMode::Archive);
    CHECK(InitialFileTypeMode(config, "/tmp/setup.cab", {}) == ViewMode::Archive);

    // Unsupported legacy formats must not route to Archive mode.
    CHECK_FALSE(IsArchiveFile("/tmp/pkg.rpm"));
    CHECK_FALSE(IsArchiveFile("/tmp/old.lz"));
    CHECK_FALSE(IsArchiveFile("/tmp/old.tlz"));
    CHECK_FALSE(IsArchiveFile("/tmp/old.lzo"));
    CHECK_FALSE(IsArchiveFile("/tmp/old.z"));

    // ZIP-based Office/book containers must stay in Quick Look Preview mode.
    CHECK(InitialFileTypeMode(config, "/tmp/report.docx", {}) == ViewMode::Preview);
    CHECK(InitialFileTypeMode(config, "/tmp/sheet.xlsx", {}) == ViewMode::Preview);
    CHECK(InitialFileTypeMode(config, "/tmp/slides.pptx", {}) == ViewMode::Preview);
    CHECK(InitialFileTypeMode(config, "/tmp/book.epub", {}) == ViewMode::Preview);
    CHECK(InitialFileTypeMode(config, "/tmp/doc.pages", {}) == ViewMode::Preview);

    // History encoding keeps older builds readable while preserving Archive mode.
    const auto encoded = EncodeHistoryMode(ViewMode::Archive);
    CHECK(encoded.mode == static_cast<int>(ViewMode::Text));
    CHECK_FALSE(encoded.table);
    CHECK(encoded.archive);
    CHECK(DecodeHistoryMode(encoded.mode, encoded.table, encoded.archive) == ViewMode::Archive);
    CHECK(DecodeHistoryMode(static_cast<int>(ViewMode::Archive), false, false) == ViewMode::Archive);

    // Forced mode rejects Archive as a global override.
    config.Set(ForcedViewerModeKey, static_cast<int>(ViewMode::Archive));
    CHECK(ForcedViewerMode(config) == std::nullopt);
}
} // namespace ViewerFileTypeModeTests
