# Das Commander

Das Commander is a free dual-pane file manager for Apple Silicon Macs running macOS 13 or later.

## Key features

- **Navigate and search.** Work in two panels with saved tabs, favorites, and keyboard shortcuts.
  Browse large local folders as they load, flatten a folder tree, filter with regex, or search
  recursively by filename, content, and size. [File panels](Docs/Help.md#file-panels) ·
  [Find Files](Docs/Help.md#searching-for-files)
- **Compare and manage files.** Use `Shift + F2` to select differences between the panels,
  batch rename with a preview, calculate folder sizes with `Space`, and restore items from
  Trash. [Folder comparison](Docs/Help.md#comparing-folders) · [File operations](Docs/Help.md#operations)
- **Work inside archives.** Browse archives like folders, save edits back into local ZIP, 7z,
  and tar files, or opt into experimental editing of supported archive contents. Choose the
  compression format and level or install the optional RAR reader. [Archive editing](Docs/Help.md#saving-changes-into-archives) ·
  [RAR support](Docs/RarSupport.md)
- **Connect to servers.** Browse FTP, SFTP, and WebDAV, or mount SMB, AFP, and NFS shares.
  The Network Share dialog accepts a custom port as `host:port`. [Remote connections](Docs/Help.md#virtual-file-systems)
- **Keep tools close to your files.** Open a terminal in the opposite panel, below the panels,
  or full-window. Preview with Quick Look, inspect text, hex and CSV tables in the viewer, or use your own
  editors and commands. [Terminal](Docs/Help.md#integrated-terminal) · [Viewer](Docs/Help.md#viewer)
- **Customize the workspace.** Set your own hotkeys and panel layouts, choose a theme, import a
  language pack, or bring settings over from the original Nimble Commander. The app keeps its
  settings, updates, and signed Admin Mode helper under its own identity.
  [Settings and language packs](Docs/Help.md#language--importing-settings)

## New in 2.11.0

See [What's New](WHATS_NEW.md#version-2110) for the full list of changes.

- **[S3 Storage](Docs/S3.md)**: browse Amazon S3 and compatible buckets in a panel, preview
  objects, and copy files between a bucket and your other locations.
- **[Open in Terminal](Docs/Help.md#integrated-terminal)** opens a folder in Terminal or another
  terminal application you choose.
- **[Sidebar folder tree and locked tabs](Docs/Help.md#navigation-sidebar-and-volumes)**: browse
  folders under Home or Computer from the sidebar, and keep a folder in its tab across restarts.
- **[Faster previews on a busy Mac](WHATS_NEW.md#version-2110)**: the Viewer in the opposite panel
  no longer waits behind other apps that are working hard.

## New in 2.10.0

See [What's New](WHATS_NEW.md#version-2100) for the full list of changes.

- **[File-operation Undo and Redo](Docs/Help.md#undo-and-redo)** for supported local copies,
  moves, renames, Trash operations, and new folders. See what can be reversed in **Undo History**.
- **[Navigation sidebar and workspaces](Docs/Help.md#navigation-sidebar-and-volumes)** put
  favorites and frequent locations within reach and let you reopen both panels’ saved tabs.
  The volumes bar and scrollable tabs make it easier to reach mounted drives and open locations.
- **[File Collector](Docs/Help.md#file-collector)** saves references to files from different
  locations in named collections for later use.
- **[Archive and Hex Viewer improvements](Docs/Help.md#viewer)** add a searchable archive tree,
  byte coloring, a data inspector, and additional formats for copying hex selections.
- **[Editable panel path bar](Docs/Help.md#header-path-bar)** accepts typed or pasted paths,
  including paths relative to the current folder.

## New in 2.9.0

See [What's New](WHATS_NEW.md#version-290) for the full list of changes.

- **[Synchronize Folders](WHATS_NEW.md#version-290)**: copy the differences between two folders
  one way or both ways (newer file wins), with a planned action per item and a confirmation
  before copying. It never deletes anything.
- **[System Integration](WHATS_NEW.md#version-290)**: open folders from other apps in Das
  Commander and handle their "Show in Finder", with an exact undo when you turn either off.
- **[Retuned themes](WHATS_NEW.md#version-290)**: stronger contrast in every bundled theme, three
  new themes (GitHub Light, Rosé Pine, Rosé Pine Dawn), **Revert All Themes**, and a title bar
  that follows the theme.
- **[Full colour in the terminal](WHATS_NEW.md#version-290)**: the Ghostty backend advertises
  24-bit colour to terminal programs.

## New in 2.8.1

See [What's New](WHATS_NEW.md#version-281) for the full list of changes.

- **[Large selections stay responsive](WHATS_NEW.md#version-281)**: selecting tens of thousands of
  items no longer freezes drag-and-drop, context menus, Open With, or copying names and paths;
  bulk Open and Duplicate ask before acting on very large selections.
- **[Steadier live refreshes](WHATS_NEW.md#version-281)**: the list keeps its scroll position under
  the header during refreshes, changes that arrive during a reload are no longer dropped, and
  pausing or resuming operations no longer races.

## New in 2.8.0

See [What's New](WHATS_NEW.md#version-280) for the full list of changes.

- **[Open folders in Das Commander](Docs/Help.md#language--importing-settings)**: a new switch in
  **Settings → General → System Integration** registers Das Commander as macOS's default folder
  handler (`public.folder`) for other apps and restores the previous handler when turned off.
- **[Folder previews in the opposite-panel Viewer](Docs/Help.md#viewer)**: focusing a local folder
  while the Viewer is open in the opposite panel shows its permissions, item counts, contents
  preview, and recursive size calculation.
- **[Shift-drag subfolder shield & Keep Both for folders](Docs/Help.md#move)**: hold **Shift** while
  dragging into a panel to shield subfolder rows and drop directly into the panel's current folder;
  choose **Keep Both** when moving or renaming a folder onto an existing folder to pick a free name.
- **[Second concurrency & stability hardening wave](WHATS_NEW.md#version-280)**: fixes operation
  pool shutdown deadlocks, Admin Mode XPC reconnection/TOCTOU races (helper protocol 6),
  `NativeHost`/`Columnar` deadlocks, Viewer/Quick Look off-main races, incremental listing
  invariants, and parallel search accuracy.

## New in 2.7.0

See [What's New](WHATS_NEW.md#version-270) for the full list of changes.

- **[Explicit script execution](Docs/Help.md#opening-items)**: `Return` and double-click open
  executable files with their default app; run scripts in the built-in terminal via
  **File → Execute in Terminal** (with quarantine confirmation and non-empty prompt protection).
- **[Safer file operations and Admin Mode](Docs/Help.md#admin-mode)**: staged atomic overwrites
  (including folder-over-file replacements), synced cross-volume moves, cycle-safe batch renames,
  no-follow permission/owner changes, and helper-verified Admin Mode authorization.
- **[Faster panels, cleaner ejects, and terminal fixes](Docs/Help.md#integrated-terminal)**:
  parallel folder sizing, off-main-thread file watching, stateless Viewer reads, clean volume
  unmount release across Viewer/Table/Quick Look, preserved panel split ratios, Ghostty/Legacy
  terminal fixes, and fixed `..` navigation inside symlinked folders such as `/tmp`.

## New in 2.6.0

See [What's New](WHATS_NEW.md#version-260) for the full list of changes.

- **[Modern macOS Settings](Docs/Help.md#language--importing-settings)**: full-width, responsive
  grouped-card layout across all Settings panes, with native toggle switches, improved search
  highlighting, and an explicit **Ghostty / Legacy** terminal backend picker (Ghostty by default).
- **[CSV and TSV Table mode](Docs/Help.md#viewer)**: `.csv`, `.tsv`, and `.tab` files open
  directly as a fast, sortable, filterable table in the Viewer with incremental background loading.
- **[Unified Viewer & Quick Look naming, shortcuts, and Hotkey scopes](Docs/Help.md#hotkeys)**:
  **Space** opens and closes the built-in Viewer by default, mode switches move to
  `Opt + Cmd + 1/2/3/4`, Quick Look caching is integrated into **Settings → Viewer**, and
  **Settings → Hotkeys** displays action scopes with conflict confirmation.
- **[Spotlight folder search](Docs/Help.md#command-palette)**: fixed **Indexed Folders** query
  scope and multi-word matching in the command palette.

## New in 2.5.0

See [What's New](WHATS_NEW.md#version-250) for the full list of changes.

- **[A faster Viewer and Quick Look caching](Docs/Help.md#viewer)**: the Viewer in the
  opposite panel opens files at once, keeps slow previews such as EPUB and Office files ready, and
  opens each kind of file in its own mode.
- **[Columns view](Docs/Help.md#view-modes)**: a Finder-like column view, available as a layout
  type in any of the ten View Mode slots (`Ctrl + 6` by default).
- **[Expandable folders](Docs/Help.md#expandable-folders)**: open folders in place in List layouts.
- **Settings in groups**: the sidebar groups its pages, and the Panels tabs are now separate pages.

## New in 2.4.0

See [What's New](WHATS_NEW.md#version-240) for the full list of changes.

- **[Settings with search](Docs/Help.md#language--importing-settings)**: a sidebar and a search
  field like macOS System Settings. Type to find any option and jump to it.
- **[Reveal from Finder in a new tab](Docs/Help.md#tabs)**: Finder's Services, files dropped on
  the Dock icon and `open -a` open a new tab instead of replacing the current one.

## New in 2.3.2

See [What's New](WHATS_NEW.md#version-232) for the full list of changes.

- **[Safer command palette](Docs/Help.md#command-palette)**: while the palette is open, app
  shortcuts such as `Cmd + Backspace` or `F8` no longer act on the files behind it.
  `Shift + Cmd + Down` and `Shift + Cmd + Up` jump to the end or start of a section.

## New in 2.3.1

See [What's New](WHATS_NEW.md#version-231) for the full list of changes.

- **[Palette keyboard navigation](Docs/Help.md#command-palette)**: `Cmd + Down` and `Cmd + Up`
  jump between sections, `Cmd + Left` and `Cmd + Right` switch between the selection and the
  panel folder. The palette shows these shortcuts, and you can change them in Settings → Hotkeys.

## New in 2.3.0

See [What's New](WHATS_NEW.md#version-230) for the full list of changes.

- **[Unified palette](Docs/Help.md#command-palette)** searches commands, apps, and folders.
  Spotlight finds indexed folders you have never opened. Enter a path to browse directly.
- **[Panel Folder](Docs/Help.md#open-with-in-the-command-palette)** lets you open the folder
  shown in the active panel in Finder or another app, or copy its path. Switch targets with
  `Ctrl + Cmd + P`.
- **[Integrated terminal](Docs/Help.md#integrated-terminal)** uses Ghostty by default.
  Type `exit` in the full-window shell to return to the file panels.

## New in 2.2.0

See [What's New](WHATS_NEW.md#version-220) for the full list of changes.

- **[Command palette](Docs/Help.md#command-palette)** brought commands, favorite and recent
  folders, and apps for the selected item into one search. **Best Match** remembers choices
  for repeated searches. **Open With** and **Reveal in Finder** work on the local parent
  folder from the `..` row.
- **[Clickable breadcrumbs](Docs/Help.md#header-path-bar)**: jump to a parent folder from a
  panel's path bar or open one of its subfolders.
- **[Detailed folder comparison](Docs/Help.md#comparing-folders-in-detail)** (`Shift + Alt + F2`):
  compare two folder trees recursively, optionally check file contents, and review differences
  before copying them in either direction. `Shift + F2` still runs the quick comparison.
- **[OpenSSH SFTP](Docs/Help.md#sftp-connections)**: connect with the macOS OpenSSH client using
  SSH config aliases, jump hosts, the SSH agent, and known hosts. Saved connections reopen with
  OpenSSH by default, with a legacy SSH option per connection.
- **[Panel command line](Docs/Help.md#command-line)** (`Ctrl + Cmd + L`): type a path to navigate,
  or use `!` to run a command in the active panel's folder when the terminal is ready. The
  [integrated terminal](Docs/Help.md#integrated-terminal) reports startup errors and explains
  how to select a supported shell.

## Where it comes from

- **[Nimble Commander](https://github.com/mikekazakov/nimble-commander)** by Michael Kazakov provides
  the original dual-pane app, including the file operations, viewer, and terminal.
- **[Nimble Commander-Fork](https://github.com/cfanmaoli/nimble-commander)** is our direct parent.
  Das Commander starts from that fork's 2.0.2 release and archive editing work at `f6dd368`. It
  inherits streaming folder listings, faster searches, Flat View, Trash, themes, language packs,
  compression settings, optional RAR support, and the modern Admin Mode helper.
- **[Dextra Commander](https://github.com/ai-informatics/dextra-commander)** by Alexey Irkhin
  contributed six ports from 2.2.0: the opposite-panel terminal, quick folder comparison, folder
  size on `Space`, Open With picker, custom-port network shares, and saving edited archive files.
- **[Yurii Pavlov's fork](https://github.com/yuriipavlov/nimble-commander)** contributed the
  clickable panel breadcrumbs.
- **[CSV Quick Look](https://github.com/adamorad/csv-quick-look)** by Adam Morad (MIT licence),
  through [our fork](https://github.com/e-kotov/csv-quick-look), provides the CSV engine and table
  page of the Viewer's Table mode.

Das Commander integrates these features and adds the unified palette, Finder reveal, detailed
comparison, system OpenSSH SFTP, panel command line, and its own app identity.

## Installing

Download the DMG from the [Releases page](https://github.com/e-kotov/das-commander/releases), or install
it with Homebrew:

```sh
brew install --cask e-kotov/tap/das-commander
```

Releases are built for Apple Silicon and macOS 13 or newer. The app updates itself (`Check for
Updates...`); the Homebrew cask is marked as self-updating, so `brew upgrade` leaves it alone unless run
with `--greedy`.

The app is **signed with an Apple Development certificate, but not notarized by Apple**. The
signature is what Admin Mode requires, and it keeps the app's identity stable across updates. Without
notarization, macOS blocks the app the first time you open it. To allow it, either:

- open *System Settings → Privacy & Security* and click **Open Anyway** next to the message about
  Das Commander; or
- verify the release's published SHA-256, then remove the quarantine flag in Terminal:
  `xattr -dr com.apple.quarantine "/Applications/Das Commander.app"`.

Builds you make yourself from source are unsigned, and Admin Mode does not work in them.

## Building from source

See [Docs/Building.md](Docs/Building.md). The bundled libraries are precompiled; the app links
their arm64 slices. Run `3rd_Party/bootstrap.sh` to rebuild them from their sources.

## Documentation

The user guide is [Docs/Help.md](Docs/Help.md). The changes in each version are in
[WHATS_NEW.md](WHATS_NEW.md). The maintainer guide covers
[tracking Nimble Commander-Fork](Docs/UpstreamSync.md).

## License

Das Commander is distributed under the GNU General Public License version 3.

- Copyright (C) 2013-2026 Michael Kazakov.
- Copyright (C) 2026 the Nimble Commander-Fork contributors, for their changes.
- Copyright (C) 2026 Alexey Irkhin, for the changes ported from Dextra Commander.
- Copyright (C) 2026 the Das Commander contributors, for their changes.

The optional RAR support component (`ncrar-helper.app`) is a separate program. Its own code is
MIT-licensed, and the UnRAR sources it bundles are distributed under the UnRAR license by RARLAB.
It is not part of this application and is not covered by the GPLv3.
