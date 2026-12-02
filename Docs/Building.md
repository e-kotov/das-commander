# Building Das Commander
Build Das Commander locally on Apple Silicon using Xcode. The project keeps its inherited
`NimbleCommander` target and scheme names.

## Getting the code
```sh
git clone https://github.com/e-kotov/das-commander
cd das-commander
```

## Compiling the Project
Open the project from the repository root with Xcode 27.2.

```sh
open Source/NimbleCommander/NimbleCommander.xcodeproj
```

Select the `NimbleCommander-Unsigned` scheme. Press `Cmd + B` to build or `Cmd + R` to run it.

## Exploring the Source Code
Das Commander has a medium-sized codebase (~150KSloC) written in C++, Objective-C++ and Swift. The project includes the main application and 10 sub-projects:
  * Base: Foundational, general-purpose tools.
  * Config: Configuration management.
  * CUI: Shared UI components.
  * Operations: File operation suite built on the VFS layer.
  * Panel: File panel components.
  * RoutedIO: Admin Mode functionality, including the privileged helper and its client interface.
  * Term: Integrated terminal emulator.
  * Utility: System-specific utilities.
  * VFS: Virtual File Systems, providing a generic interface along with various implementations.
  * VFSIcon: Generates icons and thumbnails for VFS entries.
  * Viewer: Integrated file viewer component.

## Testing
Das Commander employs two testing strategies: unit tests (`_UT` suffix) for individual components, and integration tests (`_IT` suffix) for checking how those components interact. Each type of test is easily identifiable by its unique filename suffix and corresponding build target. For example, `Term` represents the library, `TermUT` the unit tests for this library, and `TermIT` the integration tests.  
For local unit and non-Docker integration tests, see the commands in
[Tracking upstream](UpstreamSync.md). [CI](CI.md) describes the Docker-dependent suites.

## Limitations
While this source code mirrors that of the official Das Commander builds, the public repository does not include sensitive information such as specific accounts, addresses, and keys. Consequently, some features might be restricted or unavailable:
  * Privileged Helper: Requires proper signing to be installed and function correctly - see
    [Admin Mode and the privileged helper](#admin-mode-and-the-privileged-helper).

## Admin Mode and the privileged helper

Admin Mode runs a privileged helper as a launchd daemon registered through `SMAppService` (macOS 13+):

* plist inside the app bundle: `Contents/Library/LaunchDaemons/pro.ekotov.dascommander.PrivilegedIOHelper.plist`
* helper executable inside the app bundle: `Contents/Library/LaunchServices/pro.ekotov.dascommander.PrivilegedIOHelper`

The first time Admin Mode is enabled, the application registers the daemon with `SMAppService` and
prompts you to approve **Das Commander** in *System Settings → General → Login Items &
Extensions*. Once approved, `launchd` starts the helper on demand directly from inside the
application bundle (no copy is placed in `/Library/PrivilegedHelperTools`).

The helper verifies incoming XPC clients against the team-bound code-signing requirement
(`certificate leaf[subject.OU] = "2MC7X68AVT"`) in `Source/RoutedIO/source/PrivilegedIOHelper.cpp`
using both `SecStaticCodeCheckValidity` and `xpc_connection_set_peer_code_signing_requirement`,
along with hardened runtime / library validation. Using `subject.OU` rather than a certificate's
common name keeps the requirement working across both Apple Development and Developer ID
certificates of the same team. If the signing team changes, update `g_SignatureRequirement` in
`Source/RoutedIO/source/PrivilegedIOHelper.cpp`.

To check or reset the registered daemon:

```sh
# is the SMAppService daemon loaded?
launchctl print system/pro.ekotov.dascommander.PrivilegedIOHelper

# did the helper accept or reject a connection?
log show --last 10m --style compact --predicate 'process == "pro.ekotov.dascommander.PrivilegedIOHelper"'

# unregister the SMAppService daemon
sudo "/Applications/Das Commander.app/Contents/MacOS/Das Commander" --uninstall-privileged-helper
```

## Implementation Notes
  * [Syntax Highlighting](SyntaxHighlighting.md)
  * [Creating Image Templates from SF Symbols](ImageTemplatesFromSFSymbols.md)
  * [Unity Builds](https://kazakov.life/2025/12/12/nimble-commander-and-build-times/)
