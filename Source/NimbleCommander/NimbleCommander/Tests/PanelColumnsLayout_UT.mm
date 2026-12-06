// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "Tests.h"

#include <NimbleCommander/States/FilePanels/Views/PanelColumnsLayout.h>

using namespace nc::panel::columns;

#define PREFIX "PanelColumnsLayout "

TEST_CASE(PREFIX "a column keeps its width however many columns there are")
{
    // The current column used to fill the whole panel while it was alone and shrink once a second
    // column appeared, so moving the cursor between a file and a folder resized it.
    CHECK(ColumnWidth(1000.) == MaxColumnWidth);
    CHECK(ColumnWidth(600.) == 200.);
    CHECK(ColumnWidth(300.) == MinColumnWidth);
    CHECK(ColumnWidth(601.) == 200.); // whole points, no blurry edges
}

TEST_CASE(PREFIX "the strip leaves room for the next column even while it is empty")
{
    CHECK(DocumentWidth(400., 0, 200.) == 400.);
    CHECK(DocumentWidth(400., 1, 200.) == 600.);
    CHECK(DocumentWidth(400., 3, 200.) == 1000.);
    CHECK(DocumentWidth(2000., 3, 260.) == 2000.);
    CHECK(DocumentWidth(500., 6, 166.) == 1330.); // 2 points after the last column
}

TEST_CASE(PREFIX "the strip scrolls only as far as needed to show the current and the next column")
{
    // viewport 400, columns 200 - no room for the parent: the current column at ancestors * 200
    CHECK(RevealOffset(0., 400., 0, 200.) == 0.);
    CHECK(RevealOffset(0., 400., 1, 200.) == 200.);   // stepped into a folder
    CHECK(RevealOffset(200., 400., 1, 200.) == 200.); // a refresh or a cursor move: no movement
    CHECK(RevealOffset(600., 400., 1, 200.) == 200.); // went up: the current column at the left edge
    CHECK(RevealOffset(0., 400., 3, 200.) == 600.);   // arrived from elsewhere
    // A wide viewport shows the first columns without scrolling
    CHECK(RevealOffset(0., 1000., 2, 200.) == 0.);
    // The user scrolled to see an ancestor, then the panel grew wide enough: nothing out of range
    CHECK(RevealOffset(500., 1000., 2, 200.) == 0.);
    // Three columns of 166 in 500 points: the parent, the current folder and the next column, with
    // the first visible column starting at its edge
    CHECK(RevealOffset(0., 500., 6, 166.) == 830.);
    CHECK(RevealOffset(830., 500., 6, 166.) == 830.);
    CHECK(RevealOffset(996., 500., 6, 166.) == 830.); // went up, or the parents were loaded later
    CHECK(RevealOffset(830., 500., 7, 166.) == 996.); // stepped in
    CHECK(RevealOffset(0., 1000., 1, 200.) == 0.);    // everything fits
    // The user scrolled to see one more ancestor; moving the cursor or a refresh leaves it there
    CHECK(RevealOffset(300., 700., 3, 200.) == 300.);
}

TEST_CASE(PREFIX "a mouse wheel decides every event on its own")
{
    ScrollAxisLock lock;
    CHECK(lock.IsHorizontal({.dx = -3., .dy = 0.}));
    CHECK(!lock.IsHorizontal({.dx = 0., .dy = 3.}));
    CHECK(!lock.IsHorizontal({.dx = 1., .dy = 2.}));
}

TEST_CASE(PREFIX "a trackpad gesture keeps its direction, momentum included")
{
    ScrollAxisLock lock;
    CHECK(!lock.IsHorizontal({.phase = ScrollPhase::MayBegin}));
    CHECK(lock.IsHorizontal({.phase = ScrollPhase::Began, .dx = -6., .dy = 1.}));
    CHECK(lock.IsHorizontal({.phase = ScrollPhase::Changed, .dx = -1., .dy = 4.})); // drifts, stays horizontal
    CHECK(lock.IsHorizontal({.phase = ScrollPhase::Ended}));
    CHECK(lock.IsHorizontal({.momentum = ScrollPhase::Began, .dx = -2., .dy = 0.}));
    CHECK(lock.IsHorizontal({.momentum = ScrollPhase::Changed, .dx = 0., .dy = 1.}));
    CHECK(lock.IsHorizontal({.momentum = ScrollPhase::Ended}));

    // The next gesture starts afresh
    CHECK(!lock.IsHorizontal({.phase = ScrollPhase::Began, .dx = 1., .dy = -5.}));
    CHECK(!lock.IsHorizontal({.phase = ScrollPhase::Changed, .dx = -8., .dy = 0.}));
    CHECK(!lock.IsHorizontal({.momentum = ScrollPhase::Changed, .dx = -8., .dy = 0.}));

    // A gesture whose first event carries no movement is decided by the first one that does
    CHECK(!lock.IsHorizontal({.phase = ScrollPhase::Began}));
    CHECK(lock.IsHorizontal({.phase = ScrollPhase::Changed, .dx = 5., .dy = 0.}));
    CHECK(lock.IsHorizontal({.phase = ScrollPhase::Changed, .dx = 0., .dy = 5.}));
}

TEST_CASE(PREFIX
          "a click opens rows of the column after the current one only once it shows the folder under the cursor")
{
    // Folder A is under the cursor and shown; the cursor moves on to B, and for a moment the column
    // still shows A's rows. A click on one of them must not open A's subfolder.
    CHECK(ShowsRequestedFolder("/Users/me/A/", "/Users/me/A"));
    CHECK_FALSE(ShowsRequestedFolder("/Users/me/A/", "/Users/me/B"));
    CHECK(ShowsRequestedFolder("/Users/me/B/", "/Users/me/B"));
    // A folder whose name starts with the other's
    CHECK_FALSE(ShowsRequestedFolder("/Users/me/A/", "/Users/me/AB"));
    CHECK_FALSE(ShowsRequestedFolder("/Users/me/AB/", "/Users/me/A"));
    // Nothing under the cursor, or nothing loaded yet
    CHECK_FALSE(ShowsRequestedFolder("/Users/me/A/", ""));
    CHECK_FALSE(ShowsRequestedFolder("", "/Users/me/A"));
    CHECK(ShowsRequestedFolder("/", "/"));
}

TEST_CASE(PREFIX "enclosing folders are loaded nearest first, each placed in front of the folder it encloses")
{
    const auto chain = AncestorChain("/Users/me/Documents/", MaxAncestorColumns);
    REQUIRE(chain.size() == 3);
    CHECK(chain[0].folder == "/Users/me/");
    CHECK(chain[0].below == "/Users/me/Documents");
    CHECK(chain[0].on_path == "Documents");
    CHECK(chain[1].folder == "/Users/");
    CHECK(chain[1].below == "/Users/me");
    CHECK(chain[1].on_path == "me");
    CHECK(chain[2].folder == "/");
    CHECK(chain[2].below == "/Users");
    CHECK(chain[2].on_path == "Users");

    CHECK(AncestorChain("/Users/me", MaxAncestorColumns).size() == 2);
    CHECK(AncestorChain("/", MaxAncestorColumns).empty());
    CHECK(AncestorChain("", MaxAncestorColumns).empty());

    // Deep folders get at most the number of columns shown.
    std::string deep;
    for( int i = 0; i < 20; ++i )
        deep += "/d" + std::to_string(i);
    const auto limited = AncestorChain(deep, MaxAncestorColumns);
    REQUIRE(limited.size() == MaxAncestorColumns);
    CHECK(limited.front().on_path == "d19");
    CHECK(limited.back().on_path == "d8");
}

TEST_CASE(PREFIX "only the native file system gets more than the parent folder loaded speculatively")
{
    // FTP, for one, lists through a single connection: a run of listings would hold up the panel.
    CHECK(AncestorsToLoad(true) == MaxAncestorColumns);
    CHECK(AncestorsToLoad(false) == 1);
    const auto remote = AncestorChain("/pub/releases/2026/", AncestorsToLoad(false));
    REQUIRE(remote.size() == 1);
    CHECK(remote[0].folder == "/pub/releases/");
}
