// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "Tests.h"

#include <NimbleCommander/States/FilePanels/Views/PanelColumnsLayout.h>
#include <initializer_list>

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

TEST_CASE(PREFIX "folders are listed speculatively only where listing is local")
{
    // FTP, for one, lists through a single connection under a lock and can't be asked for its cache
    // only: even one speculative listing could hold up the panel's own navigation. One rule decides
    // for the enclosing folders after a jump and for the folder under the cursor.
    using enum HostKind;
    const auto lists = [](std::initializer_list<HostKind> _host_and_parents) {
        return ListsSpeculatively(std::span<const HostKind>(_host_and_parents.begin(), _host_and_parents.size()));
    };
    CHECK(lists({Native}));
    CHECK(lists({Archive, Native}));          // a ZIP on the Mac's disk, also one open for editing
    CHECK(lists({Archive, Archive, Native})); // a ZIP inside a ZIP
    CHECK_FALSE(lists({Other}));              // FTP, SFTP, WebDAV, ...
    CHECK_FALSE(lists({Archive, Other}));     // a ZIP opened from FTP
    CHECK_FALSE(lists({Archive, Archive, Other}));
    CHECK_FALSE(lists({}));
    CHECK(AncestorsToLoad(true) == MaxAncestorColumns);
    CHECK(AncestorsToLoad(false) == 0);
    CHECK(AncestorChain("/pub/releases/2026/", AncestorsToLoad(false)).empty());
}

TEST_CASE(PREFIX "repeated slashes don't cut the enclosing folders short")
{
    // A saved path like "/Users/me//Projects/": every step must compare equal to the trimmed
    // directory of the column it goes in front of, or that column and all after it are dropped.
    const auto chain = AncestorChain("/Users/me//Projects/", MaxAncestorColumns);
    REQUIRE(chain.size() == 3);
    CHECK(chain[0].folder == "/Users/me/");
    CHECK(chain[0].below == "/Users/me//Projects");
    CHECK(chain[0].on_path == "Projects");
    CHECK(chain[1].folder == "/Users/");
    CHECK(chain[1].below == "/Users/me");
    CHECK(chain[1].on_path == "me");
    CHECK(chain[2].folder == "/");
    CHECK(chain[2].below == "/Users");

    const auto rooted = AncestorChain("//Volumes///", MaxAncestorColumns);
    REQUIRE(rooted.size() == 1);
    CHECK(rooted[0].folder == "/");
    CHECK(rooted[0].below == "//Volumes");
    CHECK(rooted[0].on_path == "Volumes");
}

TEST_CASE(PREFIX "a tab in the background stops loading enclosing folders and resumes when shown")
{
    AncestorBatches batches;
    const auto first = batches.Start(true);
    REQUIRE(first);
    const auto first_cancelled = batches.CancelChecker(*first);
    CHECK_FALSE(first_cancelled());

    // The tab goes to the background while the batch runs: it stops, and resumes when shown.
    batches.Suspend();
    CHECK(first_cancelled());
    CHECK_FALSE(batches.IsCurrent(*first));
    CHECK(batches.Resume());
    CHECK_FALSE(batches.Resume()); // once

    // A batch that finished leaves nothing to resume.
    const auto second = batches.Start(true);
    REQUIRE(second);
    batches.Finish(*second);
    batches.Suspend();
    CHECK_FALSE(batches.CancelChecker(*second)());
    CHECK_FALSE(batches.Resume());

    // A batch asked for while the tab is in the background starts only once it is shown.
    CHECK_FALSE(batches.Start(false));
    CHECK(batches.Resume());

    // Starting a batch cancels the previous one, whose late completion changes nothing.
    const auto third = batches.Start(true);
    const auto fourth = batches.Start(true);
    REQUIRE(third);
    REQUIRE(fourth);
    CHECK(batches.CancelChecker(*third)());
    batches.Finish(*third);
    batches.Suspend();
    CHECK(batches.CancelChecker(*fourth)());
    CHECK(batches.Resume());

    // Columns that moved on need nothing, also after the tab was in the background.
    CHECK_FALSE(batches.Start(false));
    batches.Cancel();
    CHECK_FALSE(batches.Resume());
}

TEST_CASE(PREFIX "a tab in the background starts no listing of the folder under the cursor")
{
    ChildListingGate gate;
    CHECK(gate.MayStart(true));
    CHECK_FALSE(gate.Resume());

    // A navigation finishes while the tab is in the background and the cursor moves twice: no
    // listing starts, and one request for the latest cursor follows once the tab is shown.
    CHECK_FALSE(gate.MayStart(false));
    CHECK_FALSE(gate.MayStart(false));
    CHECK(gate.Resume());
    CHECK_FALSE(gate.Resume());

    // A listing still loading when the tab goes to the background is requested again.
    CHECK(gate.MayStart(true));
    gate.Suspend(true);
    CHECK(gate.Resume());
    // One that had arrived is not.
    CHECK(gate.MayStart(true));
    gate.Suspend(false);
    CHECK_FALSE(gate.Resume());

    // The cursor moved to a file meanwhile: nothing to request.
    CHECK_FALSE(gate.MayStart(false));
    gate.Drop();
    CHECK_FALSE(gate.Resume());
}

TEST_CASE(PREFIX "a loaded parent column scrolls into view only if the user hasn't scrolled the strip")
{
    StripPlacement placement;
    CHECK_FALSE(placement.MovedByUser(0.));
    placement.Placed(200.);
    CHECK_FALSE(placement.MovedByUser(200.));

    // A parent column arrives and is inserted in front: the strip moves by a column to keep the
    // visible ones in place. Nobody scrolled, so the parent may scroll into view.
    placement.Shifted(200., 150., 350.);
    CHECK_FALSE(placement.MovedByUser(350.));

    // The user scrolls sideways (e.g. while the tab was in the background), then another column
    // arrives and shifts the strip: the strip is still where the user put it, not to be revealed.
    CHECK(placement.MovedByUser(120.));
    placement.Shifted(120., 150., 270.);
    CHECK(placement.MovedByUser(270.));
    placement.Shifted(270., 150., 420.);
    CHECK(placement.MovedByUser(420.));

    // A navigation places the strip again.
    placement.Placed(420.);
    CHECK_FALSE(placement.MovedByUser(420.));
}

TEST_CASE(PREFIX "going up one level is told apart from other moves")
{
    CHECK(WentUp("/pub/releases", "/pub"));
    CHECK(WentUp("/pub/releases/", "/pub/"));
    CHECK(WentUp("/pub", "/"));
    CHECK(WentUp("/Users/me//Projects", "/Users/me"));
    CHECK_FALSE(WentUp("/pub/releases", "/"));
    CHECK_FALSE(WentUp("/pub/releases", "/pub/releases"));
    CHECK_FALSE(WentUp("/pub", "/pub/releases"));
    CHECK_FALSE(WentUp("/", "/"));
    CHECK_FALSE(WentUp("/pubs/releases", "/pub"));
}

TEST_CASE(PREFIX "a refresh on a network host empties the column of the folder left behind")
{
    // Go To /pub/releases on FTP, go up: the releases rows are kept for the next column. Another
    // client renames a file in releases, and /pub is refreshed with releases still under the cursor:
    // the kept rows are outdated and FTP isn't asked again, so the column goes empty.
    CHECK(DropsChildOnRelisting(true, true, false));
    // Native folders and archives keep their column.
    CHECK_FALSE(DropsChildOnRelisting(true, true, true));
    // Not a new listing of the same folder (e.g. sorting changed), or nothing shown
    CHECK_FALSE(DropsChildOnRelisting(false, true, false));
    CHECK_FALSE(DropsChildOnRelisting(true, false, false));
}
