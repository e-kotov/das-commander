// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "Tests.h"
#include <Config/ConfigImpl.h>
#include <Config/NonPersistentOverwritesStorage.h>
#include <Config/RapidJSON.h>
#include <NimbleCommander/Core/Theming/ThemePersistence.h>
#include <NimbleCommander/Core/Theming/ThemesManager.h>

#include <algorithm>
#include <cmath>
#include <filesystem>
#include <fstream>
#include <memory>
#include <set>
#include <string>
#include <string_view>
#include <vector>

using nc::ThemePersistence;
using nc::ThemesManager;
using nc::config::ConfigImpl;
using nc::config::NonPersistentOverwritesStorage;

#define PREFIX "BuiltInThemes "

namespace {

std::string ReplQuotes(std::string_view _src)
{
    std::string s(_src);
    std::ranges::replace(s, '\'', '\"');
    return s;
}

// The bundled Config.json, parsed with its comments.
const nc::config::Document &BundledConfig()
{
    [[clang::no_destroy]] static const std::unique_ptr<nc::config::Document> doc = [] {
        const std::filesystem::path path =
            std::filesystem::path(__FILE__).parent_path().parent_path() / "Resources" / "Config.json";
        std::ifstream stream(path);
        const std::string text((std::istreambuf_iterator<char>(stream)), std::istreambuf_iterator<char>());
        auto d = std::make_unique<nc::config::Document>();
        d->Parse<rapidjson::kParseCommentsFlag>(text.c_str());
        return d;
    }();
    return *doc;
}

const nc::config::Value &BundledThemes()
{
    return BundledConfig()["themes"]["themes_v1"];
}

std::vector<std::string> BundledThemeNames()
{
    std::vector<std::string> names;
    for( const auto &theme : BundledThemes().GetArray() )
        names.emplace_back(theme["themeName"].GetString());
    return names;
}

// WCAG 2 relative luminance of an opaque colour.
double RelativeLuminance(NSColor *_color)
{
    NSColor *const c = [_color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    const auto linear = [](double v) { return v <= 0.04045 ? v / 12.92 : std::pow((v + 0.055) / 1.055, 2.4); };
    return (0.2126 * linear(c.redComponent)) + (0.7152 * linear(c.greenComponent)) + (0.0722 * linear(c.blueComponent));
}

// Contrast ratio of _fg drawn over the opaque _bg, blending a translucent _fg first.
double ContrastRatio(NSColor *_fg, NSColor *_bg)
{
    NSColor *const fg = [_fg colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    NSColor *const bg = [_bg colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    const double a = fg.alphaComponent;
    NSColor *const blended = [NSColor colorWithSRGBRed:(fg.redComponent * a) + (bg.redComponent * (1. - a))
                                                 green:(fg.greenComponent * a) + (bg.greenComponent * (1. - a))
                                                  blue:(fg.blueComponent * a) + (bg.blueComponent * (1. - a))
                                                 alpha:1.];
    const double l1 = RelativeLuminance(blended);
    const double l2 = RelativeLuminance(bg);
    return (std::max(l1, l2) + 0.05) / (std::min(l1, l2) + 0.05);
}

std::string HeaderTextColor(const ThemesManager &_manager, const std::string &_theme)
{
    const auto doc = _manager.ThemeData(_theme);
    if( !doc->IsObject() )
        return {};
    const auto it = doc->FindMember("filePanelsHeaderTextColor");
    return it != doc->MemberEnd() && it->value.IsString() ? it->value.GetString() : std::string{};
}

// Bundled defaults of a newer version: Light and Dark were retuned, "Rosé Pine" and "GitHub Light" are new.
constexpr std::string_view g_NewDefaults = "\
{\
    'current': 'Light',\
    'themes': {\
        'themes_v1': [\
            {'themeName': 'Light', 'themeAppearance': 'light', 'filePanelsHeaderTextColor': '#525866'},\
            {'themeName': 'Dark', 'themeAppearance': 'dark', 'filePanelsHeaderTextColor': '#9898A2'},\
            {'themeName': 'Rosé Pine', 'themeAppearance': 'dark', 'filePanelsHeaderTextColor': '#A39FBE'},\
            {'themeName': 'GitHub Light', 'themeAppearance': 'light', 'filePanelsHeaderTextColor': '#59636E'}\
        ]\
    }\
}";

// What an older version saved after the user edited Light: the whole theme list, including Dark as it was
// bundled then, a custom theme, and a custom theme that happens to share its name with a new bundled one.
constexpr std::string_view g_SavedByOlderVersion = "\
{\
    'themes': {\
        'themes_v1': [\
            {'themeName': 'Light', 'themeAppearance': 'light', 'filePanelsHeaderTextColor': '#FF0000'},\
            {'themeName': 'Dark', 'themeAppearance': 'dark', 'filePanelsHeaderTextColor': '#777777'},\
            {'themeName': 'Mine', 'themeAppearance': 'dark', 'filePanelsHeaderTextColor': '#123456'},\
            {'themeName': 'Rosé Pine', 'themeAppearance': 'light', 'filePanelsHeaderTextColor': '#654321'}\
        ]\
    }\
}";

} // namespace

TEST_CASE(PREFIX "keep every earlier theme name and add GitHub Light, Rosé Pine and Rosé Pine Dawn")
{
    // Users' settings refer to themes by name (the selected theme, automatic switching), so a bundled theme
    // must never be renamed or dropped.
    REQUIRE(BundledThemes().IsArray());
    const std::vector<std::string> names = BundledThemeNames();
    const std::set<std::string> unique(names.begin(), names.end());
    CHECK(unique.size() == names.size());
    CHECK(names.size() == 18);
    for( const char *name : {"Light",
                             "Dark",
                             "Classic",
                             "Solarized Dark",
                             "Solarized Light",
                             "Nord",
                             "Dracula",
                             "Gruvbox Dark",
                             "Gruvbox Light",
                             "One Dark",
                             "Tokyo Night",
                             "Catppuccin Mocha",
                             "Catppuccin Latte",
                             "GitHub Dark",
                             "Monokai",
                             "GitHub Light",
                             "Rosé Pine",
                             "Rosé Pine Dawn"} ) {
        INFO(name);
        CHECK(unique.contains(name));
    }
    const auto &switching = BundledConfig()["themes"]["automaticSwitching"];
    CHECK(unique.contains(switching["light"].GetString()));
    CHECK(unique.contains(switching["dark"].GetString()));
}

TEST_CASE(PREFIX "have a light or dark appearance and only colours that parse")
{
    REQUIRE(BundledThemes().IsArray());
    for( const auto &theme : BundledThemes().GetArray() ) {
        const std::string name = theme["themeName"].GetString();
        INFO(name);
        const std::string_view appearance = theme["themeAppearance"].GetString();
        CHECK((appearance == "light" || appearance == "dark"));
        for( auto it = theme.MemberBegin(); it != theme.MemberEnd(); ++it ) {
            // Every string entry named ...Color..., including terminalAnsiColor0 to terminalAnsiColorF but not the
            // filePanelsColoringRules_v1 array.
            const char *const key = it->name.GetString();
            if( !it->value.IsString() || !std::string_view{key}.contains("Color") )
                continue;
            INFO(key);
            CHECK(ThemePersistence::ExtractColor(theme, key) != nil);
        }
    }
}

TEST_CASE(PREFIX "draw the breadcrumb separators with at least 3:1 contrast on the panel header")
{
    // WCAG 2.1 non-text contrast. Before the retune several themes used separators of about 2:1.
    REQUIRE(BundledThemes().IsArray());
    for( const auto &theme : BundledThemes().GetArray() ) {
        INFO(theme["themeName"].GetString());
        NSColor *const separator = ThemePersistence::ExtractColor(theme, "filePanelsHeaderPathSeparatorColor");
        REQUIRE(separator != nil);
        for( const char *background :
             {"filePanelsHeaderActiveBackgroundColor", "filePanelsHeaderInactiveBackgroundColor"} ) {
            INFO(background);
            NSColor *const bg = ThemePersistence::ExtractColor(theme, background);
            REQUIRE(bg != nil);
            CHECK(ContrastRatio(separator, bg) >= 3.);
        }
    }
}

TEST_CASE(PREFIX "changed in an update leave the user's saved copies alone and add the new ones")
{
    ConfigImpl config{ReplQuotes(g_NewDefaults),
                      std::make_shared<NonPersistentOverwritesStorage>(ReplQuotes(g_SavedByOlderVersion))};
    const ThemesManager man(config, "current", "themes");

    CHECK(man.ThemeNames() == std::vector<std::string>{"Light", "Dark", "Rosé Pine", "GitHub Light", "Mine"});
    CHECK(HeaderTextColor(man, "Light") == "#FF0000");     // customised by the user
    CHECK(HeaderTextColor(man, "Dark") == "#777777");      // saved along with it, so not retuned either
    CHECK(HeaderTextColor(man, "Rosé Pine") == "#654321"); // the user's theme wins over the new bundled one
    CHECK(HeaderTextColor(man, "Mine") == "#123456");
    CHECK(HeaderTextColor(man, "GitHub Light") == "#59636E"); // new bundled theme
}

TEST_CASE(PREFIX "changed in an update reach users who never saved a theme")
{
    ConfigImpl config{ReplQuotes(g_NewDefaults), std::make_shared<NonPersistentOverwritesStorage>("")};
    const ThemesManager man(config, "current", "themes");
    CHECK(HeaderTextColor(man, "Light") == "#525866");
    CHECK(HeaderTextColor(man, "Dark") == "#9898A2");
    CHECK(HeaderTextColor(man, "Rosé Pine") == "#A39FBE");
}

TEST_CASE(PREFIX "can all be reverted after an update, which names the changed ones and keeps custom themes")
{
    ConfigImpl config{ReplQuotes(g_NewDefaults),
                      std::make_shared<NonPersistentOverwritesStorage>(ReplQuotes(g_SavedByOlderVersion))};
    ThemesManager man(config, "current", "themes");

    // The confirmation lists these, including the custom theme that now has a bundled theme's name.
    CHECK(man.HasAnyModifiedDefaultTheme());
    CHECK(man.ModifiedDefaultThemeNames() == std::vector<std::string>{"Light", "Dark", "Rosé Pine"});

    CHECK(man.DiscardAllThemesChanges());
    CHECK(!man.HasAnyModifiedDefaultTheme());
    CHECK(man.ModifiedDefaultThemeNames().empty());
    CHECK(man.ThemeNames() == std::vector<std::string>{"Light", "Dark", "Rosé Pine", "GitHub Light", "Mine"});
    CHECK(HeaderTextColor(man, "Light") == "#525866");
    CHECK(HeaderTextColor(man, "Dark") == "#9898A2");
    CHECK(HeaderTextColor(man, "Rosé Pine") == "#A39FBE");
    CHECK(HeaderTextColor(man, "Mine") == "#123456");
    CHECK(!man.DiscardAllThemesChanges());
}

TEST_CASE(PREFIX "follow later updates again once all are reverted and no custom theme is left")
{
    // Only Light was changed, and there is no custom theme.
    const auto saved = "\
    {\
        'themes': {\
            'themes_v1': [\
                {'themeName': 'Light', 'themeAppearance': 'light', 'filePanelsHeaderTextColor': '#FF0000'},\
                {'themeName': 'Dark', 'themeAppearance': 'dark', 'filePanelsHeaderTextColor': '#9898A2'},\
                {'themeName': 'Rosé Pine', 'themeAppearance': 'dark', 'filePanelsHeaderTextColor': '#A39FBE'},\
                {'themeName': 'GitHub Light', 'themeAppearance': 'light', 'filePanelsHeaderTextColor': '#59636E'}\
            ]\
        }\
    }";
    ConfigImpl config{ReplQuotes(g_NewDefaults), std::make_shared<NonPersistentOverwritesStorage>(ReplQuotes(saved))};
    ThemesManager man(config, "current", "themes");
    CHECK(man.ModifiedDefaultThemeNames() == std::vector<std::string>{"Light"});
    REQUIRE(man.DiscardAllThemesChanges());

    // The saved list equals the bundled one again, so it is no longer kept as an override.
    const nc::config::Value stored = config.Get("themes.themes_v1");
    const nc::config::Value bundled = config.GetDefault("themes.themes_v1");
    const bool same = stored == bundled;
    CHECK(same);
}
