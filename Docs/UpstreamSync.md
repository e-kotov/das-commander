# Tracking upstream

Das Commander watches the `main` branch of `cfanmaoli/nimble-commander`. The `cfanmaoli`
remote is the direct parent. The `upstream` remote points to Michael Kazakov's original
Nimble Commander for reference. Das Commander's `main` tracks `origin/main`.

In a new clone, set up the parent remote once.

```sh
git remote add cfanmaoli https://github.com/cfanmaoli/nimble-commander.git
git remote set-url --push cfanmaoli DISABLED
git config rerere.enabled true
```

Das Commander takes changes from the parent **selectively**: each useful commit is
cherry-picked or adapted onto a `fork/` branch and reviewed as its own pull request. Do not
merge `cfanmaoli/main` wholesale. The parent has removed features Das Commander keeps (the
legacy terminal backend, single-pane mode, the quick Compare Folders action and the
built-in command line), and a merge would delete them. Ports from the other forks (`upstream`,
`dextra`, `yuriipavlov` and others) follow the same route.

Fetch the parent and list what is new. Cherry-picks do not change the ancestry, so
`main..cfanmaoli/main` also lists commits that are already ported. `git cherry` marks
commits whose patch is already on `main` with `-`. An adapted port has a different patch, so
also search the log for the source commit, which ports name in their commit messages.

```sh
git fetch --no-tags cfanmaoli
git cherry -v main cfanmaoli/main
git log --oneline main --grep <source-commit>
```

Port one topic per `fork/` branch, started from the current `main`. Use `git cherry-pick -x`
when a commit applies as it is. When it needs changes, adapt it and credit the source in the
commit message, for example "Adapted from Nimble Commander-Fork (cfanmaoli) commit
`7acffea13`", and explain what differs. Add a regression test, register it in the feature
inventory, and add a WHATS_NEW entry for visible changes. Then run both guards and the unit
tests, and check any changed UI through its normal entry point. Follow the maintainer
approval rules in [AGENTS.md](../AGENTS.md) for publishing.

```sh
git switch -c fork/<topic> main
git cherry-pick -x <commit>
python3 Scripts/fork-footprint.py
python3 Scripts/fork-feature-guard.py --before main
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
common ancestor with `cfanmaoli/main`. A changed binary file counts as one line. Ported parent
commits do not move that ancestor, so their lines count as fork changes too. Record them with
`--write` in a separate "Footprint budget: ..." commit after the port.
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

Both guards are part of the Build and Test workflow before the macOS test jobs. If the
maintainer ever decides on a full merge of `cfanmaoli/main`, do it on a `sync/` branch with
`git merge --no-ff cfanmaoli/main`; pull requests from `sync/` branches also check that the
merge retains fork files and test registrations from the base branch.
