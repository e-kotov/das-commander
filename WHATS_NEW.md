# What's New in Das Commander

## Version 2.11.0

- **Open in Terminal.** Open a folder in a separate terminal application from the File menu, the context menu, the path bar, the Command Palette or the File Collector. Terminal is the default. Settings → Terminal lists other installed terminals it recognizes, such as iTerm2, Ghostty, Warp, WezTerm and kitty, and can use any other application you choose. Adapted from [Nimble Commander-Fork](https://github.com/cfanmaoli/nimble-commander/commit/273895cba).
- Fixed a folder showing the previous contents after another folder took over its name, outdated thumbnails for symbolic links whose target was edited, an exception on Escape in the panel header, and an extra timer when the log window was shown again. Adapted from Nimble Commander-Fork (`cfanmaoli`, `e10cb0e0b`, `615615b36`).
- **Faster previews on a busy Mac.** The Viewer in the opposite panel now loads files at normal priority. Before, other apps working hard could hold up even a small text file for many seconds. Turn on Settings → Viewer → Load previews at low priority to get the old behaviour back.
- **Sidebar folder tree.** Expand folders under Home or Computer and double-click to navigate the focused panel. The sidebar remembers expanded folders.
- **Lock Tab Location.** Keep a folder in its tab across restarts. Navigating away from a locked location opens another tab on the same side. Use Refresh to retry a locked folder that was unavailable when the tab opened.
- **File Collector keys.** Press Return to open a reference, Space for Quick Look, or Shift+Return to reveal it in the opposite panel. Supported archives open as browsable folders. An alert appears if an archive could not be opened.
- **S3 Storage.** Browse Amazon S3 and compatible buckets, preview objects, and copy files between a bucket and other panels. Transfers check the source version as they read, and moves check it again before deleting it. If an overwrite backup remains after a cleanup failure, the error shows its location and offers Retry. See [S3 connections](Docs/S3.md).
- Drop ordinary files and file promises together into local folders. For a remote folder, drop locally first and then transfer the files. Drops into read-only volumes are refused.
- Rename and reorder saved workspaces from the navigation sidebar.

## Version 2.10.0

- **Hex Viewer rendering.** Batch byte glyphs for supported monospace fonts and prefetch native file windows in either scroll direction.

- **File-operation Undo/Redo.** Use Edit → Undo History to see local file operations that can be reversed, including regular-file copies to local destinations, moves within one volume, batch renames, Move to Trash and new folders. Undo and Redo stop when a destination is occupied. Copy Undo requires recoverable Trash and a verified creation identity. Renames that need Admin Mode are excluded from history. New Folder leaves history unchanged when a parent’s access rules require direct creation.

- Find Files can use ripgrep’s literal matcher for case-sensitive content searches on local files in builds with the matcher enabled.

- **Navigation sidebar and workspaces.** Show Favorites, Frequent Locations, and Workspaces from View. Reorder the sections and save both panels’ tabs as a named workspace that opens in a new window.

- **File Collector.** Save references to local and mounted files in named tabs in the opposite panel. Add the current selection with Shift+Cmd+K or drop files into the shelf. Reveal the shelf with Shift+Cmd+B.

- **Volumes bar.** Use View → Show Volumes Bar for one-click access to mounted volumes above each file panel.

- **Scrollable panel tabs.** Scroll a crowded tab bar or open **All Tabs** to jump to any tab. Duplicate tab names include the parent path in the menu.

- Restored Eject for mounted network shares that macOS reports without a local disk device.

- **Reveal in Finder** goes directly to Finder even when Das Commander handles reveal requests from other apps.

- **Archive Contents View.** Added a built-in read-only **Archive** mode (`Opt+Cmd+5`) to the Internal Viewer for inspecting archive hierarchies (`.zip`, `.tar`, `.tar.gz`/`.tgz`, `.7z`, `.rar`, `.xz`, `.bz2`, `.zst`, `.gz`, `.iso`, `.jar`, `.cab`, and other libarchive formats) without extracting them. Shows a header with format and encryption badges, entry counts, and compression savings (omitted when a listing is truncated); an expandable outline tree with responsive columns, context-menu copy/expand/collapse actions, and live `Cmd+F` filtering; deferred scan cards for large streaming (>50 MB) or remote (>16 MB) archives; and clear state cards with **View as Hex** (for encrypted headers, empty, or truncated listings) and **View as Hex** / **Quick Look** fallbacks (for invalid or unreadable archives). Office ZIP containers (`.docx`, `.xlsx`, `.pptx`, `.epub`, `.pages`) stay in Quick Look Preview, and CSV/TSV files stay in Table mode. Adapted from [Nimble Commander-Fork](https://github.com/cfanmaoli/nimble-commander/commit/572849eead67872d6733d7f5045ac01a75547af3).
- **Modernized Hex Viewer.** Added semantic byte coloring (null, control, printable ASCII, and high bytes) with middle-dot placeholders for non-printable bytes, a pinned column ruler with active-column highlighting, dual-pane hover cross-highlighting, double-click byte/word selection, adaptive bytes-per-row layout with a footer selector (**Auto**, **8 B**, **16 B**, **32 B**), horizontal scrolling, context-menu copy formats (**Hex**, **Compact Hex**, **Text**, **C Byte Array**, **Copy Offset**), and a collapsible **Data Inspector** with a Little-Endian / Big-Endian toggle. To avoid copying incomplete data, selection copy is unavailable when part of the selection is outside the loaded file window; the clicked byte can still be copied from the context menu. Resizing keeps the top byte in view or stays at End if it was reached by scrolling. Dragging above or below either pane selects to the visible row boundary. Adapted from [Nimble Commander-Fork](https://github.com/cfanmaoli/nimble-commander/commit/9c9db1a5205825b29b3039b642d19c3624e0266a).
- Fixed Option+Left and Option+Right word movement in both the Legacy and Ghostty terminal backends. Adapted from [szarvas/nimble-commander](https://github.com/szarvas/nimble-commander/commit/8a2b1bd42).
- Improved the overlapped terminal: keep focus after a long task started inside it, focus on clicks in the empty area, and avoid sending `cd` before the shell's first prompt while still syncing with the active panel once ready. Adapted from szarvas/nimble-commander.
- Fixed shell termination hanging on shells that ignore `SIGTERM`, and hardened terminal PTY writes, cleanup, and detached process spawning (`posix_spawn`). Adapted from Nimble Commander-Fork (`cfanmaoli`).
- Hardened FTP and WebDAV caching, buffers, and connection pooling (fixes root cache clobber on FTP directory rename, WebDAV move rehash crash, and unbounded abort waits). Adapted from Nimble Commander-Fork (`cfanmaoli`).
- Hardened startup, theming, file-system event monitoring, icon teardown, progress sheets, external tool launching, and directory metadata parsing for fewer stalls and races. Adapted from Nimble Commander-Fork (`cfanmaoli`).
- Updated secondary menu items before dispatching shortcuts so stale disabled states do not silently drop actions. Adapted from [dajkim76/nimble-commander-ex](https://github.com/dajkim76/nimble-commander-ex/commit/aba4bad9d).

- **Editable path bar.** Click empty space next to the breadcrumbs in a panel header to edit the path inline with `~` and relative path expansion, validation, an inline **Cancel** button, **Enter** to navigate, and **Escape** or focus loss to cancel back to breadcrumbs. Breadcrumb clicks, full-path selection, and context menus remain unchanged. Inspired by [nimble-commander-ex](https://github.com/dajkim76/nimble-commander-ex/commit/79c824f93f63d39cd081a5a8f07b7bafbf29d5f0).

- **Opt-in launch `.app` on Enter and Show Package Contents.** Added **Settings → General → Applications → Open .app bundles on Enter** (off by default to preserve entering bundles as folders) and a **Show Package Contents** context menu item for single native `.app` bundles. Adapted from [nimble-commander-ex](https://github.com/dajkim76/nimble-commander-ex/commit/f6245db91cda5d2aef443bb7e851495b97f14d4b).

- **Copy Name and always-visible Copy Path.** Added **Copy Name** (`Copy N Names` for multiple items) to the file panel context menu and made **Copy Path** (`Copy N Paths`) always visible without holding Option. Adapted from [simplecommander](https://github.com/bombadiltom/simplecommander/commit/e02967de8ad9bbc8f9c695162e72d82f7a082f71).

- Fixed empty placeholder files pasted or dropped by remote desktop clients. Wait for the source app to provide their contents before copying. If preparation fails, retry it or stop before copying or moving any files. Unreadable or vanished nested entries inside copied or dropped folders are skipped instead of blocking the operation. Adapted from [Nimble Commander-Fork](https://github.com/cfanmaoli/nimble-commander/commit/765a14340fa6af8a101a9a97d2982027e1382260).

- Fixed duplicate temporary file storage instances in app startup and broke an alert sheet retain cycle. Adapted from Nimble Commander-Fork (`cfanmaoli`, `0abe5de68`).
- Fixed the default Move to Trash shortcut typo, normalized legacy persisted Backspace bindings to Delete, tightened Control-only shortcut matching in sheets, fixed reverse shortcut lookup after reverting to defaults, updated toolbar GoTo tooltips live when shortcuts change, and aligned Escape key glyphs. Adapted from Nimble Commander-Fork (`cfanmaoli`, `79e78a933`, `bcf55b474`).
- Hardened the syntax highlighter XPC service with complete bundle metadata, whole-bundle code signing, removal of `get-task-allow`, and a 5-second synchronous request timeout. Adapted from Nimble Commander-Fork (`cfanmaoli`, `79bc7035d`, `f2f1ebdee`, `aa6bec1f7`, `c44238a66`).
- Fixed external drag-and-drop to publish 1-to-1 file URL pasteboard items so receiving apps see every dragged file (keeping the 2,000 external drag and 10 preview caps). Adapted from Nimble Commander-Fork (`cfanmaoli`, `e8a426e4f`).
- Fixed a missing early return in file mask normalization for long ASCII names and guarded UTI, whitelist, and extension icon lookups against non-UTF-8 inputs with bounded caches. Adapted from Nimble Commander-Fork (`cfanmaoli`, `79bc7035d`, `857bd43cc`, `2998dd1fe`).
- Let focused views handle key equivalents before secondary menu shortcuts, kept dynamically hidden actions such as Close Window in Hotkeys settings, made Settings navigation follow live shortcut overrides, added IME composition guards in Settings/Find/Viewer search fields, made Esc clear non-empty Find fields before closing, disabled Find/Go To in Viewer Quick Look mode, and made Esc dismiss the Viewer search bar before closing the Viewer. Adapted from Nimble Commander-Fork (`cfanmaoli`, `79e78a933`, `a602ef3d0`, `df3a7f28a`).

- Fixed lost configuration changes during background saves, and synchronized configuration callbacks. Adapted from Nimble Commander-Fork.

- Archive editing: keep the archive view and reader cache consistent after a completed edit, including
  late cancellation. Adapted from Nimble Commander-Fork.

- Fixed word-boundary checks, Unicode offsets, and repeated file content searches across read-window boundaries. Adapted from [Nimble Commander-Fork by cfanmaoli](https://github.com/cfanmaoli/nimble-commander/commit/9859d3fdfaf7b3a6b6904f8a05b4853ad3babd95) and its [follow-up audit fixes](https://github.com/cfanmaoli/nimble-commander/commit/2998dd1feeccfee3c2dd901121370a8ddd079f99).
- Floating Quick Look and Gallery release the displayed preview when its volume is ejected, even while a different file is loading. Adapted from [Nimble Commander-Fork by cfanmaoli](https://github.com/cfanmaoli/nimble-commander/commit/0abe5de689ad1ca2a42d6376fd2e8fbd6afa3d16).

- Improved syntax highlighter reliability by rejecting incomplete replies and cancelling invalid connections during cleanup. Adapted from [Nimble Commander-Fork by cfanmaoli](https://github.com/cfanmaoli/nimble-commander/commit/0abe5de689ad1ca2a42d6376fd2e8fbd6afa3d16).

- Fixed Batch Rename regular expression capture groups when replacing only the first match. Adapted from [Nimble Commander-Fork by cfanmaoli](https://github.com/cfanmaoli/nimble-commander/commit/2998dd1feeccfee3c2dd901121370a8ddd079f99).

- The built-in terminal now displays buffered output before reporting that the shell exited. Adapted from Nimble Commander-Fork.
- Fixed Show in Finder from sandboxed apps when Das Commander is selected as the macOS file viewer. Opening a macOS package (such as an .app bundle) from another app now reveals it in its parent folder instead of entering it. Adapted from [Nimble Commander-Fork by cfanmaoli](https://github.com/cfanmaoli/nimble-commander/commit/1436e87b159593aa31ed55daf4411dcb0cfc0f3b).

- Fixed dialog handling for Batch Rename, compression, path autocomplete, Connect to Server, and
  Volume Information. Adapted from Nimble Commander-Fork.
- System Integration keeps the previous app and can retry if macOS does not confirm a change.

## Version 2.9.0

- **Synchronize Folders.** `Edit > Synchronize Folders…` opens the detailed folder comparison as a
  synchronization window: copy the differences from left to right, from right to left, or both ways
  with the newer file winning. It can ignore dates and leave out subfolders, shows the planned action
  for every item, and asks for confirmation with counts before copying. One way, a file that is newer
  on the target is replaced only after asking. It copies through the same checks and queue as Compare
  Folders in Detail and never deletes anything. Adapted from Nimble Commander-Fork (`cfanmaoli`).
- **Full colour in terminal programs.** With the Ghostty terminal backend (the default in release
  builds), the terminal now sets `COLORTERM=truecolor`, so tools such as `bat`, `delta`, and Vim use
  24-bit colour instead of the 256-colour palette. The Legacy backend, which shows 256 colours, does
  not advertise it. Adapted from Nimble Commander-Fork (`cfanmaoli`).
- **Show in Finder from other apps, and an exact undo for folder handling.** **Settings → General →
  System Integration** has a new **Handle “Show in Finder” from other apps** switch. It sets the
  macOS file viewer (`NSFileViewer`) to Das Commander, so other apps reveal files here. **Open
  folders in Das Commander** now writes the Launch Services folder handler directly instead of
  asking `NSWorkspace`, which current macOS rejects for folders, so the 2.8 switch rarely took
  effect. Turning either switch off puts back exactly what was set before (best effort for a
  switch turned on in 2.8), or removes the setting if there was none, and leaves it alone if
  another app has taken over since. Both switches are off by default, show the current macOS
  setting, and are no longer re-applied at every launch. macOS may apply the folder change only
  after you log out. Adapted from Nimble Commander-Fork (`cfanmaoli`).
- **Admin Mode badge always visible.** The red **ADMIN** label on the Dock icon is now drawn into
  the icon itself. The standard Dock badge can be hidden when an app is not allowed to show
  notification badges, so the warning could be missing while Admin Mode was on. Adapted from
  Nimble Commander-Fork (`cfanmaoli`).
- **Title bar follows the theme.** The main window's title bar and toolbar area now show the
  current theme's background: the file panels colour, the Viewer colour while a file is open in the
  same window, and the terminal colour for the full-window terminal and external terminal editors.
  Adapted from Nimble Commander-Fork (`cfanmaoli`).
- **Retuned themes and three new ones.** All bundled themes have new colours with stronger contrast
  for text, selections and the header breadcrumbs, and Classic now uses the dark window appearance.
  New: GitHub Light, Rosé Pine and Rosé Pine Dawn. If you have changed, added or imported a
  theme, Das Commander keeps your saved copies of the bundled themes, so they keep their old colours
  until you revert them in Settings → Themes. Adapted from Nimble Commander-Fork (`cfanmaoli`).
- **Revert All Themes.** A new button in Settings → Themes (also in the pane's gear menu) resets
  every changed bundled theme to the current defaults in one step. It first lists the themes it
  will reset and asks for confirmation; custom themes are kept. Adapted from Nimble Commander-Fork
  (`cfanmaoli`).

## Version 2.8.1

- **Large selection responsiveness and safety caps.** Selecting tens of thousands of items no longer
  freezes the UI on drag-and-drop, context menus, or clipboard/bulk actions: drag visuals cap at 10
  individual previews with a count-badged proxy (external drag URLs cap at 2,000 while in-app
  transfers remain unlimited), Open With looks up apps for archive and remote items once per file
  type above 32 items (local files are still checked one by one, as macOS reports apps per file), macOS
  Services submenus are scoped to single-item selections, Finder tag aggregation uses linear-time
  lookups, Share and Reveal in Finder cap at 200 items, Copy Names/Paths builds strings in linear
  time, and bulk Open / Duplicate actions ask for confirmation above safe thresholds. Ported from
  Nimble Commander-Fork (`cfanmaoli`).
- **Scroll anchoring, coalesced live refreshes, and pause/resume reliability.** Fixed the list view
  scroll anchor accounting for the floating table header (so `..` no longer slides under the header
  during live refreshes) and Brief view horizontal scroll restoration; coalesced live filesystem
  refreshes that arrive while a reload is already running instead of dropping them (and ensured
  stopped/partial drag-and-drop operations still refresh panels); and replaced a shared mutex in
  `Operations::Job::BlockIfPaused` with a per-job lock to eliminate pause/resume wakeup races.
  Ported from Nimble Commander-Fork (`cfanmaoli`).

## Version 2.8.0

- **Open folders in Das Commander (`public.folder` handler).** A new **Settings → General →
  System Integration → Open folders in Das Commander** switch registers Das Commander as macOS's
  default handler for folder-opening requests from other apps (using `NSWorkspace`'s content-type
  API) and restores the previous handler (typically Finder) when turned off. Adapted from
  Nimble Commander-wl (`lidwt721`).
- **Folder previews in the opposite-panel Viewer.** When the Viewer is open in the opposite panel,
  focusing a local folder now shows its permissions, item counts, contents preview, and recursive
  size calculation while keeping `Space` size calculation when the Viewer is closed. Adapted from
  Nimble Commander-Fork (`cfanmaoli`).
- **Shift-drag subfolder shield mode.** Holding **Shift** while dragging items into a panel
  (including from Finder) shields all subfolder and `..` rows with a clear overlay banner so drops
  always land in the panel's current folder across List, Brief, and Gallery views. Adapted from
  Nimble Commander-Fork (`cfanmaoli`).
- **Keep Both for folder move/rename conflicts.** Choosing **Keep Both** when moving or renaming a
  folder onto an existing folder now selects a free sibling name and atomically moves it instead of
  stopping. Adapted from Nimble Commander-Fork (`cfanmaoli`).
- **Stability and concurrency hardening (second wave from Nimble Commander-Fork).** Fixes shutdown
  deadlocks in operation pools, XPC reconnection ABA races and TOCTOU-free file creation in Admin
  Mode (helper protocol bumped to 6), `NativeHost`/`Columnar` deadlocks and buffer bounds, Viewer
  and Quick Look off-main lifecycle races (including active-path cache pinning), incremental
  listing visibility/selection invariants, parallel search accuracy, and `F_FULLFSYNC`/attribute
  hardening in file operations.

## Version 2.7.0

- **Parent (`..`) entry in symlinked directories.** Entering a symlinked folder such as `/tmp` now
  shows `..` as a directory (`Up`) and navigates up when pressing `Return`, instead of treating `..`
  as a symlink and opening the folder in Finder.

Ported from Nimble Commander-Fork's 2.0.2 hardening work:

- **Return and double-click no longer run scripts in the built-in terminal.** Pressing `Return` or
  double-clicking an executable file now hands it to its default app, like any other file. To run it
  in the built-in terminal, use the new **File → Execute in Terminal** command (also in the context
  menu and the Command Palette). Files downloaded from the internet ask for confirmation first, and
  nothing is sent to a terminal prompt that already has typed input.
- **Safer file operations.** Overwriting a file — including replacing a file with a copied folder —
  stages the new copy next to it and swaps it in only when complete, so a failed, cancelled, or
  incomplete copy leaves the original intact. Moves between volumes ask the disk to write the copy
  out before deleting the source, and keep the source if that fails. Batch renames that swap or
  chain names (`a → b, b → c`) now work instead of failing halfway and report any unrecovered
  rollback paths. Changing permissions or owners no longer follows symbolic links.
- **Admin Mode.** The privileged helper now checks the administrator authorization itself and no
  longer follows symbolic links when changing owners, modes or dates. After updating, the helper is
  registered again the first time Admin Mode is used.
- **Ejecting disks.** The Viewer (including Table mode and kept Quick Look previews), the Quick Look
  panel and the folder caches let go of files on a volume that is being ejected, so they no longer
  block the eject.
- **Faster and steadier panels.** Quick search filters large folders faster, folder sizes are
  calculated in parallel, file-system change notifications are handled off the main thread, and
  Finder tags are read without opening files. Selections and sort orders changed while a folder
  reloads are kept.
- **Viewer.** Local files are read without holding them open, syntax highlighting reuses one
  connection to its helper, and searching in a file no longer misses matches across chunk
  boundaries.
- **Panel divider.** A divider you moved keeps its position when the window is resized.
- **Terminal fixes from Nimble Commander-Fork.** In the Legacy terminal, holding **Option** while
  clicking or dragging selects text even when the running program tracks the mouse, mouse reports
  stay inside the terminal grid when you drag past its edges, and the character under a block
  cursor is drawn in the background color so it stays readable. In both backends, pressing or
  releasing **Option** during a click no longer leaves the program with a press and no release,
  and a block cursor on a wide (for example Chinese) character covers both of its columns.
  Closing a terminal now detaches its view, so late input can no longer reach a closed shell.
  In the Ghostty terminal, clicks and scrolls reported to a program land on the column under the
  pointer even when the font's character width is not a whole number of pixels (before, they
  drifted by one column every 20 or so columns). The Legacy terminal no longer gets a row more
  than it shows (which hid its top line), follows a font change in **Settings → Terminal**
  without a window resize, and scrolls fully to the bottom.

## Version 2.6.0

- **Modern macOS System Settings layout across all Settings panes.** Replaced the narrow centered
  forms with full-width, responsive grouped cards, section headers, concise subtitles, native toggle
  switches, and adaptive master-detail panes across General, Themes, Language, File Panels
  (Behaviour, Layouts, Presentation, Quick Search, Tags), Viewer, Viewer Modes, Editors, Terminal,
  Compression, Tools, and Hotkeys. Settings search indexes section breadcrumbs, row subtitles, and
  right-aligned controls, highlighting the full row on reveal. In **Settings → Terminal**,
  **Terminal backend** now offers an explicit **Ghostty / Legacy** picker, with **Ghostty** as the
  default in Ghostty-enabled builds.

- **Cleaner Viewer & Quick Look naming, shortcuts, and hotkey scopes.**
  - Simplified **Internal Viewer** to **Viewer** across menus, Hotkeys, and docs, and renamed both
    standalone macOS preview (`Cmd + Y`) and the Viewer's 3rd mode to **Quick Look**.
  - **Space** now opens and closes the built-in **Viewer** by default (calculating folder size on
    regular folders as before); standalone macOS Quick Look stays on `Cmd + Y`.
  - Moved Viewer mode shortcuts to **`Opt + Cmd + 1/2/3/4`** (`Text`, `Hex`, `Quick Look`, `Table`)
    so they no longer collide with **Go → Quick Lists** (`Cmd + 1–6`), work whenever a Viewer is
    open (including opposite-panel mode from the file panel), and appear directly in the Viewer's
    mode menu. Focus-only Viewer keys (`Cmd + L` Go To, `Cmd + R` Refresh) no longer steal panel
    shortcuts while focus stays in the file panel.
  - Folded **Quick Look caching** (formerly UltraViewer) directly into **Settings → Viewer** and
    removed the separate UltraViewer pane.
  - **Settings → Hotkeys** now displays each action's execution **Scope** (`Global`, `Viewer Open`,
    `Viewer Focus`, `Command Palette`), checks conflicts accurately across overlapping scopes with
    descriptive tooltips, and prompts to **Replace** or **Cancel** when recording a conflicting
    shortcut.

- **CSV and TSV files as a table.** The Viewer has a new **Table** mode, the default for `.csv`,
  `.tsv` and `.tab` files, so `Space` or `F3` shows them as a table
  instead of going through Apple's slow preview. The first rows appear at once, even for files of
  hundreds of megabytes, while the rest is read in the background; the line above the table counts
  the rows read so far. Click a column header to sort by it (again to reverse), and type in **Filter
  rows** (or press `Cmd + F` or `/`) to show only rows containing the text; both run over the whole
  file. The arrow keys, `Page Up`, `Page Down`, `Home` and `End` scroll the table, and the Viewer's
  own keys work as in the other modes. Switch modes with `Opt + Cmd + 1/2/3/4`, the mode menu at the
  bottom or, in the opposite panel, `Shift + F3`, which goes through Table only for these files. A
  switch is remembered for the extension as before, and **Settings → Viewer Modes** has a **Tables**
  row to open them as Quick Look, Text, Hex or by detection instead. In the opposite panel, moving on
  stops reading the previous file at once. A file that changes while it is shown is read again.
  Files in archives and on servers are read where the Viewer already has them, without another
  copy, and files that need the admin helper open as they do in Text. **View** on a content match
  from Find Files opens a table file as Text, to show the match. UTF-16 files above 256 MB open as
  Text. A table shows at most its first 1,000 columns and says so. The table engine comes from
  [CSV Quick Look](https://github.com/adamorad/csv-quick-look) (MIT licence).

- **Spotlight folder search in the command palette.** Fixed the Spotlight query scope so **Indexed
  Folders** returns folders on macOS instead of empty results, and split multi-word queries so
  searches such as `2026 phds` or `phds academy` match folder names whose words are separated by
  spaces, hyphens or underscores.

## Version 2.5.0

- **Settings in groups.** The Settings sidebar now groups its pages under General, File Panels,
  Viewer, Integrations and Keyboard. The Panels tabs became pages of their own (Behaviour,
  Layouts, Presentation, Quick Search, Tags), and the Layouts page lists the ten View Mode slots
  with their shortcuts and types, with the selected slot's settings below. Search finds the
  settings on every page as before.

- **Faster Viewer in the opposite panel.** When you stop on a file, the Viewer opens it straight
  away instead of after a fixed 100 ms pause; it still waits while you hold an arrow key and for
  files on remote connections or in archives. The previous file's content is cleared as soon as you
  move, and "Loading…" only appears for files that take longer. While a preview is loading, the
  file's thumbnail is shown when macOS can make one. Also fixed a hang when the Viewer opened a file
  while the app was checking watched files for changes.

- **UltraViewer: slow previews ready at once.** EPUB books, Word, Excel and PowerPoint files and
  PDFs from 20 MB can take Quick Look seconds to draw; a book takes 8 to 13 seconds. The Viewer now
  keeps the previews of such files after you move on, so stepping back to one shows it at once, and
  a file you leave while it is still loading finishes loading and is kept. While the Viewer is
  closed, resting the cursor on such a file for a quarter of a second starts loading its preview,
  so opening the Viewer shows it straight away. A new **Settings → UltraViewer** page turns
  background loading on or off (on by default), sets how many previews are kept (by default 5, 10
  or 20 depending on the Mac's memory, up to 50, or none) and whether any of this runs in Low Power
  Mode (off by default). Kept previews are dropped after five minutes unused, when their file
  changes or its disk is ejected, and when the Mac runs short of memory. Books start loading in the
  background at most every ten seconds, because Quick Look can't stop a load once it has begun.

- **Viewer modes by file type.** A new **Settings → Viewer Modes** page sets how the Viewer
  opens files. Text and source code open as Text, PDFs, images, documents and media use Quick
  Look, and other files use automatic text or binary detection. Add extension rules such as
  `.csv` → Hex, or let the Viewer add one when you switch modes. **Open files as** overrides all
  of this and opens every file as Text, Hex, or Preview until you set it back to **Set by file
  type**. The same switch is in **View → Viewer Opens Files As** (`Ctrl + Option + Cmd + T`, `H`,
  `P`, or `F` for by file type) and applies to the file already open in the Viewer.

- **Expandable folders in List view.** Turn on **View → Expandable Folders** (`Option + Cmd + E`)
  to peek into folders in place, like Finder's list view. `Right` expands the folder under the
  cursor, and pressing it again steps into it. `Left` collapses the folder, or steps back out to
  the enclosing one. `Option + Right` expands a folder with all its subfolders, `Option + Left`
  collapses the folder you are in, and a click on a triangle toggles its folder. While folders are
  expanded, the panel still works as its own folder: copy and move targets, Paste, New Folder, the
  header and the command line all use it, and a selected folder is copied, moved or deleted once
  together with its contents. **Settings → File Panels → Presentation** and the View menu share one
  application-wide setting. It applies to List layouts. Change the Option shortcuts in
  **Settings → Hotkeys** under **File Panels**.
- **Internal Viewer in the opposite panel.** Choose **Opposite panel** in **Settings → Viewer**.
  The Viewer follows the focused file while you browse. Invoke **Internal Viewer** again or click
  the close button to restore the file panel.
- **Space for the Internal Viewer.** **Settings → Hotkeys** has a new **File Panels ▶ Internal
  Viewer** key, unassigned by default. Take Space off **File Panels ▶ Show Preview** and give it to
  this one to open and close the Internal Viewer with Space; F3 keeps working. On a folder, Space
  still calculates its size, as it does with the preview, unless the Viewer is open. The menu command
  itself still needs a modifier or a function key, so that typing a space in the command line, a
  quick search or a rename never opens the Viewer.
- **Next Viewer Mode.** While the Viewer is shown in the opposite panel, **Command → Next Viewer
  Mode** (`Shift + F3`) switches it between Text, Hex and Preview without leaving the file panel,
  and the choice is remembered for the file type as with `Cmd + 1/2/3` in the Viewer. Change the
  shortcut in **Settings → Hotkeys**.
- **Columns view.** Choose **View → View Mode → Columns** (`Ctrl + 6`) to browse the current
  folder and its children side by side. Select a folder to show its contents in the next column,
  use Right and Left to enter and leave folders, or click a neighboring column to navigate there.
  Like Finder's column view, every column shows icons and a chevron after each folder, the
  enclosing folders stay highlighted, and the columns no longer jump or resize as you move. Swipe
  sideways on the trackpad (or Shift-scroll) to see earlier columns. Columns is a layout type like
  Short, List and Gallery: any of the ten View Mode slots can use it in **Settings → File Panels →
  Layouts**. If you changed your layouts before, slot 6 becomes Columns once, as long as it is still
  the unused "Custom Layout VI". After Go To or a bookmark, the columns of the enclosing folders
  appear one by one, the nearest first. On FTP, SFTP and WebDAV connections, and in archives opened
  from them, the columns build up as you open folders: enclosing folders aren't loaded in advance and
  the folder under the cursor isn't previewed, so the panel's own navigation isn't held up. Mounted
  network shares, such as SMB, work like a local disk.
- **Viewer signing prompt.** Das Commander's syntax highlighter now has its own macOS identity
  and container.

## Version 2.4.0

- **Reveal from Finder opens a new tab.** **Reveal in Das Commander** and **Open Folder in Das
  Commander** in Finder's Services menu, files dropped on the Dock icon and `open -a` now open a
  new tab in the pane you used last in the front window with file panels, instead of replacing its
  current tab. This also works while the terminal has keyboard focus, which used to do nothing, and
  brings back panels hidden behind the terminal. Choose **Current Tab** or **New Window** in
  **Settings → General → Reveal from other apps in**.
- **A new Settings window with search.** Settings now looks like macOS System Settings, with a
  sidebar of panes and a search field above it. Search finds every option, label and section in
  all panes, including sections that are not shown at the moment. Choosing a result opens the
  pane and section and briefly outlines the option. Use `Up`, `Down` and `Return` from the
  search field, `Esc` to clear it and `Cmd + F` to return to it. The last result passes the
  search to the Hotkeys filter. `Cmd + [` and `Cmd + ]` go back and forward between panes.

## Version 2.3.2

- **Section ends in the command palette.** `Shift + Cmd + Down` and `Shift + Cmd + Up` go to
  the last or first result of the current section, and on to the next or previous section when
  pressed again. Change them in **Settings → Hotkeys** under **Command Palette**.
- **The open command palette keeps app shortcuts away from the files.** While it is open, keys
  such as `Cmd + Backspace` (Move to Trash), `F8` or `F5` no longer act on the panel behind it.
  Only the palette's own shortcuts and text editing keys work: `Cmd + Backspace` and
  `Option + Backspace` delete search text, and `Cmd + A`, `Cmd + C`, `Cmd + V`, `Cmd + X` and
  `Cmd + Z` edit the search, also on layouts such as Russian. Other shortcuts, including `Cmd + Q`
  and `Cmd + W`, do nothing until you close the palette.

## Version 2.3.1

- **Keyboard navigation in the command palette.** `Cmd + Down` and `Cmd + Up` jump to the
  next or previous section, such as **Open With**, **Favorites** or **Commands**.
  `Cmd + Left` and `Cmd + Right` switch between the selection (or parent folder) and the
  panel folder. The palette shows these shortcuts under the search field, and you can change
  them in **Settings → Hotkeys** under **Command Palette**.
- While the command palette is open, `Cmd + Up` (Enclosing Folder) and `Cmd + Down`
  (Into Folder) no longer act on the panel behind it. Neither does `Cmd + Right`
  (Follow Symlink) while the palette shows the Selection/Panel Folder picker.

## Version 2.3.0

- **One command palette.** Open it with `Cmd + P`, `Esc`, or `Ctrl + Cmd + G` to search
  commands, apps, favorites, folder history, and frequently visited folders. Type a folder
  name to find unvisited folders in Spotlight’s index, or enter a path to go directly
  there. Spotlight results come from indexed local volumes.
- **Panel Folder actions.** `Ctrl + Cmd + P` opens the palette on the local folder shown
  in the active panel. Use it again inside the palette to switch between that folder and
  the selection while keeping your search. Open the folder in Finder or another app,
  or copy its path. The selection target on `..` is the parent folder.
- **Ghostty terminal backend.** The release defaults to Ghostty for full-window,
  opposite-panel, and below-panel terminals, plus terminal external editors. You can
  switch to the legacy backend for new windows and sessions in Settings → Terminal.
- **Return to file panels on `exit`.** Ending a full-window shell restores the panels in
  the same window and folders. **Hide Terminal** keeps the shell running.

## Version 2.2.0

The [user guide](Docs/Help.md) covers how to use the new features.

- Clickable breadcrumbs in panel headers open parent folders and show their subfolders. Ported
  from [Yurii Pavlov's fork](https://github.com/yuriipavlov/nimble-commander).
- New: Compare Folders in Detail (`Edit > Compare Folders in Detail…`, `Shift + Alt + F2`) compares two folder trees recursively in its own window, optionally by contents, and copies the differences to the right, to the left or both ways. The quick Compare Folders (`Shift + F2`) stays.
- The command palette searches commands, apps for the current selection, favorites, and recent
  folders in one place. Open it with `Cmd + P` or press `Esc` in a file panel to start with
  **Open With**. Both shortcuts are configurable in Settings → Hotkeys. Commands show their
  menu paths and shortcuts. **Reveal in Finder** is available for local items from the palette
  and the context menu. Both shortcuts work on the `..` row, and **Open With** and
  **Reveal in Finder** act on the parent folder locally. **Best Match** brings exact names
  and recent choices for the same search to the top.
- SFTP connections run over the system OpenSSH client (`/usr/bin/ssh`), so `~/.ssh/config` (Host aliases,
  `ProxyJump`, `ProxyCommand`, `Include`, `Match`), the SSH agent, `known_hosts`, shared connections and
  certificates now apply. The server field accepts a config alias; user, key file and port are optional.
  Passwords, key passphrases, one-time codes and unknown host keys are asked for in Das Commander when
  needed. Existing connections switch to it automatically.
- `Use built-in SSH (legacy)` in the SFTP connection sheet keeps the previous libssh2-based client
  for that connection.
- New: a Total Commander-style command line below the panels (`View > Focus Command Line`, `Ctrl + Cmd + L`; `View > Show/Hide Command Line`). A path or `cd <path>` sends the active panel there (a file opens its folder with the cursor on it), `!command` runs the command in a terminal in the panel's folder, only when that terminal waits at its prompt. `Escape` clears it, `Up`/`Down` recall earlier lines; lines starting with a space are not remembered.
- Detailed folder comparison checks source and destination again as each copy job starts.
- OpenSSH restores of the same saved connection share an in-progress login. Escape and Return
  decline SSH confirmations. Jump hosts with identical prompts are asked separately.
- The command bar pauses if terminal input may still be queued. Press Ctrl+C at the idle prompt
  to clear the line before retrying.
- Terminal startup failures show how to configure a supported shell and keep the file panels visible.
- New navy **DC** app icon with two folder panes.

## Version 2.1.0 (1 Dec 2026)

The first release of Das Commander.


Das Commander continues Nimble Commander-Fork 2.0.2 (plus its 1 Dec 2026 archive editing work) under
its own name, bundle ID (`pro.ekotov.dascommander`) and settings folder, so it runs side by side with
Nimble Commander and Nimble Commander-Fork.

### Ported from Dextra Commander (by Alexey Irkhin)
- Open With picker: press `Esc` in a file panel to open the selected items with a recently used or any
  installed application, from the keyboard.
- Network shares can be mounted on a non-standard port by giving the server as `host:port`.
- Pressing `Space` on a folder calculates its size instead of showing an empty preview.
- Compare Folders (`Shift + F2`, `Edit > Compare Folders`) selects the items that differ between the two
  panels. It refuses while a huge folder is still streaming into a panel.
- A terminal in the opposite panel (`Opt + Cmd + O`) that follows the active panel's folder, keeps its
  session while hidden and is reached with `Ctrl + Tab`; the full-window terminal moved to
  `Shift + Opt + Cmd + O`.
- Changes to files opened from ZIP, 7z and tar archives are saved back into the archive
  (`Settings > General`, on by default).

### Changes
- Editing archive contents in panels is now an experimental option, off by default
  (`Settings > General > Allow editing archive contents`). Edited archives are flushed to disk before
  they replace the original.
- English is the only bundled interface language. External JSON language packs can still be imported.
- Admin Mode uses its own privileged helper and no longer touches the helper of the original Nimble
  Commander.
- Fixed: the saved tabs could be replaced by default home tabs on launch when macOS's own copy of the
  window state was stale (e.g. after importing settings). This behaviour was inherited from Nimble
  Commander.
- Updates come from this project's releases (`Check for Updates...`), signed with Das Commander's own
  update key. The app is also available from Homebrew: `brew install --cask e-kotov/tap/das-commander`.

# What's New in Nimble Commander-Fork

## Version 2.0.2 (30 Nov 2026)

### Large-Directory Performance & Memory
- Stored `VFSListing` filenames in a single contiguous NUL-terminated arena with zero-copy
  `string_view` access and bulk `memcpy` patching, substantially lowering memory footprint and
  incremental patch time in million-entry directories.
- Pipelined directory enumeration and off-main-thread index merging (`StreamingMergePipeline`), added
  an ASCII fast path for natural sorting, and preserved sparse attributes (symlinks, display names,
  Finder tags, add times) on the fast patch path.
- Added an FSEvents-backed LRU listing cache for large directories (50,000+ entries) that catches up
  incrementally on revisit, including immediate tracking of VFS file writes and case-insensitive
  APFS rename deduplication.
- Added batched `getattrlistbulk` RPC to `PrivilegedIOHelperV3` (protocol v4) for Admin Mode
  directories and bounded-parallel `fstatat` streaming on non-bulk filesystems.

### Stability & Correctness
- Fixed a `SIGABRT` crash when `stderr` writes failed inside `noexcept` main-queue wrappers and
  scope guards, and closed streaming/incremental refresh races in `PanelController`.
- Fixed a teardown use-after-free race between `Job::Execute()` and `Operation::Wait()` where a
  waiter could destroy the operation while the job thread was still reading its post-execution
  callback.
- Replaced lossy 32-bit timestamp clamping in `VFSListing` with adaptive 32/64-bit time columns so
  timestamps before 1901 and after 2038 are preserved and sorted accurately without bloating normal
  directories.
- Fixed direct-first RoutedIO helper bypass on directories missing `X_OK` (e.g. `0444`), corrected
  symlink `ctime`/`atime` and `errno` reporting in `LStatByPath`, and ensured synchronous streaming
  loads install immediately on the main queue.

## Version 2.0.1 (27 Nov 2026)

### Admin Mode & Privileged Helper
- Automatically unloads (`launchctl bootout`) any leftover legacy `SMJobBless` V2 daemon once the
  `SMAppService` V3 helper activates, and validates the running helper's protocol version and bundle
  path so outdated instances are cleanly replaced.
- Fixed an `SMAppService` re-registration race with `backgroundtaskmanagementd` by trying direct
  registration first when `launchd` has not bootstrapped the job and spacing out retries after
  `unregister`.

### Trash & Documentation
- Removed the built-in Empty Trash command (`Command > Empty Trash…`); emptying the Trash is
  intentionally left to the macOS system Trash, while `Move To Trash`, `Go > Trash`, and `Put Back`
  remain available.
- Audited and updated `Docs/Help.md` for 2.0+ accuracy and added a Simplified Chinese user guide
  (`Docs/Help.zh-Hans.md`).

## Version 2.0 (27 Nov 2026)

### Platform and architecture
- The minimum supported macOS is now 13 Ventura.
- The unused x86_64 slice was removed from the bundled Sparkle framework.

### Performance and navigation
- Navigation now interrupts an in-progress streaming directory load at the next fetch batch
  (including Admin Mode `readdir` scans), instead of making you wait for a huge directory to finish
  enumerating.
- The list viewport stays anchored during append-only streaming updates, and partially streamed
  directories are marked as incomplete instead of silently dropping entries.
- Empty directories now stream cleanly when the `..` entry is hidden, and pressing Enter on `..`
  no longer bounces back to the current directory.
- Image-heavy directories decode thumbnails up to 64 MiB directly via ImageIO at their true aspect
  ratio (aspect-fitted in List, Brief and Gallery views) and populate the memory thumbnail cache.

### Modern APIs and cleanup
- Removed LetsMove and the deprecated AuthorizationExecuteWithPrivileges path used when the app
  was launched outside /Applications.
- Removed MD2/MD4/MD5; copy verification (including empty files) and temporary-file change
  detection use SHA-256, and verification mismatches now stop the operation instead of reporting
  success.
- Migrated the LaunchServices UTType C API to UniformTypeIdentifiers.
- Replaced QLThumbnailImageCreate with QuickLookThumbnailing and made thumbnail production fully
  asynchronous with bounded waits and immediate teardown cancellation so closing a panel never
  stalls the UI.
- Removed the unsupported Finder-favorites importer based on LSSharedFileListFavoriteItems.
- Removed Carbon keycode dependencies except for the isolated TIS/UCKeyTranslate translator.
- Pinned pstld and rapidjson and replaced std::regex/rand() in small utility paths.
- Replaced deprecated per-service sharing enumeration with the system sharing picker anchored to
  the selected row, and removed the keyboard shortcut from Empty Trash while highlighting
  Option-Delete Permanently in red.
- Migrated Admin Mode's privileged helper daemon from deprecated `SMJobBless` to `SMAppService`
  (`Contents/Library/LaunchDaemons/info.filesmanager.Files.PrivilegedIOHelperV3.plist`), running
  on demand from inside the application bundle with guided System Settings approval and automatic
  cleanup of legacy `SMJobBless` helper files.
- Switched the Help menu action to open the online user guide (`Docs/Help.md`) in the default
  browser instead of bundling `Help.pdf` inside the app.

### Reliability
- Promise file writes now complete exactly once and release their operation cleanly after the job
  thread exits, with no UAF or reference-cycle leak.
- Security-scoped drag-in URLs remain valid for the whole copy, and APFS clones / cancellable
  copy scans are supported.
- Directory and file FSEvents watchers keep their context alive and invalidate synchronously on
  the main thread; listing restores and panel loads are guarded by navigation epochs.
- Fixed Admin Mode `stat` access/change timestamp mapping and duplicate unlink cleanup on stopped
  compression jobs.
- Admin Mode now tries direct POSIX I/O first and escalates to the privileged helper only on
  `EACCES`/`EPERM`, keeping files in TCC-protected folders and on removable volumes (including RAR
  and other archives) accessible without requiring Full Disk Access.
- Settings import applies atomically after revalidation and handles cleanup failures cleanly.
- Nightly publishing is gated by integration tests; release builds require a clean tagged tree and
  verified team signing, and `update_appcast.py` supports two-component release tags (`v2.0`).

This build is signed with the maintainer's Apple Development identity (team 359W39ZS37), so
Administrator Mode works; it is not notarised.

## Version 1.9.3c (20 Nov 2026)

### Language export fixed
- Exporting the current language now produces complete files for the base language and for
  imported language packs. Previously an English export left 1346 of 1488 translations empty and
  wrote Interface Builder object identifiers instead of the English source for 934 entries, while
  exporting an active pack silently exported the system language under the pack's code.
- Format conversions are protected while translating and validated afterwards; the exported
  `baseLanguage` is always `en` and a pack keeps its own display name.

### Refreshed translations
- The 92 packs in [nc-language](https://github.com/cfanmaoli/nc-language) were regenerated from the
  1.9.3b English reference (1488 entries). Product names such as "Nimble Commander-Fork" are kept
  verbatim, and plural/format entries are import-safe.
- The Japanese and Russian packs were imported as a smoke test: 1419 / 1420 entries, no placeholder
  mismatches.

This build is signed with the maintainer's Apple Development identity (team 359W39ZS37), so
Administrator Mode works; it is not notarised.

## Version 1.9.3b (19 Nov 2026)

### Import settings from the original app
- **Preferences -> General -> "Import Settings:" -> "Import..."** locates the original Nimble
  Commander's data (both the normal Application Support directory and the App Store container),
  validates it, backs up the current settings and imports preferences, saved tabs, network
  connections, language packs and syntax highlighting. The app restarts and applies the staged
  import before loading its configuration, so the saved tabs come back with that launch.

### Fixes
- Compression targets are created exclusively (OF_NoExist / O_EXCL): if the name chosen before the
  source scan is taken by the time the archive is opened, the job picks the next free name instead
  of overwriting the file that appeared there. Failure cleanup only unlinks files the job created.
- Language packs: printf's dynamic width/precision ("%*d", "%.*f") is rejected instead of being
  treated as literal percent signs, so it can no longer bypass argument validation.
- update_appcast.py keys its download cache by the GitHub asset id and verifies the asset digest.
- The fake-helper test no longer leaves the helper lookup cache pointing at a removed bundle - this
  was what failed the nightly CI on machines without an installed helper.
- The Unsigned build scheme now produces the same app and executable name as the release build, so
  local, nightly and release builds share one Application Support directory.

This build is signed with the maintainer's Apple Development identity (team 359W39ZS37), so
Administrator Mode works; it is not notarised.

## Version 1.9.3a (17 Nov 2026)

A follow-up to 1.9.3 with the fixes from the code audit - same features, fewer sharp edges.

### Fixes
- Appended listings are always sorted with the display comparator, so a directory that changes
  while it is being read can no longer misplace names with non-ASCII characters or a different
  display form.
- Emptying the Trash refuses a `.Trashes`/uid chain that leads through a symlink or a mount point,
  and deletes through pinned directory descriptors - a crafted volume can't redirect the deletion
  into an ordinary folder.
- Put Back resolves the destination parent after creating it and re-checks that the real path stays
  outside the Trash.
- The volume-unmount handler and background watch registration no longer deadlock: the event stream
  is created without a synchronous hop to the main thread.
- The optional ncrar-helper is asked which protocol it speaks, gets bounded list/link/read timeouts
  and starts without the application's inherited file descriptors; a helper that fails falls back
  to the libarchive reader.
- Compression setup failures release the archive object and remove the half-written file.
- Imported language packs are validated by argument position and exact conversion type: a literal
  `%` in the text no longer makes valid translations get skipped, while `%n`, a wrong argument
  index or a type change is still refused.
- The NonMAS build is signed with the maintainer's Apple Development identity (team 359W39ZS37),
  so a locally packaged release can use Administrator Mode. Public distribution still needs a
  Developer ID certificate and notarisation.

## Version 1.9.3 (14 Nov 2026)

### Optional RAR support
- RAR archives can now be handled by a separate `ncrar-helper.app` component, distributed under the
  UnRAR license: correct listing and extraction of solid archives, encrypted headers and payloads,
  and automatic following of multi-volume sets. The application itself still contains no UnRAR code
  - it starts the helper as a separate program and falls back to libarchive when the component is
  not installed. Download it from the
  [ncrar-helper releases](https://github.com/cfanmaoli/ncrar-helper/releases) and drag it into
  Applications; see `Docs/RarSupport.md`.
- The helper is looked up inside the `ncrar-helper.app` bundle in `~/Applications` or
  `/Applications` on every archive open, so installing or removing it takes effect immediately.

### Under the hood
- The optional lazyDates/lazySizes modes are gone: listings always carry the full attributes again,
  so a million-entry directory costs ~283 MB (it was ~252 MB with the lazy mode on), but the date
  and size columns are always populated and sorting by them never triggers a reload.
- Rebuilt every third-party library with the system toolchain; zlib was updated from 1.3.2 to 1.4
  (fixes a `gzwrite()` buffer overflow, CVE-2026-85091, and several other issues).
- Raised the timeout of the parallel-shell integration test, which had made a nightly run flaky.

## Version 1.9.2 (12 Nov 2026)

### Performance with huge directories
- Opening a directory no longer waits for the whole listing: the first screen appears while the rest is still being read, and the remaining entries are streamed into the panel in batches. A 1,000,000-entry directory paints its first screen in tens of milliseconds instead of seconds.
- The incremental refresh of a huge directory applies the changes in place instead of reloading, and a streaming update no longer jumps back to the first row - the scroll position is kept in the list, brief and gallery presentations.
- The by-name order is reused when the panel is sorted by name, which cuts the per-batch sorting cost.

### Fixes
- Fixed a crash in the incremental listing refresh: after a directory change the append-only patch could pass a past-the-end iterator to `inplace_merge` - the everyday "a hidden file appears next to `..`" case - taking the app down during the FSEvents refresh.
- Fixed a heap-buffer-overflow in the content search when a match ended exactly at the edge of the decoded window; found by the ASAN nightly run.

### Updates
- `Check for Updates` now checks our GitHub releases through a Sparkle feed generated from them; the release DMGs are signed with an EdDSA key whose public half is embedded in the app. Nightly builds are published to a separate channel and are not offered by default.
- Updated third-party libraries: Catch2 3.16.1, fmt 12.2.1, lz4 1.11.1; refreshed rapidjson, pstld and the libc++ backport.

### Under the hood
- The nightly CI workflow publishes the rolling `nightly` pre-release and skips itself when `main` has not moved since the last successful scheduled build.
- Added a local clang-tidy runner (`Scripts/check_tidy_local.sh`).

## Version 1.9.1 (8 Nov 2026)

### Fork
- Forked from Nimble Commander 1.9.0, the last release made by the original author.
- The application is now called Nimble Commander-Fork and is built for Apple Silicon (arm64) only.
- Added language packs: export/import interface strings as JSON and switch languages without rebuilding.
- Added twelve bundled themes: Solarized, Nord, Dracula, Gruvbox, One Dark, Tokyo Night, Catppuccin, GitHub and Monokai.
- Added Trash support: browse the trash of every mounted volume, empty all of them and put items back.
- RAR archives are read through libarchive; no proprietary RAR code is bundled.
- Fixed cancellation of archive scans, added pinyin-initial search and a regular-expression quick filter, and made the privileged helper work with locally signed builds.

### Flat view
- New `View > Flat View` (`Option + Command + B`): lists the whole subtree of the current directory in one panel, so a deep tree can be worked with without navigating in and out.
- The tree is enumerated with a column-oriented scan: the directories of each level are read in parallel and the entries go straight into one listing, without building a listing per directory.
- The flat view is bounded: `filePanel.general.flatViewMaxItems` (default 1,000,000), `flatViewMaxDirectories`, and a wall-clock budget `flatViewMaxSeconds` (default 30). When a limit is hit the panel says so instead of silently dropping entries.
- Cloud-synced directories (`Library/CloudStorage`, `Library/Mobile Documents`) are skipped by default (`flatViewSkipCloudStorage`), because every enumeration there costs a network round trip; opening the flat view inside one of them still scans it.
- `filePanel.general.flatScanStrategy` picks the enumeration strategy (`columnar`, the default, or `composed`); anything that is not a native filesystem always uses the composed path.

### Performance with huge directories
- The first screen of a large directory now appears while the rest is still being read (a 1,000,000-entry directory paints in ~34 ms instead of ~2.2 s).
- A single change in a directory of that size is applied as an incremental listing patch driven by path-level FSEvents: ~40 ms instead of a full 2.4 s reload.
- Enumeration itself dropped from ~5.7 s of CPU to ~2.4 s, of which the kernel enumeration is ~2.2 s.
- Resident memory for a million entries went from ~650 MB to ~283 MB, or ~252 MB with the optional lazy modes (`filePanel.general.lazyDates`, `filePanel.general.lazySizes`), which skip the timestamp and size columns and fill them in for the rows as you scroll.
- The find-files dialog uses parallel search engines for local directories when the filters allow it: ~20x faster filename search and ~9x faster content search than the previous per-entry VFS walk.
- Scrolling a directory that was opened through the preview listing works again.

### Under the hood
- Removed the boost and nlohmann dependencies (56 MB and 936 KB of third-party code) in favour of the standard library, `popen`, `abi::__cxa_demangle` and the already-bundled rapidjson.
- The app no longer links the unit-test frameworks (googletest, gmock); they are linked only into the test bundles that use them.
- Added benchmark scripts in `Scripts/perf/` and the performance notes in `Docs/Performance.md` and `Docs/VFS-Peel-Evaluation.md`.

## Version 1.9.0 (1 Nov 2026)
- Updated for macOS Golden Gate.
- Added Simplified Chinese (zh-Hans) localization.
- Added TOML syntax highlighting.
- Added an option to open large files (>64 MB) directly from VFS locations.
- New action: Create Directory in Opposite Panel (Shift+F7).
- Go To Folder now accepts paths enclosed in quotes.
- Holding Option when opening the context menu now allows to copy an item as a pathname.
- Fixed an issue that caused directories on network shares to take a long time to load.
- Fixed a crash that occurred when using "Open With" on a VFS location.
- Fixed an issue that caused files extracted from ZIP archives to have invalid timestamps.
- Fixed a crash that occurred when opening multiple files at once.
- Fixed a couple of visual glitches.
- Raised the minimum supported macOS version to Monterey.
- Many other internal improvements and minor fixes.

## Version 1.8.0 (19 Dec 2025)
- Updated for macOS Tahoe.
- Added a new presentation mode: Gallery.
- Added support for up to four hotkeys per action.
- Added syntax highlighting for Dart, Diff, Rust, and Zig.
- Added configurable padding between rows in Brief and List modes.
- Added an option to dim secondary columns in List mode.
- Updated the icons in the Settings dialog.
- Improved handling of config files by allowing symlink traversal.
- Allowed external tools to use the %r / %-r placeholders when the panel has no items.
- Extended the application documentation.
- Fixed a bug causing the Go To popup to appear on the wrong screen.
- Fixed an issue in the Find Files dialog where the text search query would sometimes not apply.
- Fixed a bug causing incorrect handling of external tool icons placed on the toolbar.
- Fixed a bug that prevented correct symlink resolution in some archives.
- Fixed a bug causing symlinks to regular files to be compressed incorrectly. 
- Disabled the File Attributes dialog for VFSs that do not support it.
- Reassigned the hotkey for the internal viewer to F3.
- Raised the minimum supported macOS version to Big Sur.
- Removed the Dropbox VFS.
- Many other internal improvements and minor fixes.

## Version 1.7.0 (18 Dec 2024)
- Updated for macOS Sequoia.
- The integrated viewer now provides syntax highlighting using the Lexilla library.
- The integrated viewer no longer uses toolbars; instead, a status bar is used to save space.
- The user guide has been significantly expanded.
- Updated the application icon.
- Added an option for natural collation when sorting filenames.
- Fixed a bug causing unstable ordering of tool icons on the toolbar.
- The "Go To" popup now allows numeric keys to filter items.
- Added a new hotkey: Ctrl+Return to display a context menu.
- Fixed an issue with incomplete FTP transfers.
- Fixed an issue where an overlapped terminal caused the mouse cursor to display the wrong type.
- Fixed a broken Shift+Tilde shortcut.
- Removed the built-in checksum calculation feature.
- Cmd+B now adds the current directory of a panel instead of the path to the currently focused item.
- Fixed an issue where excessive refresh requests during file operations caused incorrect behavior in file panels.
- Numerous small UI polish improvements have been made.

## Version 1.6.1 (23 Jul 2024)
- Improved the security checks in the privileged helper.

## Version 1.6.0 (14 May 2024)
- Nimble Commander-Fork is now completely free and open source.
- Added support for file tags.
- Fixed an issue that could stop directory updates on SMB volumes.
- Fixed an issue where the mouse cursor could navigate to the wrong directory.
- You can now extract files from archives by dragging them into the ".." directory.
- Fixed an issue where file permissions might not be restored correctly after extracting from an archive.
- Fixed a crash when accessing an FTP server.
- Fixed keyboard navigation issues with F1/F2 and Quick Lists pop-ups.
- Fixed a bug preventing correct duplication of a file that's being written to.

## Version 1.5.0 (18 Dec 2023)
- Updated for macOS Sonoma.
- Added support for italic text in the terminal emulator.
- Added support for the DECSCUSR command by the terminal emulator.
- Added full support for 8-bit colours and partial support for 24-bit colours in the terminal emulator.
- Added support for escaping of square brackets in batch renaming: [[ and ]].
- Added support for fuzzy matching in Quick Search.
- Improved the cancellation of panel refreshing.
- Improved the handling of RAR archives.
- Improved the support of complex Unicode symbols by the terminal emulator.
- Improved the arguments parsing for the external tools.
- Fixed the mapping of new the functional keys on M2 laptops.
- Fixed the incorrect behaviour of the hotkey input field.
- Fixed an issue that the overlapped terminal could sometimes stop syncing the current working directory.
- Fix a crash that could happen when dragging from a temporary panel.
- Many other fixes, improvements and optimizations.

## Version 1.4.0 (25 Dec 2022)
- Updated for macOS Ventura.
- Now supports opening compressed non-archived files with these extensions: .bz2, .gz, .lz, .lz4, .lzma, .lzo, .xz, .z, .zst.
- Find Files and (De-)Select by Mask now both support masks based on regular expressions.
- Reformatted the UI of the Find Files dialog to make it more laconic.
- Themes are now following the current macOS appearance, automatically switching between the two selected themes whenever the system-wide appearance changes. That's configurable and can be disabled. By default, the built-in "Light" and "Dark" themes are selected.
- Added two new hotkeys: Shift+Cmd+Left/Right to focus the left/right panel.
- Now scrolling caused by keypresses is instantaneous by default for both Brief and List presentation modes. The "filePanel.presentation.smoothScrolling" config setting controls this behaviour.
- Batch Rename now picks a longest filename to select a range of characters from.
- Improved the robustness of in-place renaming, that fixes the situations when a filesystem change discarded the in-place editor.
- Improved the robustness of the filesystem notifications handling. Now NC tries to rely on system notifications whenever possible but also keeps a backup in case the events don't come.
- Now switching to a Single-Pane mode and then back to Dual-Pane mode preserves the proportion between the panels.
- Fixed an issue with moving items into the ".." directory.
- Fixed a performance degradation when calculating directories sizes in a massive listing.
- Fixed an issue with dragging a file into NC when a Full Disk Access was not granted, which could end up in an error.
- Fixed an issue with incorrect horizontal alignment of a scroller in the Brief presentation mode.
- Fixed the visual glitches in the Dark mode caused by transparency of the List view headers.
- Cmd-Backspace no longer moves an item to Trash when its being renamed via in-place filename editor.
- Fixed a visual glitch of wrongly truncated filenames being when they could fit entirely.
- Fixed an issue with WebDAV that the MOVE request wasn't conforming to the RFC and could fail on some servers.
- Fixed an issue that cloud-based file providers caused huge resources consumption when browsing these directories.
- Improved the consistency of the custom hotkeys handling. Now non-menu actions rely on hotkey characters instead of key codes as previously.
- Fixed an issue with the built-in terminal that is didn't support custom shells that are relative symlinks.
- Fixed a visual glitch when Brief Mode wasn’t displaying items until manually scrolled.
- Fixed a sporadic deadlock in the native VFS happened when setting up listeners to notifications of the filesystem events.
- Fixed a QuickLook crash when switching between some PDF files.
- Fixed a UI crash that could happen when filenames contain newline symbols.
- Many other fixes, improvements and optimizations.

## Version 1.3.0 (16 Oct 2021)
- List view now has the Extension and the Date Accessed columns.
- Items can now be sorted by Date Last Opened a.k.a. "atime".
- Built-in Viewer now does scrolling along a predominant axis only.
- Built-in Viewer can now update its content by Cmd+R or automatically on native filesystems.
- Brief System information now shows additional info in the CPU and the RAM boxes.
- Quick Search no longer handles the Space key by default.
- The Backspace key can now be assigned to any file panel shortcut.
- Batch Rename now supports the [P] and the [G] placeholders for parent and grandparent directory names.
- Batch Rename now supports text processing for the [A] placeholder.
- Now the toolbar tries to resolve full paths for short names of command-line tools to show their icons.
- Move to Trash can now work in Admin Mode.
- Added an option to choose which file operations should be enqueued and which should always start immediately.
- A generic error dialog shown by file operations can now implicitly mark the "Apply to All" checkbox if Shift is pressed.
- Locked items can now be unlocked by file operations.
- Stability of the WebDAV VFS was improved.
- Dropbox VFS now uses short-lived access tokens.
- Fixed a crash when an External Tool asks for a parameter value.
- Fixed a crash when in-place renaming was used in combination with Quick Search.
- Fixed an issue that Quick Search prompt was not updated when a panel was reloaded.
- Fixed an issue that in-place renaming could remove focus from a current panel.
- Fixed an issue with saving the configuration when the Users folder was placed on a non-root volume.
- Fixed an issue with the built-in terminal when a custom shell was a symbolic link.
- Fixed an issue with the inability of PSFS VFS to kill a process.
- Fixed an issue of silent failing to drag an item into an NC window when lacking permissions.
- Fixed a visual glitch with vertical separators when Classic theme was used.
- Fixed a visual glitch of blurred panels after switching between Retina and Non-Retina displays.
- Fixed a freeze in the Batch Rename dialog when renaming a large number of items.
- Many other improvements and optimizations.

## Version 1.2.9 (31 Dec 2020)
- Now contains a universal binary for ARM64 and x86-64.
- Updated for macOS Big Sur.
- Terminal emulator was significantly improved.
- Panel items are now automatically deselected after a file operation.
- Added a new action “Follow Symlink”: Cmd+Right.
- Fixed defaults paths to system applications.
- Fixed support for large directories in Dropbox VFS.
- Now a Deletion operation can be stopped during a scanning phase.
- Now file time representations are updated when a system date changes.
- Preview request now automatically expands a collapsed panel.
- SFTP VFS now supports ED25519 keys.
- FTP VFS now supports Active Mode.
- Numerous other bug fixes and improvements.

## Version 1.2.8 (18 Apr 2020, MAS only)
- Fixed an issue of slow renaming.

## Version 1.2.7 (29 Jan 2020)
- Updated to support macOS Catalina.
- Bugfixes and internal improvements.

## Version 1.2.6 (24 Aug 2019)
- Internal Viewer got a new implementation which is more performant and stable.
- Compress operation now provides an option to protect a target archive with a password.
- Find Files sheet got an option to search for files which do not contain some text.
- New action “Copy Item Directory”: Shift+Alt+Cmd+C.
- QuickLook icons are now generated only for files with extensions conforming to a whitelist of UTIs. By default, this list includes “public.image”, “public.movie” and “public.audio”.
- Popup menus (F1/F2 and quick lists: Cmd+1..5) can now switch to other menus by hitting their hotkeys.
- Dragging items to the Trash now deletes them as expected.
- The in-place renaming editor now flickers less and is more responsive.
- Fixed an issue with incompatible SSH key types.
- Fixed the built-in terminal’s issue of invalid scroll position after switching to file panels and back.
- Fixed an issue with an invalid placing of the Sharing popup.
- Lots of other bugfixes and internal improvements.

## Version 1.2.5 (27 Nov 2018)
- Updated to support macOS Mojave.
- Copy/Move operation can now keep both items when a destination already exists.
- File panels can now restore their saved states synchronously to reduce flicker on window creation.
- Field rename editor now commits an edit when its window loses focus.
- New action: “Close Other Tabs” (Alt+Cmd+W).
- The “+” button on the tab bar now reacts on the right click the same way as on the long press.
- Improved unmounting of APFS volumes. Now NC will eject an underlying physical storage too.
- Lots of bugfixes and internal improvements.
            
## Version 1.2.4 (27 Feb 2018)
- Added an ability to restore recently closed tabs via Shift+Cmd+R hotkey, or via Go->Recently Closed menu or via Plus button on the tab bar.
- Temporary panels are now stored in navigation history.
- Fixed the issue with APFS performance when copying large files.
- Fixed the issue with directories overwriting by moving.
- SFTP now supports falling back to rm+mv when a remote server refuses to perform an overwriting rename command.
- Fixed an issue of reporting an invalid size in temporary panels under certain conditions.
- Quick Search now allows arrow navigation inside matching results when it shows all items.
- Esc button can now return a window from full screen mode.

## Version 1.2.3 (12 Dec 2017)
- Improved UI for hotkeys customization.
- Now supporting Preview as a floating window.
- Selected items now have a highlighted background.
- Added support for dragging panel tabs between left and right sides.
- Sync Panels action now supports cloning of a temporary panel.
- Improved navigation with Alt+Arrows/Shift+Alt+Arrows in controls with filenames.
- Now clicking on a selected tab of a non-active pane will activate it.
- Improved the performance of SFTP operations.
- Fixed the issue with symlinks handling during the Copy operation.
- Fixed the issue with hidden symlinks being shown on certain conditions.
- Fixed the issue with QuickLook failure when the Classic theme is selected.
- Fixed the issue with wrong timestamps after copying to an SMB mount.

## Version 1.2.2 (19 Sep 2017)
- Added a new VFS: WebDAV.
- Made some enhancements for APFS and macOS High Sierra compatibility.
- SFTP now supports changing of file attributes and creation of symbolic links.
- File operations UI has got a much clearer design.
- Added notifications support.
- Made many improvements in drag & drop functionality.
- “Copy As” file operation now focuses the resulting item.
- Progress indicator in Dock is now much easier to read.
- Show Hidden Files shortcut was changed to “Shift+Cmd+.”.
- Fixed the lack of undo/redo when doing an in-place item renaming.
- Fixed the issue with invalid item icons in virtual file systems.

## Version 1.2.1 (29 May 2017)
- Added a new VFS: Dropbox.
- Added support for mounting of network shares.
- Added the network connections management window.
- Added a customizable favorite locations list.
- “Favorites” pop-up now has a section with frequently visited locations.
- Navigation pop-ups now support a quick selection by keyboard typing.
- “Duplicate” command is now accessible via the main menu or via the Cmd+D hotkey.

## Version 1.2.0 (4 Mar 2017)
- General UI overhaul: File panels presentation was rewritten from scratch.
- File panels can now be scrolled without cursor movement.
- Added customizable file panel layouts.
- File columns can now have dynamic width.
- Added a new feature: Themes.
- Added Dark Mode support.
- Sort mode indicator in the top-left corner became a button with a pop-up options list.
- Added the file icon size option: 1x, 2x, or disabled.
- Thumbnail generation now respects HiDPI displays.
- When using Quick Search, the “Show only matching items” option is now selected by default.
- Quick Search now underscores query matches in file names.
- Improved saving and restoring of window states.
- Added cascading of new windows.
- All alert windows can now be controlled with arrow keys.
- Improved drag & drop functionality.
- Fixed the issue with Ctrl+Tab processing.
- Date Added column is now shown in Full view mode.
- Added new hotkeys to scroll the file panel without moving the cursor: Alt+Home, Alt+End, Alt+PageUp, Alt+PageDown.
- Shift+Cmd+C/Alt+Cmd+C now copies file names/paths of all selected items.
- When working with FTP, Cmd+R forces the VFS to reload a directory listing.
- Fixed stability issues with SFTP connections.
- Added support for .xz archives.
- Allowed opening of partially damaged archives.
- Added automatic encoding detection when working with archives.
- Volumes are now properly ejected after being unmounted.
- OS X 10.10 is no longer supported.

## Version 1.1.5 (30 Sep 2016)
- Now the Find Files dialog can peek into archives.
- Made various UI improvements to the Find Files dialog.
- Now Internal Viewer can be shown in a separate window.
- Added support for archive handling on any VFS (that is, in other archives, on network filesystems, etc.).
- Added a startup mode setting for external tools.
- Now the terminal shell can be customized. Three shells are supported: bash, zsh, and [t]csh.
- If the shell was terminated (via exit, ^D, etc.), NC can revive it.
- Assigned “Compress Here” to F9, and “Compress to Opposite Panel” to Shift+F9.
- Now the File Already Exists dialog treats a pressed Shift key as an automatic “Apply to All”.
- Now toolbars can be customized.
- Now consequent Ctrl+F6 hits switch the selection between the filename without the extension, the file extension, and the whole filename.
- Added a new customizable hotkey: “Invert current item selection”.
- Batch Rename: Now source items can be removed via the context menu or by using the backspace key.
- Made many other improvements concerning usability, performance, and stability.

## Version 1.1.4 (30 July 2016)
- MAS-only maintenance update.

## Version 1.1.3 (27 July 2016)
- Added External Tools integration support: Quickly open any application with a variety of parameters based on the current focus/selection/path, etc.
- Added a new option to overwrite older files during a copy or move operation.
- Now External Editors can be used with any virtual file system, and changed files will be uploaded back.
- Added the new ⇧⌘P shortcut to toggle single-pane or dual-pane mode.
- Now deleting a file with process information in PSFS (Processes List) will kill that process.
- Added access to F1 … F19 buttons regardless of system settings.
- Enabled scripting with AppleScript.
- Now in case of drag & drop within NC, it will check whether the source and target filesystems are the same. Based on that information, NC will choose between moving and copying. Of course, the keyboard modifiers (Ctrl for linking, Alt for copying, Cmd for moving) will be considered, too.
- Added new shortcuts: F9 to compress items in the target panel, and ⇧F9 to compress items in the current panel.
- Fixed the issue with unmountable volumes (for example, USB flash drives that were locked by the built-in terminal and could not be ejected).
- Built-in terminal will no longer produce error messages on USB sticks with FAT32.
- Made some improvements in the handling of symbolic links inside archives.
- Fixed some visual and stability bugs.

## Version 1.1.2 (7 June 2016)
- Changed the application’s title to Nimble Commander-Fork.
- Added basic support for editing remote files.
- Added support for lightweight search with Spotlight.
- Added the new ⌥⌘V shortcut to move item here.
- Added support for remapping the main navigation keys.
- Fixed the problem of connecting to SSH-less SFTP servers.
- Fixed the issue with changing the case when renaming folders.
- Made some improvements in the FindFiles panel’s UI.
- Made lots of other minor fixes and improvements.

## Version 1.1.1 (14 March 2016)
- Added a new editable JSON-based config.
- Added ability to save and restore file panels states.
- Now extension-based sorting follows the case-sensitivity option.
- Now file search shows the current search path.
- Added basic support for encrypted Zip archives.
- Added text selection in the terminal emulator by double- and triple-clicking.
- Added different filenames trimming options.
- Added the ^F6 shortcut to rename an item in place.
- Added the ⌥⌘↩ shortcut to open an item in opposite panel tab.
- Fixed many bugs and did many other improvements.

## Version 1.1.0 (2 December 2015)
- Added ability to display search results as a temporary file panel.
- Added ability to modify the extended attributes (xattr) with the ⌥⌘X hotkey, like usual files.
- Added copy verification with MD5 checksum checking.
- Added quick selection/deselection by extension: ⌥⌘- / ⌥⌘=.
- Added ability to work as NSFileViewer.
- Now Enter opens a file as an archive only if the file has an appropriate extension.
- Fixed many bugs and did many other improvements, including huge code refactoring.
- OS X 10.9 is no longer supported.

## Version 1.0.9 (31 August 2015)
- Added the “overlapped” built-in terminal mode.
- Added the blinking cursor in the terminal.
- Added automatic version update mechanism.
- Added navigation quick lists with ⌘1-⌘5.
- Added support for archiving folders with symlinks.
- Improved drag & drop.
- Improved stability and performance.

## Version 1.0.8 (25 June 2015)
- Added the Batch Rename feature.
- Added an option to hide a scrollbar in the terminal.
- Added the ~ shortcut to go to Home directory.
- Added the / shortcut to go to Root directory.
- Fixed window size changing after switching to terminal or viewer mode.
- Did optimizations and fixed minor bugs.

## Version 1.0.7 (28 April 2015)
- Updated the look in modern presentation mode.
- Now a network connection can have an arbitrary title.
- Now recent network connections are shown in the GoTo pop-up menu.
- Added ability to edit or remove network connections in the Connect To menu by pressing the ⇧ or ⌥ key.
- Updated the Go To Folder sheet with autocomplete.
- Added empty file creation with the ⌥⌘N hotkey.
- OS X 10.8 is no longer supported.
- Fixed bugs and did other improvements.

## Version 1.0.6 (18 February 2015)
- Added support for Zip64 and WARC archives.
- Fixed connectivity issues when using the OS X built-in SFTP server.
- Fixed bugs and did minor improvements.

## Version 1.0.5 (23 January 2015)
- Added ability to save remote connections.
- Added Russian translation.
- Added checking of Trash availability in a volume.
- Now a single backspace is treated as Go to Enclosing Folder.
- Improved stability.
- OS X 10.7 is no longer supported.

## Version 1.0.4 (12 December 2014)
- Added the admin mode (requires OS X 10.10).
- Added support for key-based SFTP authentication.
- Added the “Invert selection” hotkey: ^⌘A.
- Added more tab selection hotkeys: ⇧⌘[ and ⇧⌘].
- Fixed bugs and did other improvements.

## Version 0.6.3 (21 November 2014)
- Added support for tabs.
- Added file size display options.
- Added support for symlinks in archives.
- Improved stability and performance.

## Version 0.6.2 (27 October 2014)
- Updated the application to be compatible with OS X Yosemite.
- Added file checksum calculation.
- Added history in the Find Files sheet.
- Improved drag & drop.
- Added the “New folder” hotkey: ⇧⌘N.
- Added the “New folder with items” hotkey: ^⌘N.
- Now the space key opens preview.
- Now the bundles preview works with archives/FTP/SFTP.
- Fixed bugs.

## Version 0.6.1 (6 September 2014)
- Added support for SFTP.
- Added simplified quick search and files selecting by mask.
- Improved stability and performance.

## Version 0.6.0 (7 August 2014)
- Added support for FTP.
- Added custom filenames coloring based on filters.

## Version 0.5.9 (10 July 2014)
- Improved Unicode support in classic panel presentation and terminal emulator.
- Added ability to load the file encoding setting from the com.apple.TextEncoding extended attribute.
- Added the option to show localized filenames.
- Added keyboard shortcut editing in the Preferences window.
- Changed panel sorting hotkeys to ^⌘1-^⌘5.
- Added the “Eject volume” hotkey: ⌘E.
- Now by default QuickSearch works without key modifiers.
- Fixed minor bugs.

## Version 0.5.8 (19 June 2014)
- Added in-place files renaming by mouse click.
- Added terminal settings customization.
- Added new hotkeys for panels proportion changing: ^← / ^→ and ^⌥← / ^⌥→.

## Version 0.5.7 (25 May 2014)
- Added icons and thumbnails caching for smooth navigation.
- Added virtual file system with processes list and corresponding information.
- Fixed drag & drop of multiple files in some applications.
- Added the “Open directory in opposite panel” hotkey: ⌥↩.
- Did many stability and performance improvements.

## Version 0.5.6 (22 April 2014)
- Added support for integration of external editors, both native apps and terminal ones.
- Added Volume Information bar which displays a free space.
- Added ability to cancel opening of a big file in the internal viewer.
- Improved stability and performance.

## Version 0.5.5 (28 March 2014)
- Improved RAR archives support.
- Added calculation of all subdirectories’ sizes with the ^⇧↩ hotkey.
- Now directory contents are re-sorted by size after subdirectory size calculation.
- Added a hotkey to invert selection of the current item and move to the next one: Insert (fn↩).
- Slightly changed the look of the toolbar.
- Added the ⌥⌘T hotkey to show/hide the toolbar.
- Now a progress bar is shown in the application’s dock icon during file operations.
- Now the attention dialog opens if a problem occurs when a file operation starts.
- Now the internal viewer can also be closed with the hotkey used for opening it: ⌥F3.
- Fixed invalid coloring in terminal sessions and occasional problems with some binaries.
- Fixed many bugs and did stability improvements.

## Version 0.5.4 (28 February 2014)
- Added file search with options for filename mask, size, and contained text.
- Now toolbars can be hidden.
- Added support for the editable menu’s keyboard shortcuts via ~/Library/Application Support/Files/shortcuts.plist configuration file with defaults stored in ShortcutsDefaults.plist.

## Version 0.5.3 (9 February 2014)
- Added drag & drop support.

## Version 0.5.2 (20 January 2014)
- Added quick search options for soft/hard filtering and modifier keys.
- Fixed bugs and did minor improvements.

## Version 0.5.1 (30 December 2013)
- Added the ⌘⌫ shortcut to quickly move files to Trash.
- Added the ⌥⇧↩ shortcut to calculate directories’ sizes.
- Added the ⌥⇧⌘I shortcut to show/hide invisible files.
- Now invisible files are grayed in modern presentation mode.
- Added the Go submenu offering a set of standard folders with shortcuts.
- Added the ⇧⌘G shortcut to invoke the Go To Folder sheet.
- Added history navigation with ⌘[ and ⌘].
- Now a file panel’s Go To menu is invoked with F1 / F2 instead of ⌥F1 / ⌥F2.
- Now the Go To menu shows the same items as in Finder’s Favorites.
- Now the Go To menu items have quick-access hotkeys: 1, 2, … ,9, 0, -, =.
- Improved stability and performance.

## Version 0.5.0 (17 December 2013)
- Added a built-in terminal emulator.

## Version 0.4.4 (14 November 2013)
- Added a context menu to file panel items.
- Did minor improvements.

## Version 0.4.3 (31 October 2013)
- Added compression support: ability to archive files to the Zip format.
- Improved stability and performance.

## Version 0.4.2 (19 October 2013)
- Added the “Share” button for quick sharing of files and folders.
- Now panels proportion can be changed by dragging the splitter.
- Now QuickLook is integrated into the main window.
- Added the “Brief System Overview” pane.

## Version 0.4.1 (3 October 2013)
- Added pasteboard support: using ⌘C/⌘C to copy/paste files across the system.
- Added a hotkey to copy the currently selected entry name/path.
- Added a hotkey to go to the upper directory.
- Added an option to include other windows’ paths into the GoTo menu.
- Added the internal viewer’s search options and recent searches history.
- Implemented smooth scrolling in the internal viewer.
- Improved stability and performance.

## Version 0.4.0 (19 September 2013)
- Added archive browsing support: opening, viewing (with the internal viewer or QuickLook), and copying files from archives like from regular folders.
- Added support for the following formats: zip, tar, bz2, gz, pax, cpio, lha, ar, cab, mtree, iso, rar.
- Now the application can open archives regardless of their extension, including docx, xlsx, etc.
- Did minor performance improvements.

## Version 0.3.2 (15 August 2013)
- Added a tooltip widget for fast file searching (when typing with the ⌥ button).
- Added ability to fine-tune file copying (advanced settings).
- Added an option for numeric file sorting.
- Now the GoTo buttons display icons for folders.
- Added support for file selection by mask/wildcard.
- Now the internal text/hex viewer can save selection in the file.
- Now the size of the “..” directory can be calculated with F3, like in other cases.
- Added a volume eject/unmount button in the main window.
- Added a new preferences window with many customization options.
- Improved stability and performance.

## Version 0.3.1 (6 July 2013)
- Added support for link handling: creating symlinks and hardlinks, editing existing symlinks.
- Did lots of internal viewer enhancements: history saving, per-word and per-line selection, right shift+click handling, selection in hexadecimal mode, and more.

## Version 0.3.0 (23 June 2013)
- Added a built-in file viewer with textual and hexadecimal data presentation, capable of handling even multi-gigabyte files.
- Fixed minor bugs and did minor improvements.

## Version 0.2.0 (24 May 2013)
- Added a new presentation mode.
- Added support for Mac OS X 10.7.
- Did lots of minor improvements.

## Version 0.1.0 (1 May 2013)
-  Initial release.
