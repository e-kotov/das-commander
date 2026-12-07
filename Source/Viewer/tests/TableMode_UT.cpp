// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "Tests.h"
#include <Viewer/FileTypeMode.h>
#include <Viewer/History.h>
#include <Config/ConfigImpl.h>
#include <Config/NonPersistentOverwritesStorage.h>

namespace ViewerTableModeTests {
using namespace nc::viewer;
using nc::config::ConfigImpl;
using nc::config::NonPersistentOverwritesStorage;

constexpr auto g_Defaults = R"({"viewer":{
    "typeDefaults":{"text":0,"pdfAndImage":2,"documentAndMedia":2,"table":3,"other":-1},
    "rememberTypeModes":true,"rememberedTypeModes":{},"forceMode":-1
}})";

TEST_CASE("CSV, TSV and TAB files open as Table and other types keep their modes")
{
    ConfigImpl config(g_Defaults, std::make_shared<NonPersistentOverwritesStorage>("{}"));
    CHECK(IsTableFile("/in/data.csv"));
    CHECK(IsTableFile("/in/DATA.TSV"));
    CHECK(IsTableFile("/in/data.tab"));
    CHECK_FALSE(IsTableFile("/in/data.txt"));
    CHECK_FALSE(IsTableFile("/in/csv"));
    CHECK_FALSE(IsTableFile("/in/.csv"));
    CHECK(ClassifyViewerFileType("/in/data.csv") == FileTypeGroup::Table);

    CHECK(InitialFileTypeMode(config, "/in/data.csv", {}) == ViewMode::Table);
    CHECK(InitialFileTypeMode(config, "/in/data.TSV", ViewMode::Hex) == ViewMode::Table);
    CHECK(InitialFileTypeMode(config, "/in/data.tab", {}) == ViewMode::Table);
    CHECK(InitialFileTypeMode(config, "/in/notes.txt", {}) == ViewMode::Text);
    CHECK(InitialFileTypeMode(config, "/in/code.json", {}) == ViewMode::Text);
    CHECK(InitialFileTypeMode(config, "/in/report.pdf", {}) == ViewMode::Preview);
    CHECK(InitialFileTypeMode(config, "/in/sheet.xlsx", {}) == ViewMode::Preview);
    CHECK(InitialFileTypeMode(config, "/in/data.unregisteredformat", {}) == std::nullopt);
    CHECK(InitialFileTypeMode(config, "/in/csv", ViewMode::Hex) == ViewMode::Hex);

    // The table type can be set to Apple's Preview or to detection like any other type.
    config.Set(FileTypePresets[std::to_underlying(FileTypeGroup::Table)].key, static_cast<int>(ViewMode::Preview));
    CHECK(InitialFileTypeMode(config, "/in/data.csv", {}) == ViewMode::Preview);
    config.Set(FileTypePresets[std::to_underlying(FileTypeGroup::Table)].key, AutomaticFileTypeMode);
    CHECK(InitialFileTypeMode(config, "/in/data.csv", ViewMode::Hex) == ViewMode::Hex);
    CHECK(InitialFileTypeMode(config, "/in/data.csv", ViewMode::Table) == ViewMode::Table);
    ResetViewerModeSettings(config);
    CHECK(InitialFileTypeMode(config, "/in/data.csv", {}) == ViewMode::Table);

    // Table never applies to other files, even when set by hand in the configuration.
    SetExtensionMode(config, "log", ViewMode::Table);
    CHECK(InitialFileTypeMode(config, "/in/app.log", {}) == ViewMode::Text);
    config.Set(FileTypePresets[std::to_underlying(FileTypeGroup::Text)].key, static_cast<int>(ViewMode::Table));
    CHECK(InitialFileTypeMode(config, "/in/notes.txt", ViewMode::Hex) == ViewMode::Hex);
    CHECK(InitialFileTypeMode(config, "/in/blob.unregisteredformat", ViewMode::Table) == std::nullopt);

    // Nor does it open every file.
    config.Set(ForcedViewerModeKey, static_cast<int>(ViewMode::Table));
    CHECK(ForcedViewerMode(config) == std::nullopt);
    CHECK(InitialFileTypeMode(config, "/in/report.pdf", {}) == ViewMode::Preview);
    config.Set(ForcedViewerModeKey, static_cast<int>(ViewMode::Hex));
    CHECK(InitialFileTypeMode(config, "/in/data.csv", {}) == ViewMode::Hex);
}

TEST_CASE("A mode chosen in the Viewer for a CSV file wins over Table")
{
    const auto storage = std::make_shared<NonPersistentOverwritesStorage>("{}");
    {
        ConfigImpl config(g_Defaults, storage);
        RememberFileTypeMode(config, "/in/first.csv", ViewMode::Text);
        RememberFileTypeMode(config, "/in/first.tsv", ViewMode::Preview);
        RememberFileTypeMode(config, "/in/notes.txt", ViewMode::Table); // not a table file: ignored
        config.Commit();
    }
    ConfigImpl reopened(g_Defaults, storage);
    CHECK(InitialFileTypeMode(reopened, "/else/second.csv", {}) == ViewMode::Text);
    CHECK(InitialFileTypeMode(reopened, "/else/second.tsv", {}) == ViewMode::Preview);
    CHECK(InitialFileTypeMode(reopened, "/else/second.tab", {}) == ViewMode::Table);
    CHECK(InitialFileTypeMode(reopened, "/else/notes.txt", {}) == ViewMode::Text);
    CHECK(ExtensionModes(reopened).size() == 2);

    // Switching back to Table is remembered the same way.
    RememberFileTypeMode(reopened, "/else/second.csv", ViewMode::Table);
    CHECK(InitialFileTypeMode(reopened, "/else/third.csv", {}) == ViewMode::Table);
}

TEST_CASE("Next Viewer Mode includes Table only for table files")
{
    CHECK(NextViewMode(ViewMode::Text, "/in/data.csv") == ViewMode::Hex);
    CHECK(NextViewMode(ViewMode::Hex, "/in/data.csv") == ViewMode::Preview);
    CHECK(NextViewMode(ViewMode::Preview, "/in/data.csv") == ViewMode::Table);
    CHECK(NextViewMode(ViewMode::Table, "/in/data.csv") == ViewMode::Text);
    CHECK(NextViewMode(ViewMode::Preview, "/in/data.TSV") == ViewMode::Table);
    CHECK(NextViewMode(ViewMode::Preview, "/in/data.tab") == ViewMode::Table);

    CHECK(NextViewMode(ViewMode::Preview, "/in/notes.txt") == ViewMode::Text);
    CHECK(NextViewMode(ViewMode::Preview, "/in/report.pdf") == ViewMode::Text);
    CHECK(NextViewMode(ViewMode::Table, "/in/notes.txt") == ViewMode::Text);

    ViewMode mode = ViewMode::Table;
    for( int i = 0; i < 4; ++i )
        mode = NextViewMode(mode, "/in/data.csv");
    CHECK(mode == ViewMode::Table);
}
TEST_CASE("The Viewer history stores Table so that older builds read Text")
{
    constexpr auto history_defaults = R"({"viewer":{"maximumHistoryEntries":100,"saveFileEnconding":true,
        "saveFileMode":true,"saveFilePosition":true,"saveFileWrapping":true,"saveFileSelection":true,
        "saveFileLanguage":true}})";
    ConfigImpl global(history_defaults, std::make_shared<NonPersistentOverwritesStorage>("{}"));
    const auto state_storage = std::make_shared<NonPersistentOverwritesStorage>("{}");
    ConfigImpl state(R"({"viewer":{"history":[]}})", state_storage);
    {
        History history(global, state, "viewer.history");
        history.AddEntry({.path = "/in/table.csv", .view_mode = ViewMode::Table});
        history.AddEntry({.path = "/in/notes.txt", .view_mode = ViewMode::Hex});
        history.SaveToStateConfig();
    }
    // What an older build reads: only Text, Hex or Preview in "mode".
    const auto saved = state.Get("viewer.history");
    REQUIRE(saved.IsArray());
    REQUIRE(saved.Size() == 2);
    for( const auto &entry : saved.GetArray() ) {
        REQUIRE(entry.HasMember("mode"));
        const int mode = entry["mode"].GetInt();
        CHECK(mode >= 0);
        CHECK(mode <= 2);
    }
    // This build restores Table from the separate field.
    History reopened(global, state, "viewer.history");
    CHECK(reopened.EntryByPath("/in/table.csv")->view_mode == ViewMode::Table);
    CHECK(reopened.EntryByPath("/in/notes.txt")->view_mode == ViewMode::Hex);

    CHECK(DecodeHistoryMode(3, false) == ViewMode::Table); // written by test builds before the separate field
    CHECK(DecodeHistoryMode(7, false) == ViewMode::Text);
    CHECK(DecodeHistoryMode(std::nullopt, false) == ViewMode::Text);
    CHECK(DecodeHistoryMode(0, true) == ViewMode::Table);
}

} // namespace ViewerTableModeTests
