# Working agreement for this repository

## Ask the maintainer first

The maintainer decides when anything leaves the machine. Get explicit approval for:

- any `git push`, force push, tag or release;
- dispatching, re-running or cancelling GitHub Actions workflows;
- any other change to GitHub state (settings, release assets, the appcast feed).

A previous approval does not extend to later actions.

## Fine to do locally

Reading code and logs, editing sources, building, and running the unit and integration tests. Do not
install a test build over an app that is in use.

Start the app with `Scripts/launch_app.sh <path/to/App.app>`, never with a bare `open`. A bare `open`
passes your shell's variables to Das Commander and on to everything it opens: with
`ELECTRON_RUN_AS_NODE=1`, for example, "Open With" VS Code or Positron starts the editor and it exits
at once. The script starts the app the way the Dock does; quit a running copy first, since `open` only
activates it and it keeps the environment it started with. Running the binary directly (as the
`Scripts/perf` benchmarks do) leaks the same way, so keep such instances to throwaway measurement runs.

## Unattended GUI test builds (macOS TCC)

Launching a local test build of Das Commander on a maintainer's Mac can stall on modal macOS TCC
folder-access prompts if `~/Library/Application Support/Das Commander/State/State.json` restores panel
tabs pointing into protected folders (`~/Desktop`, `~/Documents`, `~/Downloads`, `~/Movies`, etc.) or
if test fixtures symlink into them. Never bypass or modify macOS TCC; instead, keep unattended GUI
runs isolated to `/tmp`:

1. Confirm no live `Das Commander` instance is running, then back up
   `~/Library/Application Support/Das Commander/State/State.json` (and
   `~/Library/Preferences/pro.ekotov.dascommander.plist` if the run changes preferences).
2. Replace `State.json` temporarily with a minimal state pointing both panels at a `/tmp/...`
   directory containing self-contained fixtures (no symlinks into protected user folders).
3. Prefer signing local GUI test builds with the local `Apple Development` identity (the default
   `NimbleCommander-NonMAS` signing) rather than `CODE_SIGNING_ALLOWED=NO`, and launch via
   `Scripts/launch_app.sh <path/to/App.app>`.
4. Quit the test app cleanly, restore the backed-up `State.json` (and plist if backed up), and
   verify the restore with `diff`.

## Source layout

Source directories, targets and schemes keep their upstream `NimbleCommander` names, so changes from
Nimble Commander, Nimble Commander-Fork and Dextra Commander can still be ported cheaply. Only the
product name, the bundle ID (`pro.ekotov.dascommander`) and the privileged helper's label
(`pro.ekotov.dascommander.PrivilegedIOHelper`) are ours.

## Tracking upstream

Port useful `cfanmaoli/main` commits selectively on `fork/` branches (cherry-pick or adapt, crediting
the source commit); do not merge it wholesale, because it removes features Das Commander keeps. Keep
Das Commander feature logic and tests in separate files, with small calls and registrations in
inherited code. Register new fork tests in the feature inventory. Run both guards on every port.
See [Upstream sync](Docs/UpstreamSync.md) for the commands.

## Porting features from other forks

Port one feature per commit or branch. Credit the source fork and commit in the commit message.
Keep the original author's copyright header on files taken over. All UI text is English only.

## Changelog and releases

Record user-visible changes under `## Unreleased` in [What's New](WHATS_NEW.md). Before tagging,
follow the [release checklist](Docs/Release.md#step-6-finalize-the-changelog) to move shipped
entries into the new version and update the README.

## Testing and quality gates

- Every bug fix should include a regression test covering the fixed failure mode. If a test is
  impractical (e.g. pure AppKit drawing or OS-owned dialogs), briefly explain why.
- Prefer condition variables, pipes or bounded polls over fixed `sleep_for` delays in tests.
- Run `Scripts/precommit.sh` (or `Scripts/precommit.sh --format-only` if no compilation database is
  available) before committing C/C++/ObjC++ changes.
