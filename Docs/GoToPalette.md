# Crawl-free Go To palette

Implementation and verification notes, 3 December 2026.

**Status:** draft pending a clean static-analysis gate and interactive macOS verification. The standard Debug
native build and tests passed at `9365434c1`; subsequent cleanup commits require their own CI check. Originally
developed against `main` at `6ac39c222e230105e6f05f911cb956bb48906d9b`, this branch now includes the changes from
[PR #6](https://github.com/e-kotov/das-commander/pull/6) at `b68a882b1304ade76f748bc9268e83154fe70753`.
PR #7 is stacked on that release branch until PR #6 lands. Its checks record subsequent CI results.

## Decision

Add **Go > Go To Palette...**, default **Ctrl + Cmd + G**, rebindable through the existing hotkey manager. The
palette searches a snapshot of known folders. It has no filesystem index, background crawler, directory watcher,
new path cache, or new history store. An arbitrary unvisited path goes through the existing Go To Folder dialog
or command line. Existing F1/F2 location popups and Go To Folder remain available.

This directly addresses the reasons the original palette was removed in
[PR #1](https://github.com/e-kotov/das-commander/pull/1). It reuses the fuzzy engine and popover options merged in
[PR #4](https://github.com/e-kotov/das-commander/pull/4).

PR #6's unified command palette remains available alongside this dedicated folder palette. Its exact-title
ranking is reused through `command_palette::Rank` with empty in-memory search history; Go To does not call the
command palette's preference-backed usage recorder. The folded `exact_title` buffer has the same composed-safe
bound as `title` and `path`; only the latter two take part in the dynamic-programming work budget.

## Existing code reused

| Existing component | Use in the patch |
| --- | --- |
| `Favorites.h` | Read `Favorites()` and `FrecentlyUsed(64)` once per opening. Existing visit reporting and persistence stay responsible for successful navigation. |
| `PanelHistory.h` | Copy `ListingPromise` payloads from `History::All()`, newest first. Use `MostRecent()` to skip the actual current location even while playing history. |
| `ShowGoToPopup.mm` | Follow its typed persistent-location and VFS-promise restoration routes through `Actions/Helpers`. Reuse `DirectoryChangeRequest` and `GoToDirWithContext`. |
| `CommandPalette.h` | Reuse `Candidate`, `FoldQuery`, `IsBlankQuery`, and `Rank`; no second fuzzy matcher. |
| `NCCommandPopover` | Reuse presentation, filtering delegate, bounded rows, keyboard selection, truncation and pointer behavior. Add opt-in search-field focus. |

The old `CommandItemBuilder` is deliberately not used unchanged: its default `RenderMenuIcon` calls path-specific
icon APIs through `LocationFormatter`. The new controller uses metadata-only labels and tooltips, without icons.
It does not call `ComposeFavoriteLocation`, whose root-directory handling can call `StatFS`.

## Sources, ordering and bounds

| Source | Snapshot limit | Empty-query order |
| --- | ---: | --- |
| Favorites | First 64 configured entries | Configured order |
| Active panel history | At most 128 inspected entries | Newest first, current location omitted |
| Frequently visited | Request 64 and enforce 64 | Existing frecency order |

Only uniform directory history entries are included; temporary/search-result listings are omitted. No other
window history, unvisited saved connection, Spotlight query, volume discovery or parent-directory expansion is
added. At most 256 entries are retained; deduplication normally reduces that count.

The snapshot and matching buffers live only as long as the palette. Clearing/filtering/cancelling it performs no
storage writes. Successful navigation uses the existing `History::Put` / `ReportLocationVisit` notifications.
This does not erase existing persistent frecency data or change its retention policy.

Source acquisition is metadata-only, but not all its cost is bounded by 256: `Favorites()` copies the existing
full favorites list, and `FrecentlyUsed(64)` currently walks/sorts retained eligible visits before returning its
limited result. This patch does not introduce another index to avoid that existing cost.

## Identity and Unicode

`GoToPalette.{h,mm}` stores each destination as either an existing shared persistent location or a copied
`ListingPromise`. Its display strings and folded matching strings are separate from the navigation payload.

Deduplication accepts only proven identity: the same persistent object, exactly equal uniform listing promises
(including manager and instance identity), or exactly equal raw paths when both locations are known native.
Case, Unicode normalization, symlink spelling, display text and hash values do not establish identity. Remote
favorites and history entries can remain duplicated when equivalence cannot be proved from available metadata;
keeping both is preferable to silently discarding a different host/account/archive. A missing VFS tag is handled
without dereferencing a null string.

Non-UTF-8 names use the app's existing MacRoman fallback for display only. Navigation retains their original
bytes. Empty, relative, NUL-containing, or over-16-KiB directory paths are omitted; over-16-KiB aliases/display
paths are also omitted. Accepted full display paths remain available as tooltips. Matching fields are capped at
2,048 UTF-16 units on composed-character boundaries before and after folding; text beyond that matching prefix
is not searched. Destinations are never truncated.

Raw queries above 256 UTF-16 units are rejected before folding. After folding, a query must also fit an aggregate
budget of 8,000,000 scoring cells across all title/path fields. A rejected query shows “Search is too long; use
fewer characters”. This bounds the dynamic-programming work independently of folding expansion. It is a work
budget, not a guaranteed wall-clock deadline.

The new palette starts in AppKit's text-field editor, types spaces/digits normally, yields Return/Escape/arrows
to marked text, and does not compute highlight offsets from folded text. Legacy table-focused popovers now
delete a whole composed character on Backspace. Search focus is opt-in for existing callers.

## Selection and failure behavior

1. Capture weak references to the original state, window and active panel, plus its navigation epoch.
2. Closing/filtering the palette performs no navigation. Return/click copies the selected typed destination,
   restores the parent window's key status and defers action to the next main-queue turn, as the command palette does.
3. Before restoration, require the original visible/key window, no sheet, panel membership, the same active panel,
   no field editor, and the original epoch. Begin a new epoch and restore through the panel's existing loading queue.
4. Before submitting the asynchronous `DirectoryChangeRequest`, check the same target and restoration epoch again.
   A newer navigation, closed/moved window, removed/switched panel or rename discards the result.
5. Missing/inaccessible targets beep only for a still-current, non-cancelled failure. There is no existence probe
   before selection and no new error dialog. Normal navigation may ask for privacy access or authentication.

Two small shared changes support this route: restoration helpers now report a non-cancelled null host as failure
once and check cancellation before/after work; `DirectoryChangeRequest` has an optional shared
`LoadingResultEpoch` output token. The real dispatcher writes it on every submission, including pending-request
replay. The callback retains the token independently of the request, avoiding both an ownership cycle and a
guessed future epoch. Existing callers allocate no token unless requested.

Persistent restoration is not necessarily interruptible while inside the existing restorer. The guards prevent
late delivery, but do not guarantee immediate cancellation of an already-started server/archive connection.
Failures before listing delivery keep the old listing; the existing panel deliberately retains a partial new
listing and marks it incomplete if streaming fails after its first chunk.

## Regression tests and verification

New tests are registered in `NimbleCommanderUT`:

| File | Cases | Main coverage |
| --- | ---: | --- |
| `GoToPalette_UT.mm` | 12 | Zero fake VFS/restoration calls while collecting/filtering; read counts/order; current/temporary history handling; ownership; distinct hosts/managers; raw identity; Unicode/fallback; missing tag; bounds and matching budget. |
| `CommandPopoverInput_UT.mm` | 4 | Actual field-editor focus, marked-text command routing, composed Backspace, keyboard selection/activation. |
| `GoToPaletteNavigation_UT.mm` | 7 | Actual palette controller/helpers with deterministic panel/window fakes; deferred selection; stale target/epoch guards; original host/path; null/exception/cancellation behavior; callback/token lifetime. |

Native review of the original PR #7 head (`c26b7b0`) reported a successful app build. The normal app unit-test
target failed compilation because the new fixtures used implicit property synthesis, interface-declared ivars,
and C-style casts. With those three warning classes demoted for diagnosis, the reviewer reported all 172 app
tests passed, including the 23 new cases. That diagnostic result is not a standard-gate pass. This revision uses
explicit synthesis, implementation-declared ivars, and C++ casts without weakening compiler settings. All three
files are registered in the fork feature inventory, and the inherited-source footprint budget covers the reviewed
integrations.

[Hosted Debug CI on `9365434c1`](https://github.com/e-kotov/das-commander/actions/runs/46999441604/job/143888266158)
then passed the standard native build and all executed unit/local integration suites. `NimbleCommanderUT` passed
3,158 assertions in 180 cases, including the 23 new cases. The six VFS skips and exclusion of Docker integration
cases remain. The job failed later in clang-tidy: 226 warning lines matched the PR #6 baseline, while 41 came from
the new palette sources/tests. This follow-up corrects the new findings without changing warning settings or adding
`NOLINT` comments. It uses explicit integer/enum types, named fixture parameters, a reserved test vector, designated target initialization,
`[[nodiscard]]`, and `string_view::contains`. CI on the updated head must confirm that cleanup.

Local checks: LLVM 23 formatting gate, whitespace/diff checks, project/menu/catalog structural validation and patch
application checks. A separate Linux probe compiled the exact existing `FuzzyScore` constants/helpers/function
without Cocoa stubs: 20,017 subsequence-oracle checks passed in both release and ASan/UBSan builds. LeakSanitizer
was disabled because this environment runs under ptrace. The probe does not test Foundation folding, the new
snapshot/controller or an app build.

The scorer-only stress case that motivated the work limit took about 950 ms for 268 million cells on this host;
about 8 million cells took 33 ms. These are Linux measurements, not macOS latency claims.

**Still required on macOS:** confirm subsequent changes through the standard build/tests, run the sanitizer
configurations, and check real keyboard focus and
toggle behavior, clicks/scrolling/placement, CJK input methods/dead keys/paste, inaccessible/deleted folders,
symlink loops, offline/removable/network volumes, same-looking paths on different hosts, archive restoration,
and changing/closing tabs or windows during a delayed load. Use a separate test account/app copy. Trace candidate
path access and TCC behavior while opening/typing: fake VFS counters cannot prove absence of OS-level icon probes.
Check real loading-queue replay, error beeps, and partial-stream failure; fake panel tests do not execute that queue.

From the repository root, after the normal macOS build prerequisites are installed:

```sh
Scripts/precommit.sh --format-only
xcodebuild -project Source/NimbleCommander/NimbleCommander.xcodeproj \
  -scheme NimbleCommander-Unsigned -configuration Debug \
  -derivedDataPath /tmp/das-go-to-build CODE_SIGNING_ALLOWED=NO build
(cd Scripts && ./run_all_unit_tests.sh Debug)
(cd Scripts && ./run_all_unit_tests.sh ASAN)
(cd Scripts && ./run_all_unit_tests.sh UBSAN)
```

The local workspace is Linux; the hosted native result above applies to its named commit and Debug configuration.
It does not establish an interactive verification or TCC/no-I/O runtime guarantee. The base repository's previously
reported test results do not validate these changes.
