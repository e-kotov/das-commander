// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "Tests.h"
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

    // Ordinary slots are restored as saved, whatever they hold.
    CHECK(RestorableLayoutIndex(0, ten) == 0);
    CHECK(RestorableLayoutIndex(9, ten) == 9);
    CHECK(RestorableLayoutIndex(42, ten) == 42);
    CHECK(RestorableLayoutIndex(-1, ten) == -1);

    // The old Columns index goes to the first Columns slot, or nowhere.
    CHECK(RestorableLayoutIndex(LegacyColumnsLayoutIndex, ten) == -1);
    ten[7] = Columns();
    ten[8] = Columns();
    CHECK(RestorableLayoutIndex(LegacyColumnsLayoutIndex, ten) == 7);

    // With an eleventh slot, index 10 is that slot.
    Layouts eleven = ten;
    eleven.emplace_back(Disabled("Eleventh"));
    CHECK(RestorableLayoutIndex(LegacyColumnsLayoutIndex, eleven) == 10);
}
