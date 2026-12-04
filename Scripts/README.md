# Helper Scripts
The `Scripts` directory contains a set of useful scripts to be used during development, continuous integration, testing and packaging.

## `build_for_codeql.sh`
Builds tests and the main application without running so that CodeQL can intercept the commands and perform its analysis afterwards.  
`xcodebuild` and `xcpretty` must be available in the environment in order for this script to run.  

## `build_mas_archive.sh`
Builds the inherited Mac App Store target. Das Commander distributes the standalone build.

## `build_nightly.sh`
Packages a locally signed `NimbleCommander-NonMAS` build into a DMG. DMG signing and notarization
use the optional settings in [the release checklist](../Docs/Release.md#step-5-check-the-signing-configuration).
The GitHub nightly workflow uses `build_unsigned.sh` instead.

## `build_release.sh`  
Same a `build_nightly.sh`, but creates a release build. 

## `build_unsigned.sh`
Builds Das Commander with the `NimbleCommander-Unsigned` scheme / `Release` configuration and packages the runnable build into a `.dmg` image.  
`xcodebuild`, `xcpretty` and `create-dmg` must be available in the environment in order for this script to run.  

## `build_unsigned_and_run.sh`
Builds Das Commander with the `NimbleCommander-Unsigned` scheme / `Debug` configuration and runs it afterwards
through `launch_app.sh`.  
`xcodebuild` must be available in the environment in order for this script to run.

## `launch_app.sh <path/to/App.app> [open arguments]`
Starts an app the way the Dock or Finder would, without the calling shell's environment variables.
A bare `open` passes them on to the app and to everything the app opens; for example,
`ELECTRON_RUN_AS_NODE=1` makes VS Code or Positron exit as soon as Das Commander opens them.
Quit a running copy first: `open` only activates an app that is already running.

## `run_all_integration_tests.sh`
Builds and executes all integration tests with the Debug/ASAN configuration.  
`xcodebuild` and `xcpretty` must be available in the environment in order for this script to run.  
`docker` must be available to run the VMs required for NC's virtual file systems.  

## `run_all_unit_tests.sh [Debug|Release|ASAN|UBSAN]`
Builds and runs the unit tests with the specified configuration from the repository root or
`Scripts/`. Set `RUN_LOCAL_INTEGRATION_TESTS=1` to include integration cases that don't need Docker.
Use a supported `SHELL`, such as `/bin/zsh`, when running the terminal integration tests.

To build and test with Ghostty, first run `3rd_Party/libghostty-vt/bootstrap.sh` from the repository root.
It verifies the pinned archive before installing the library into the checkout. Then set
`DAS_ENABLE_GHOSTTY=1` for the test command. Set `DAS_GHOSTTY_DEFAULT_BACKEND=1` to make the test app
select Ghostty by default. The maintainer PR workflow uses both flags and uploads the app built by the
Debug test job, with a SHA-256 checksum and a manifest for the tested commit.

## `run_clang_format.sh`
Executes `clang-format` against all source files in the `Source` directory, re-formatting them in-place if necessary.  
Rules from `Source/.clang-format` are used in the process.  
`clang-format` must be available in order for this script to run.

## `run_clang_tidy.sh`
Executes `clang-tidy` against all source files in the `Source` directory, updating them in-place if necessary.  
`xcodebuild`, `xcpretty` and `jq` must be available in the environment in order for this script to run.  
`clang-tidy` must be installed via Brew and is expected to be located at `/opt/homebrew/opt/llvm/bin/`.  
Rules from `Source/.clang-tidy` are used in the process.  
It's recommended to execute `run_clang_format.sh` afterwards.

## Dependencies installation:
  * Xcode: see the current version in [Building Das Commander](../Docs/Building.md).
  * [xcpretty](https://github.com/xcpretty/xcpretty): `gem install xcpretty`
  * [clang-format](https://clang.llvm.org/docs/ClangFormat.html): `brew install clang-format`
  * [clang-tidy](https://clang.llvm.org/extra/clang-tidy/): `brew install llvm`
  * [jq](https://jqlang.github.io/jq/): `brew install jq`
  * [create-dmg](https://github.com/create-dmg/create-dmg): `brew install create-dmg`
