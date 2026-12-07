// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
// Runs the Table mode page's own tests (tests/js/table.test.js) with Node.js, when it is installed.
#include "Tests.h"
#include <cstdlib>
#include <filesystem>
#include <string>

namespace ViewerTableModePageTests {

TEST_CASE("Table mode page fetches and caches rows within its limits")
{
    if( std::system("command -v node >/dev/null 2>&1") != 0 )
        SKIP("Node.js is not installed");
    const auto viewer = std::filesystem::path(__FILE__).parent_path().parent_path();
    const auto test = viewer / "tests/js/table.test.js";
    const auto page = viewer / "resources/TableMode/table.js";
    const std::string command = "node '" + test.native() + "' '" + page.native() + "'";
    CHECK(std::system(command.c_str()) == 0);
}

} // namespace ViewerTableModePageTests
