# Continuous integration

[Build and Test](../.github/workflows/build.yml) runs on pull requests and on demand. Pull requests
run the Debug checks with clang-format and clang-tidy. The maintainer can request the full test
matrix, Docker integration tests, and an unsigned DMG artifact when needed.

The macOS workflow builds the locked `memchr` dependency used by ripgrep’s literal matcher and
checks its deployment target. For a local opt-in build, run `3rd_Party/nc-ripgrep/bootstrap.sh`
and set the Xcode build setting `DAS_ENABLE_RIPGREP=1`. The usual C++ matcher handles the other
search modes and builds without the optional library.

## What runs when

| Event | Jobs |
|---|---|
| `pull_request` | gate only: `clang-format` on Linux + Debug unit tests and `clang-tidy` on 1 macOS runner, no packaging |
| `workflow_dispatch` | `clang-format` on Linux + selected `configuration` (`Debug` default, `Release`, `ASAN`, `UBSAN`, or `all`); optionally enable `run_integration_tests` or `build_dmg` |

Trigger a run from the Actions tab (*Build and Test* → *Run workflow*) or with
`gh workflow run build.yml --ref main -f configuration=all -f run_integration_tests=true`.

A newer run on the same branch cancels the stale one (`concurrency`), and every job has a
`timeout-minutes` cap so a stuck build cannot hold a runner indefinitely.

## Jobs

- **clang-format** checks the upstream footprint and registered test wiring with the
  [fork guards](UpstreamSync.md), runs the guard's regression tests, then checks source formatting
  with the pinned LLVM version. It runs on `ubuntu-latest` before `unit-tests`.
- **unit-tests** - `Scripts/run_all_unit_tests.sh <configuration>` builds the `UnitTests` umbrella
  and runs every test binary (`Debug`, `Release`, `ASAN`, `UBSAN`).
  Full runs group the four configurations onto **2** `macos-26` runners (`Debug-Release` and
  `ASAN-UBSAN`, with `max-parallel: 2`) instead of requesting 4 macOS runners simultaneously,
  reducing runner-acquisition timeouts.
  The `Debug` configuration also builds the whole project (`All`) and keeps its compilation
  database so `clang-tidy` can reuse it without rebuilding everything a second time. Because the
  `All` build already produces the integration test binaries, the Debug step also runs them
  (`RUN_LOCAL_INTEGRATION_TESTS=1`) **minus the `[docker]` cases**, so copying, deletion, linking,
  archives and the terminal integration tests run as part of the Debug checks.
  Maintainer PRs can reuse Xcode's compiler cache across runs using the same Xcode build and
  runner architecture. Xcode checks the compilation inputs for each cache lookup. The build still
  links and packages a fresh preview, regenerates the compilation database, and runs all the
  usual tests. Check `hits / cacheable tasks` in the Debug log to see how much compilation was
  reused. The first run on a PR or after an Xcode upgrade starts with a cold cache.
- **clang-tidy** (inside the Debug step) - `Scripts/run_clang_tidy.sh --check --use-db run_all_unit_tests.tmp`,
  reusing the compilation database that the Debug build has just produced.
- **integration-tests** - starts the docker/colima dependencies and runs
  `Scripts/run_all_integration_tests.sh` (all cases, including `[docker]`). Enable
  `run_integration_tests` on a manual run.
- **build-unsigned** - `Scripts/build_unsigned.sh`, producing the `das-commander-unsigned` DMG.
  Enable `build_dmg` on a manual run, then download the DMG from the run's artifacts.

[Signed Release](../.github/workflows/release.yml) handles versioned releases. Follow the
[release checklist](Release.md) when preparing one.

## Running the same checks locally

Install the tools once:

```sh
brew install llvm@23 jq
gem install xcpretty
export PATH="$(brew --prefix)/opt/llvm@23/bin:$PATH"
```

Then:

```sh
# fast pre-commit check on changed Source/ files (clang-format + clang-tidy)
Scripts/precommit.sh
Scripts/precommit.sh --fix           # format changed files in place, then run clang-tidy
Scripts/precommit.sh --format-only   # formatting only

cd Scripts
./run_clang_format.sh --check

# clang-tidy exactly as CI runs it - builds the compilation database on the first run and
# reuses it afterwards, so a re-check after editing sources takes a few minutes
./check_tidy_local.sh

# the same, but only for the files touched by the branch
git diff --name-only origin/main...HEAD -- Source > /tmp/tidy-files.txt
./check_tidy_local.sh --files /tmp/tidy-files.txt

# unit tests, plus a compilation database for clang-tidy
EMIT_COMPILE_DB=1 ./run_all_unit_tests.sh Debug

# clang-tidy, reusing that database instead of rebuilding the project
./run_clang_tidy.sh --check --use-db run_all_unit_tests.tmp

# ... or only the files touched by a branch
git diff --name-only origin/main...HEAD -- Source > /tmp/tidy-files.txt
./run_clang_tidy.sh --check --use-db run_all_unit_tests.tmp --files /tmp/tidy-files.txt
```

Without `--use-db` the script builds the project itself first, which is handy when no database is
lying around yet.

## Test tags

| Tag | Meaning | How it runs |
|---|---|---|
| `[docker]` | needs the FTP/SFTP/WebDAV containers from `Source/VFS/tests/data/docker` | manual `integration-tests` job; excluded (`~[docker]`) from the Debug checks and from `run_all_integration_tests.sh --no-docker` |
| `[.spotlight]` | depends on the host's Spotlight indexer (`Tags_UT`) | hidden - `UtilityUT "[spotlight]"` |
| `[.diskutil]` | mounts and renames a disk image (`NativeFSManager_UT`) | hidden - `UtilityUT "[diskutil]"` |
| `[.ui]` | compiles and launches a GUI application (`ExternalTools_IT`) | hidden - `PanelUT "[ui]"` |
| `[.legacy]` | the old multi-shell `ShellTask` scenario | hidden - `TermIT "[legacy]"` |

Hidden tests (a tag starting with `.`) are skipped unless named explicitly. They replace the former
`[!mayfail]` markers, which let a failing test pass silently while still costing its run time. Don't
add `[!mayfail]` back - fix the test, or hide it behind a descriptive tag and document it here.

Run the integration tests without Docker from the repository root.

```sh
SHELL=/bin/zsh RUN_LOCAL_INTEGRATION_TESTS=1 Scripts/run_all_unit_tests.sh Debug
```

See [Tracking upstream](UpstreamSync.md) for running the guards alongside those tests.

### Archive Contents regressions

- `VFSUT`: **Inspects large XAR metadata without rereading validated bytes** uses the same ordinary
  archive with sequential and seekable files. On seekable input, the header and table of contents
  must be read from the file once; parsing must use the bytes already validated. The 7-Zip and
  standalone compression alias cases are compatibility checks. **Distinguishes archive metadata I/O
  errors from an unexpected EOF** checks a failed rewind and read on the same otherwise valid XAR
  fixture, and verifies that premature EOF is still reported as invalid archive data.
- `ViewerUT`: **Concurrent refresh and mode changes keep real bytes and the latest mode** gates
  the background file open and waits for its main-thread completion. It checks that switching to
  Hex does not discard newly refreshed bytes, a newer refresh still fulfills a pending Hex choice,
  and Archive placeholders never replace the real bytes in Hex. The sequential-transfer cases run
  the real VFS wrapper with the progress window suppressed: Refresh must reuse the pending transfer.
  If the transfer is abandoned or fails, a queued Refresh must update the Archive view without a
  second download of a large archive. A new Hex choice must still succeed after cancellation or failure.

Both suites run in the hosted Debug check.

### Closing a tab during background loading

Run `./NimbleCommanderUT '*tab releases the panel*'` from the directory containing the test binary.
The test holds a background load open while the tab releases the panel, then lets the load call
back into the main queue. Both the async saved-location loader and archive opener use this queue.

The path-editor test `./NimbleCommanderUT '*on a locked tab keeps*'` submits a failed path followed by a valid one.
It checks that the original editor holds the draft and error until the new tab successfully loads.

### Theme snapshot concurrency

From the directory containing the built test binary, run `./NimbleCommanderUT 'ThemesManager Concurrent*'`.
The test waits for every reader to sample both theme snapshots before switching themes.
To replay the CI failure, temporarily delay each reader by 350 ms before its first sample.
The previous test can finish switching with zero reads. The synchronized test waits for the
readers and checks that both snapshot APIs return valid themes.

## Tool versions

`XC_VERSION` and `LLVM_VERSION` live in the workflow's `env` block; the LLVM version is pinned on
purpose, since a newer `clang-format` can reformat untouched files and fail the check. Bump both
in one place when moving to a newer toolchain.

Homebrew downloads are cached between runs, and `brew update` is intentionally not called - it is
slow and it was the flakiest step of the old pipeline.

## The update feed

The non-MAS build checks for updates through Sparkle, which reads `SUFeedURL` from
`NimbleCommander-NonMAS-Info.plist`. It points at `appcast.xml` in the root of the `main` branch
of this repository, so the update check never reaches the upstream project.

The appcast is generated from our GitHub releases by `Scripts/update_appcast.py` and lists the
latest tagged stable release. The enclosure points at the DMG asset of that release, and the
archive is signed with the EdDSA key whose public half is `SUPublicEDKey` in the plist - the
private key lives outside the repository (see [Release.md](Release.md), step 9).

The CI build number is the number of commits: `build_unsigned.sh` stamps the packaged application
with `git rev-list --count HEAD` (which is why the job checks out with `fetch-depth: 0`). That keeps
the CI build numbers monotonic, so Sparkle compares them meaningfully against the appcast items.
