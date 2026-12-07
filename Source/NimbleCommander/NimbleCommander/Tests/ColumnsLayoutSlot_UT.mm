// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "Tests.h"
#include <Config/ConfigImpl.h>
#include <Config/NonPersistentOverwritesStorage.h>
#include <Config/RapidJSON.h>
#include <NimbleCommander/States/FilePanels/ColumnsLayoutSlot.h>
#include <filesystem>
#include <fstream>
#include <sstream>

#define PREFIX "nc::panel::ColumnsLayoutSlot "

using namespace nc::panel;
using Layouts = std::vector<std::shared_ptr<const PanelViewLayout>>;

namespace {

nc::config::Value ParseJSON(const std::string &_json)
{
    rapidjson::Document doc;
    REQUIRE_FALSE(doc.Parse<rapidjson::kParseCommentsFlag>(_json.c_str()).HasParseError());
    nc::config::Value v;
    v.CopyFrom(doc, nc::config::g_CrtAllocator);
    return v;
}

// Loads an array of layouts the way PanelViewLayoutsStorage does.
Layouts LoadLayouts(const nc::config::Value &_array)
{
    REQUIRE(_array.IsArray());
    Layouts layouts;
    for( auto i = _array.Begin(), e = _array.End(); i != e; ++i ) {
        auto layout = LoadLayout(*i);
        REQUIRE(layout);
        layouts.emplace_back(std::make_shared<const PanelViewLayout>(std::move(*layout)));
    }
    return layouts;
}

std::shared_ptr<const PanelViewLayout> Disabled(const char *_name)
{
    return std::make_shared<const PanelViewLayout>(PanelViewLayout{.name = _name, .layout = PanelViewDisabledLayout{}});
}

std::shared_ptr<const PanelViewLayout> Columns(const char *_name = "Columns")
{
    return std::make_shared<const PanelViewLayout>(
        PanelViewLayout{.name = _name, .layout = PanelViewFolderColumnsLayout{}});
}

// Ten slots as saved by builds that had Columns outside of them: the defaults of those builds, with
// the column widths a List panel writes back after a resize.
const auto g_SavedLegacyLayouts = R"([
    {"title": "Short", "brief": {"mode": 1, "fixed_mode_width": 150, "fixed_amount_value": 3,
     "dynamic_width_min": 100, "dynamic_width_max": 300, "dynamic_width_equal": false, "icon_scale": 1}},
    {"title": "Medium", "brief": {"mode": 2, "fixed_mode_width": 150, "fixed_amount_value": 3,
     "dynamic_width_min": 100, "dynamic_width_max": 300, "dynamic_width_equal": false, "icon_scale": 1}},
    {"title": "Full", "list": {"columns": [{"kind": 1, "width": 412}, {"kind": 2, "width": 90},
     {"kind": 3, "width": 140}, {"kind": 5, "width": 140}, {"kind": 4, "width": 140}], "icon_scale": 1}},
    {"title": "Wide", "list": {"columns": [{"kind": 1, "width": 600}, {"kind": 2, "width": 90}], "icon_scale": 1}},
    {"title": "Gallery", "gallery": {"icon_scale": 1, "text_lines": 2}},
    {"title": "Custom Layout VI", "disabled": null},
    {"title": "Custom Layout VII", "disabled": null},
    {"title": "Custom Layout VIII", "disabled": null},
    {"title": "Custom Layout IX", "disabled": null},
    {"title": "Custom Layout X", "disabled": null}
])";

// The layouts as the panels write them back to the config.
nc::config::Value SaveLayouts(const Layouts &_layouts)
{
    nc::config::Value array{rapidjson::kArrayType};
    for( const auto &layout : _layouts )
        array.PushBack(SaveLayout(*layout), nc::config::g_CrtAllocator);
    return array;
}

std::string Replaced(std::string _text, std::string_view _what, std::string_view _with)
{
    const auto pos = _text.find(_what);
    REQUIRE(pos != std::string::npos);
    return _text.replace(pos, _what.size(), _with);
}

const auto g_LayoutsPath = "filePanel.layout.layouts_v1";
const auto g_CustomLayoutVI = R"({"title": "Custom Layout VI", "disabled": null})";

// The config of a build with Columns in slot 6: the defaults it ships, and the layouts an earlier
// build saved, which replace the default ones.
std::string Defaults()
{
    return R"({"filePanel": {"layout": {"layouts_v1": )" +
           Replaced(g_SavedLegacyLayouts, g_CustomLayoutVI, R"({"title": "Columns", "columns": {}})") + "}}}";
}

std::string Overwrites(const std::string &_layouts)
{
    return R"({"filePanel": {"layout": {"layouts_v1": )" + _layouts + "}}}";
}

} // namespace

TEST_CASE(PREFIX "a Columns layout survives saving and loading")
{
    const PanelViewLayout columns{.name = "Folders", .layout = PanelViewFolderColumnsLayout{}};
    const nc::config::Value saved = SaveLayout(columns);
    REQUIRE(saved.IsObject());
    CHECK(saved.HasMember("columns"));
    CHECK_FALSE(saved.HasMember("disabled"));
    const auto loaded = LoadLayout(saved);
    REQUIRE(loaded);
    CHECK(loaded->type() == PanelViewLayout::Type::FolderColumns);
    CHECK(*loaded == columns);

    // The other types still load as themselves, also next to the new key.
    const auto disabled = LoadLayout(SaveLayout(*Disabled("Off")));
    REQUIRE(disabled);
    CHECK(disabled->is_disabled());
    const auto layouts = LoadLayouts(ParseJSON(g_SavedLegacyLayouts));
    for( const auto &layout : layouts ) {
        const auto again = LoadLayout(SaveLayout(*layout));
        REQUIRE(again);
        CHECK(*again == *layout);
    }
}

TEST_CASE(PREFIX "the default layouts have Columns in slot 6")
{
    const auto path = std::filesystem::path(__FILE__).parent_path().parent_path() / "Resources" / "Config.json";
    std::ifstream file(path);
    REQUIRE(file);
    std::stringstream text;
    text << file.rdbuf();
    const nc::config::Value config = ParseJSON(text.str());
    auto layouts = LoadLayouts(config["filePanel"]["layout"]["layouts_v1"]);
    REQUIRE(layouts.size() == 10);
    CHECK(layouts[DefaultColumnsLayoutIndex]->type() == PanelViewLayout::Type::FolderColumns);
    CHECK(layouts[DefaultColumnsLayoutIndex]->name == "Columns");
    CHECK_FALSE(AddColumnsLayoutIfMissing(layouts));
}

TEST_CASE(PREFIX "layouts saved before Columns became a type get it in slot 6")
{
    auto layouts = LoadLayouts(ParseJSON(g_SavedLegacyLayouts));
    const Layouts before = layouts;
    REQUIRE(AddColumnsLayoutIfMissing(layouts));
    REQUIRE(layouts.size() == before.size());
    CHECK(layouts[5]->type() == PanelViewLayout::Type::FolderColumns);
    CHECK(layouts[5]->name == "Columns");
    for( size_t i = 0; i < layouts.size(); ++i )
        if( i != 5 )
            CHECK(layouts[i] == before[i]);

    // Running it again changes nothing.
    const Layouts migrated = layouts;
    CHECK_FALSE(AddColumnsLayoutIfMissing(layouts));
    CHECK(layouts == migrated);

    // A panel saved in the old Columns layout switches to the new slot.
    CHECK(RestorableLayoutIndex(LegacyColumnsLayoutIndex, layouts) == 5);
}

TEST_CASE(PREFIX "layouts that the user changed keep their slot 6")
{
    SECTION("Columns already in another slot")
    {
        auto layouts = LoadLayouts(ParseJSON(g_SavedLegacyLayouts));
        layouts[8] = Columns("Miller");
        const Layouts before = layouts;
        CHECK_FALSE(AddColumnsLayoutIfMissing(layouts));
        CHECK(layouts == before);
    }
    SECTION("slot 6 renamed")
    {
        auto layouts = LoadLayouts(ParseJSON(g_SavedLegacyLayouts));
        layouts[5] = Disabled("Spare");
        const Layouts before = layouts;
        CHECK_FALSE(AddColumnsLayoutIfMissing(layouts));
        CHECK(layouts == before);
    }
    SECTION("slot 6 in use")
    {
        auto layouts = LoadLayouts(ParseJSON(g_SavedLegacyLayouts));
        layouts[5] = std::make_shared<const PanelViewLayout>(
            PanelViewLayout{.name = "Custom Layout VI", .layout = PanelGalleryViewLayout{}});
        const Layouts before = layouts;
        CHECK_FALSE(AddColumnsLayoutIfMissing(layouts));
        CHECK(layouts == before);
    }
    SECTION("fewer than six slots")
    {
        Layouts layouts = {Disabled("A"), Disabled("B"), Disabled("C"), Disabled("D"), Disabled("Custom Layout VI")};
        CHECK_FALSE(AddColumnsLayoutIfMissing(layouts));
        CHECK(layouts.size() == 5);
        CHECK(layouts[4]->is_disabled());
    }
}

TEST_CASE(PREFIX "restores saved layout indices")
{
    Layouts ten;
    for( int i = 0; i < 10; ++i )
        ten.emplace_back(Disabled("Slot"));

    // The ten slots are restored as saved, whatever they hold; other indices give the default layout.
    CHECK(RestorableLayoutIndex(0, ten) == 0);
    CHECK(RestorableLayoutIndex(9, ten) == 9);
    CHECK(RestorableLayoutIndex(42, ten) == -1);
    CHECK(RestorableLayoutIndex(-1, ten) == -1);

    // The old Columns index goes to the first Columns slot, or nowhere.
    CHECK(RestorableLayoutIndex(LegacyColumnsLayoutIndex, ten) == -1);
    ten[7] = Columns();
    ten[8] = Columns();
    CHECK(RestorableLayoutIndex(LegacyColumnsLayoutIndex, ten) == 7);

    // Panels only switch to the ten slots, so a saved 10 is always the old Columns view, also when
    // the layouts have an eleventh entry.
    Layouts eleven = ten;
    eleven.emplace_back(std::make_shared<const PanelViewLayout>(
        PanelViewLayout{.name = "Eleventh", .layout = PanelGalleryViewLayout{}}));
    CHECK(RestorableLayoutIndex(LegacyColumnsLayoutIndex, eleven) == 7);
    eleven[7] = Disabled("Slot");
    eleven[8] = Disabled("Slot");
    CHECK(RestorableLayoutIndex(LegacyColumnsLayoutIndex, eleven) == -1);

    // An eleventh entry of type Columns is no slot: the panel would switch to it and save 10 again.
    eleven[10] = Columns();
    CHECK(RestorableLayoutIndex(LegacyColumnsLayoutIndex, eleven) == -1);
    CHECK(RestorableLayoutIndex(10, eleven) == -1);
    CHECK(RestorableLayoutIndex(11, eleven) == -1);
    eleven[3] = Columns();
    CHECK(RestorableLayoutIndex(LegacyColumnsLayoutIndex, eleven) == 3);
}

TEST_CASE(PREFIX "a Columns entry after the ten slots doesn't count as a Columns slot")
{
    auto layouts = LoadLayouts(ParseJSON(g_SavedLegacyLayouts));
    layouts.emplace_back(Columns("Eleventh"));
    REQUIRE(AddColumnsLayoutIfMissing(layouts));
    CHECK(layouts[5]->type() == PanelViewLayout::Type::FolderColumns);
    CHECK(RestorableLayoutIndex(LegacyColumnsLayoutIndex, layouts) == 5);
}

TEST_CASE(PREFIX "adds Columns to an upgraded config once, so that turning it off lasts")
{
    using nc::config::ConfigImpl;
    const auto done = ColumnsLayoutAddedConfigPath(g_LayoutsPath);
    CHECK(done == "filePanel.layout.columnsLayoutAdded");
    const auto storage = std::make_shared<nc::config::NonPersistentOverwritesStorage>(Overwrites(g_SavedLegacyLayouts));
    {
        ConfigImpl config{Defaults(), storage};
        CHECK_FALSE(config.GetBool(done));
        REQUIRE(AddColumnsLayoutOnce(config, g_LayoutsPath));
        CHECK(config.GetBool(done));
        auto layouts = LoadLayouts(config.Get(g_LayoutsPath));
        REQUIRE(layouts.size() == 10);
        CHECK(layouts[5]->type() == PanelViewLayout::Type::FolderColumns);
        // The user turns slot 6 off again.
        layouts[5] = Disabled("Custom Layout VI");
        config.Set(g_LayoutsPath, SaveLayouts(layouts));
    }
    // The next launch
    ConfigImpl config{Defaults(), storage};
    CHECK(config.GetBool(done));
    CHECK_FALSE(AddColumnsLayoutOnce(config, g_LayoutsPath));
    const auto layouts = LoadLayouts(config.Get(g_LayoutsPath));
    REQUIRE(layouts.size() == 10);
    CHECK(layouts[5]->is_disabled());
}

TEST_CASE(PREFIX "turning off Columns in another slot does not bring it back in slot 6")
{
    using nc::config::ConfigImpl;
    const auto saved = Replaced(g_SavedLegacyLayouts,
                                R"({"title": "Custom Layout VII", "disabled": null})",
                                R"({"title": "Columns", "columns": {}})");
    const auto storage = std::make_shared<nc::config::NonPersistentOverwritesStorage>(Overwrites(saved));
    {
        ConfigImpl config{Defaults(), storage};
        CHECK_FALSE(AddColumnsLayoutOnce(config, g_LayoutsPath));
        CHECK(config.GetBool(ColumnsLayoutAddedConfigPath(g_LayoutsPath)));
        auto layouts = LoadLayouts(config.Get(g_LayoutsPath));
        REQUIRE(layouts.size() == 10);
        CHECK(layouts[5]->is_disabled());
        CHECK(layouts[6]->type() == PanelViewLayout::Type::FolderColumns);
        layouts[6] = Disabled("Custom Layout VII");
        config.Set(g_LayoutsPath, SaveLayouts(layouts));
    }
    ConfigImpl config{Defaults(), storage};
    CHECK_FALSE(AddColumnsLayoutOnce(config, g_LayoutsPath));
    const auto layouts = LoadLayouts(config.Get(g_LayoutsPath));
    REQUIRE(layouts.size() == 10);
    for( const auto &layout : layouts )
        CHECK(layout->type() != PanelViewLayout::Type::FolderColumns);
}

TEST_CASE(PREFIX "adding Columns once leaves the other saved entries as they are")
{
    using nc::config::ConfigImpl;
    // An entry this build can't read stays in the config for a build that can.
    const auto saved = Replaced(g_SavedLegacyLayouts,
                                R"({"title": "Custom Layout IX", "disabled": null})",
                                R"({"title": "From the future", "hologram": {}})");
    ConfigImpl config{Defaults(), std::make_shared<nc::config::NonPersistentOverwritesStorage>(Overwrites(saved))};
    REQUIRE(AddColumnsLayoutOnce(config, g_LayoutsPath));
    const auto after = config.Get(g_LayoutsPath);
    REQUIRE(after.IsArray());
    REQUIRE(after.Size() == 10);
    CHECK(LoadLayout(after[5])->type() == PanelViewLayout::Type::FolderColumns);
    CHECK(after[8].HasMember("hologram"));
    const auto before = ParseJSON(saved);
    for( rapidjson::SizeType i = 0; i < 10; ++i )
        if( i != 5 )
            CHECK(after[i] == before[i]);
}

TEST_CASE(PREFIX "a config with the new defaults is only marked")
{
    nc::config::ConfigImpl config{Defaults(), std::make_shared<nc::config::NonPersistentOverwritesStorage>("")};
    const auto before = config.Get(g_LayoutsPath);
    CHECK_FALSE(AddColumnsLayoutOnce(config, g_LayoutsPath));
    CHECK(config.GetBool(ColumnsLayoutAddedConfigPath(g_LayoutsPath)));
    CHECK(config.Get(g_LayoutsPath) == before);
}

TEST_CASE(PREFIX "panels switch only to the ten slots, and Settings lists only those")
{
    CHECK(IsLayoutSlot(0));
    CHECK(IsLayoutSlot(9));
    CHECK_FALSE(IsLayoutSlot(LegacyColumnsLayoutIndex)); // an eleventh entry, even an enabled one
    CHECK_FALSE(IsLayoutSlot(-1));
    CHECK(ShownLayoutSlots(10) == 10);
    CHECK(ShownLayoutSlots(11) == 10);
    CHECK(ShownLayoutSlots(4) == 4);
}
