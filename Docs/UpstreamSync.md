# Tracking upstream

Das Commander follows the `main` branch of `cfanmaoli/nimble-commander`. The `cfanmaoli`
remote is the direct parent. The `upstream` remote points to Michael Kazakov's original
Nimble Commander for reference. Das Commander's `main` tracks `origin/main`.

In a new clone, set up the parent remote once.

```sh
git remote add cfanmaoli https://github.com/cfanmaoli/nimble-commander.git
git remote set-url --push cfanmaoli DISABLED
git config rerere.enabled true
```

Fetch and inspect new parent commits before starting a sync.

```sh
git fetch --no-tags cfanmaoli
git log --oneline main..cfanmaoli/main
```

If there are new commits, start a `sync/` branch from Das Commander's current `main` and
merge `cfanmaoli/main` there. A merge keeps the ancestry of both projects. Review the
integration changes and run both guards, the unit tests, and the integration tests affected
by the merge. Check any changed UI through its normal entry point. Follow the
maintainer approval rules in [AGENTS.md](../AGENTS.md) for publishing the sync.

```sh
git switch -c sync/nimble-commander-fork main
before=$(git rev-parse HEAD)
git merge --no-ff cfanmaoli/main
python3 Scripts/fork-footprint.py
python3 Scripts/fork-feature-guard.py --before "$before"
SHELL=/bin/zsh RUN_LOCAL_INTEGRATION_TESTS=1 Scripts/run_all_unit_tests.sh Debug
```

The terminal integration tests use a supported shell from `SHELL`. Setting it for the test
command keeps the checks independent of your login shell.

Use a `fork/` branch for feature work. Keep feature logic and regression tests in files
owned by Das Commander. Keep the existing upstream target and directory names, and use
small calls and registrations to attach features to inherited code. Where a feature depends
on inherited internals, put its integration next to those internals and cover that behavior
with a regression test. The app project groups its extracted file panel and terminal modules
under **Das Commander Features**.

The footprint check counts changed lines per inherited file under `Source/` since the
common ancestor with `cfanmaoli/main`. A changed binary file counts as one line.
Fork-owned additions have no budget cost. The check flags new or larger edits and previously
budgeted changes that disappeared. Inspect the feature wiring, especially after upstream deletes
or moves a file.
Run with `--report` to see the individual counts. After reviewing an intentional difference
and verifying the feature, use `--write` to update the budget and review its diff with the code.

The [feature inventory](../Scripts/fork-features.json) maps Das Commander features to existing
regression tests and records manual checks for macOS interactions. The feature guard checks that
every registered test is wired into an Xcode test target's Sources phase, either directly or
through a combined test source. It also flags fork-owned tests with no feature. With `--before` it catches
fork-owned source files and previous test registrations that disappear from the merge.
Review changes to the registered tests and run the relevant manual checks in the inventory.

Both guards are part of the Build and Test workflow before the macOS test jobs. Pull requests
from `sync/` branches also check that the merge retains fork files and test registrations from
the base branch. The local merge commands work before opening a pull request.
