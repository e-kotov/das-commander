# Getting Started

## Introduction

Das Commander is a free dual-pane file manager for macOS. Open a folder in each panel to browse,
compare, copy, or move files without switching windows.

This guide covers Das Commander 2.11.0. See
[What's New](../WHATS_NEW.md) for the changes in each release and the
[README](../README.md#where-it-comes-from) for feature credits.

## What you can do

| Task | Where to start |
| --- | --- |
| Move around quickly | [Tabs](#tabs), [favorites](#favorites), and [Flat View](#flat-view) |
| Find files in a large folder or tree | [Quick Search](#quick-search) and [Find Files](#searching-for-files) |
| Compare and organize | [Folder comparison](#comparing-folders), [batch rename](#batch-rename), [folder size on Space](#opening-items), and [Trash](#delete--trash) |
| Work inside archives | [Save edited files](#saving-changes-into-archives), [edit the archive itself](#editing-archive-contents-experimental), or [create an archive](#compress) |
| Use remote files and tools | [Network connections](#virtual-file-systems), [terminal](#integrated-terminal), [viewer](#viewer), and [external tools](#tools) |
| Customize the app | [Themes, language, and settings import](#language--importing-settings) and [hotkeys](#hotkeys) |
| Try the latest keyboard workflows | [Unified palette and Finder reveal](#command-palette), [breadcrumbs](#header-path-bar), [detailed comparison](#comparing-folders-in-detail), [OpenSSH SFTP](#sftp-connections), and [panel command line](#command-line) |

## System Requirements

Das Commander requires an Apple Silicon Mac and macOS 13 Ventura or later.

## Installation

Download the DMG from [GitHub Releases](https://github.com/e-kotov/das-commander/releases), open
it, and drag Das Commander into Applications. You can also install it with Homebrew.

```sh
brew install --cask e-kotov/tap/das-commander
```

## Running the Application

Simply double-click on the Das Commander icon to start it.

Because builds of this fork are not notarised, macOS may block the first launch of a downloaded copy. You can allow it in `System Settings > Privacy & Security` ("Open Anyway"), or remove the quarantine attribute after verifying the release SHA-256 checksum:

```sh
xattr -dr com.apple.quarantine "/Applications/Das Commander.app"
```

## Access Permissions

Accessing certain locations on macOS requires granting permissions.
This list of protected locations includes:

- Desktop Folder
- Documents Folder
- Downloads Folder
- Removable Volumes
- Network Volumes
- iCloud Drive

To browse and manage files in these locations, grant the necessary permissions in `System Settings > Privacy & Security > Files and Folders`.
Alternatively, you can grant Das Commander Full Disk Access in `System Settings > Privacy & Security > Full Disk Access`.

## Version Differences & Builds

Das Commander is distributed as a standalone app. See [Building](Building.md) for the local
Xcode schemes.

- **Stable releases** published on [GitHub Releases](https://github.com/e-kotov/das-commander/releases) are signed with the maintainer's Apple Development certificate (team `2MC7X68AVT`) and the hardened runtime, so **Admin Mode works**. They are not notarised, so macOS prompts once on first launch. Automatic update checks (Sparkle) follow stable releases via `appcast.xml`.
- **Unsigned builds**, including locally built copies from the unsigned scheme, cannot use Admin
  Mode. See [Release.md](Release.md) for signing details.

## Admin Mode

Admin Mode lets Das Commander perform privileged filesystem operations (reading or modifying root-owned directories, changing ownership/flags, or signaling other users' processes) via a bundled `SMAppService` launchd daemon (`Contents/Library/LaunchDaemons/pro.ekotov.dascommander.PrivilegedIOHelper.plist`).

- Toggle it from the menu bar: `Das Commander > Turn Admin Mode On` / `Turn Admin Mode Off`.
- On the first activation, macOS asks you to approve **Das Commander** under `System Settings > General > Login Items & Extensions` and authenticate as an administrator.
- While Admin Mode is active, Das Commander tries direct POSIX I/O first and escalates to the privileged helper only when direct access is denied with `EACCES` or `EPERM`. This keeps files in TCC-protected folders and on removable volumes accessible using the app's own permissions without requiring Full Disk Access (grant Full Disk Access only if you need Admin Mode to touch root-restricted files inside TCC-protected locations).

## Language & Importing Settings

- **Find a setting.** Open Settings with `Cmd + ,` and type in the search field above the sidebar.
  Choose a result with `Return` or a click to open its pane and outline the option; `Esc` clears
  the search.
- **Themes.** Choose or edit themes in **Settings → Themes**, including Nord, Dracula, Solarized,
  Catppuccin, GitHub and Rosé Pine. **Revert All Themes…** resets every changed bundled theme to
  its defaults and keeps your own themes. The same pane controls automatic switching with macOS
  Light and Dark appearance.
- **Language packs.** English is bundled. **Settings → Language** can import or export JSON
  language packs. Select a pack and choose **Restart to Apply**.
  [Language pack instructions](../Tools/language-packs.md)
- **Import Settings.** **Settings → General → Import Settings** can bring over preferences, saved
  tabs, network connections, language packs, and syntax highlighting from the original Nimble Commander.
- **Default folder handler.** **Settings → General → System Integration → Open folders in Das Commander** registers Das Commander as macOS's default handler for folder-opening requests (`public.folder`) from other apps, and restores the previous handler when turned off. macOS may apply the change only after you log out.
- **Show in Finder from other apps.** **Settings → General → System Integration → Handle “Show in Finder” from other apps** sets the macOS file viewer (`NSFileViewer`) to Das Commander, so other apps reveal files in a Das Commander panel. Turning the switch off restores the previous file viewer. Both switches are off by default.

# File Panels

## Introduction
Below is a screenshot of a typical interface of Das Commander:

![Example of the interface](Help-main-ui.png)

The main window is typically split vertically between the two panels.
Sometimes these panels are called panes; both words will be used interchangeably later on.
Only one panel is active at a time, which is indicated by highlighting.
To change the active panel, you can click on the desired panel or use hotkeys:

- `Tab`: focuses on the opposite panel
- `Shift + Cmd + Left`: focuses on the left panel
- `Shift + Cmd + Right`: focuses on the right panel

The proportion between the left and right panels can be changed by either dragging a vertical separator line or by using the hotkeys `Ctrl + Opt + Left` and `Ctrl + Opt + Right`.
A panel can also be collapsed entirely so that only one is visible.
This can be achieved by dragging the splitter all the way to one side or by using the hotkey `Shift + Cmd + P`, which toggles between dual-pane and single-pane modes.

Each panel is vertically divided into three logical parts:

- Header: contains the path of the current location and the indicator of the sorting mode.
- File items: displays a list of the file items in the location of this panel.
- Footer: shows the filename of the focused item, its size and modification date, the total number of items in the panel, and the free space available on this storage.

### Header Path Bar

Click a breadcrumb in the header of a regular directory panel to
navigate directly to that location. Use its folder menu to open a subfolder.
When you click the current segment, or double-click on an empty area of the path strip, Das Commander switches to a **full-path** selection mode so the entire path can be copied quickly.
Right-clicking the path bar opens a context menu with quick actions: opening the selected location in the current tab, opening it in a new tab, and copying its path.

Click the empty area next to the breadcrumbs to type or paste a path. You can use `~` for your
home folder or enter a path relative to the current folder. Press `Return` to go there or `Esc`
to cancel.

## Navigation
Das Commander supports both mouse-based and keyboard-based navigation inside the file panel, although the keyboard is preferred.
Use a single mouse click to change the cursor position (i.e., the focused item) and scroll gestures to scroll through the contents of the file panel without changing the cursor position.
The navigation hotkeys are the following:

- `Up`: moves the cursor up
- `Down`: moves the cursor down
- `Left`: moves the cursor left
- `Right`: moves the cursor right
- `Home`: moves the cursor to the first element
- `Opt + Home`: scrolls the contents to the first element
- `End`: moves the cursor to the last element
- `Opt + End`: scrolls the contents to the last element
- `Page Up`: moves the cursor to the previous page
- `Opt + Page Up`: scrolls the contents to the previous page
- `Page Down`: moves the cursor to the next page
- `Opt + Page Down`: scrolls the contents to the next page

To navigate to a different folder inside the file panel, either double-click on it or press `Return` when the folder is focused.
To go to a parent folder, do the same with the `..` [pseudo-folder](https://en.wikipedia.org/wiki/Path_(computing)#Representations_of_paths_by_operating_system_and_shell) located at the beginning of the items.
Displaying the `..` folder is optional and can be turned off in `Preferences`.
Pressing `Backward Delete` (Backspace) or `Cmd + Up` navigates to the parent folder, regardless of the current cursor position.

Das Commander stores location history for each file panel.
Use `Cmd + [` and `Cmd + ]` or the mouse's back and forward buttons to move through that history.
Large local directories can show the first entries while the rest of the listing loads.

There are some locations that can be navigated to using hotkeys:

- `/`: Root of the filesystem
- `~` (`Shift + ~`) and `Shift + Cmd + H`: Home folder
- `Shift + Cmd + O`: Documents folder
- `Shift + Cmd + D`: Desktop folder
- `Opt + Cmd + L`: Downloads folder
- `Shift + Cmd + A`: Applications folder
- `Shift + Cmd + U`: Utilities folder
- `Opt + Cmd + P`: Processes list

To navigate to a commonly used location, you can use the Go To popup, which can be opened by pressing `F1` / `F2` or via the menu `Go > Left Panel...` / `Go > Right Panel...`.
This popup provides quick access to favorite locations, volumes, connections, and locations of other panels.
Elements of this popup have hotkeys associated with them in the order of appearance: `1`, `2`, ..., `9`, `0`, `-`, `=`.
Any text typed while the Go To popup is open will act as a filter, hiding locations that do not contain the typed text in their names.
Once you click on the selected location, the panel will navigate there and become focused if it wasn’t already.
Here is what the popup looks like:

![GoTo popup](Help-goto-popup.png)

### Find folders in the Command Palette

Press `Ctrl + Cmd + G` or choose `Go > Command Palette...`. This opens the same palette as `Cmd + P` and `Esc`. Type at least two characters of a folder name to
search macOS Spotlight's index, including folders you have never opened in Das Commander. Favorites, panel
history and frequently visited folders appear immediately. Indexed results appear in their own section.
Use the arrow keys and Return to open a folder, or Escape to close the palette.

Type an explicit path such as `~/Projects`, `/tmp` or `../reports` to navigate directly. Paths follow the
active panel's filesystem, so you can also type a path on a connected server. Spotlight results come from
indexed local volumes. Use a typed path for folders outside that index.

The palette uses Spotlight's existing metadata without scanning folders. Access or authentication may be
requested when you open a result.

To navigate to an arbitrary location on the filesystem, you can use the Go To Folder dialog opened by `Shift + Cmd + G` or through the menu `Go > Go To Folder...`.
In this dialog, you can type any path, and after clicking the Go button Das Commander will navigate to the specified folder.
Below is the view of this dialog box:

![GoTo dialog](Help-goto-dialog.png)

If the cursor is currently pointing to a file that is a symbolic link, the `Cmd + Right` hotkey (`Go > Follow Symlink`) can be used to navigate to the location the symlink points to.

### Command Line
A command line in the style of Total Commander sits below the panels.
It works on the active panel, whose folder is shown in front of it, e.g. `~/Documents>`.
Press `Ctrl + Cmd + L` or select `View > Focus Command Line` to type into it; `View > Hide Command Line` hides it in all windows and `View > Show Command Line` brings it back.
Typing in a panel still starts a quick search; the command line only gets what you type after you've moved the focus into it.

Press `Return` to carry out the line:

- A path, or `cd` followed by a path, sends the active panel there. Paths can be absolute (`/usr/local`), start in the home folder (`~/Downloads`), or be relative to the panel's folder (`src`, `../docs`, `..`). `cd` alone goes to the home folder, `cd..` works like `cd ..`. Paths with spaces can be typed as they are, in quotes, or with `\ ` as in a shell.
- A path to a file opens its folder with the cursor on the file.
- If the path doesn't exist, Das Commander beeps and says so next to the command line; the text stays so that you can correct it.
- Prefix a shell command with `!`. Try `!pwd` to print the panel's folder, or `!git status` in a
  Git checkout. Das Commander looks for an idle terminal below the panels, in the opposite panel,
  or in the full window, in that order. If it starts a terminal, it waits for the first prompt.
  Use the [terminal shortcuts](#integrated-terminal) to give the shell focus.
- The command bar refuses to send a command if bytes typed during a running program or a multi-line paste could still be queued. Press `Ctrl + C` at the terminal's idle prompt to clear the line before retrying. Text the shell puts back at its prompt by itself, for example with zsh's `push-line` (`Esc Q`) or `print -z`, can still be present. Press `Ctrl + C` at the prompt before using the command bar after those commands.
- If the terminal is in another folder, the command is sent as `\builtin \cd -- '<folder>' && \builtin \eval -- '<command>'`, so that nothing of it runs if the folder can't be entered, and the shell's own `cd` and `eval` are used even if you have aliases (including zsh's global aliases) or functions with these names. A terminal running tcsh can't do this safely, so with tcsh the command runs only if the terminal is already in the panel's folder.
- Commands and folders with line breaks, tabs or other control characters are refused, so a pasted multi-line text can't run several commands. Commands are limited to 1000 bytes.

After a path or a command was carried out, the command line is cleared and the focus returns to the panel.
`Escape` clears the command line and returns the focus to the panel, like in Total Commander.
`Up` and `Down` walk through the lines entered before; the last 50 are kept between launches and are shared by all windows. Like in a shell with `HISTCONTROL=ignorespace`, a line that starts with a space is not remembered, e.g. ` !export TOKEN=...`. This concerns only Das Commander's own list: the command is typed into the shell without the leading space, so the shell's history (e.g. `~/.zsh_history`) may still record it.

When the panel shows an archive or a server (FTP, SFTP, WebDAV and so on), relative paths and `..` move inside it, and absolute paths are looked up there first and then on your Mac, so `/Users` leaves an archive. `~` always means your home folder on the Mac. `..` at the top of an archive stays there; use `Backspace` to leave the archive.
Commands run only in folders on your Mac, not when the panel shows an archive, a server or search results, because the command would otherwise run in a different folder than the one you see.
Tab completion of paths isn't available yet.

## Opening Items
The `Return` key does more than just navigate into folders.
The action performed when you press `Return` depends on the type of item:

- For regular folders, it navigates into them.
- For archive files, it opens the archive and takes you to its root directory.
- For all other items (including executable scripts), the default macOS association is used to open them. To run an executable inside the built-in terminal emulator, use `File > Execute in Terminal` (also available in the context menu and the Command Palette).

If you need to open an archive with a non-standard extension (`.xlsx`, `.pak`, etc.), you can force Das Commander to navigate into it instead of opening the item with an external application by using the `Cmd + Down` hotkey or the `Go > Into Folder` menu item.

The `Shift + Return` hotkey opens an item in macOS using its default association, regardless of the item type.

To open an item outside of Das Commander using a specific application, select the application from the `Open With` menu, which is available in the context menu or the `File` menu.

The `Space` key opens and closes the built-in **Viewer** for the focused item.
On a regular folder, where viewing isn't useful, it calculates the size of the folder instead, the same as `Shift + Opt + Return` does: of the selected folders if there are any, otherwise of the focused one.
Packages, such as applications, and files, such as archives, are still opened in the Viewer.
Standalone macOS **Quick Look** stays available via `Cmd + Y` (`Command > Quick Look`).
This can be turned off with the `filePanel.general.spaceCalculatesFolderSize` setting in the configuration file.

### Open With in the Command Palette
Open the [Command Palette](#command-palette) from a file panel. **Open With** suggests the default app
for a local item and apps you have used recently. Type an app name, then press
`Return` to open the selected items with it. If nothing is selected, the app opens the item under the cursor.

The application you pick is remembered and appears among the suggestions next time.
Focus `..` in a local folder to open its parent in Finder or another app. If files are
selected, the palette uses the selection. Right-click `..` to act on the parent directly.
Clearing a quick search or closing Quick Look takes precedence over opening the palette with `Esc`.

Press `Ctrl + Cmd + P` to open the palette on the local folder displayed in the active
panel. Type an app name, **Open in Finder**, or **Copy Path**. In an open palette,
press the same shortcut, `Cmd + Left` or `Cmd + Right`, or use **Selection** and
**Panel Folder** to switch targets while keeping your search. If the cursor is on `..`, **Parent Folder** is the other
target. The picker shows the name of the item or folder it will act on.

## Panel Management
You can swap the contents of the left and right panels using the `Cmd + U` hotkey or the menu item `View > Swap Panels`.
This operation also transfers the focus to the opposite panel.  
To sync the contents of the opposite panel with the contents of the current panel, you can use the `Opt + Cmd + U` hotkey or the menu item `View > Sync Panels`.  
In most cases, Das Commander will automatically refresh the contents of the file panel whenever the underlying part of the filesystem changes.
Sometimes, however, it's not possible to automatically detect these changes.
In such cases, the panel can be manually refreshed using the `Cmd + R` hotkey or the menu item `View > Refresh`.

The two panels in a Das Commander window normally have the same width.
If needed, this proportion can be changed by either dragging the splitter located between them or by using the `Ctrl + Opt + Left` / `Ctrl + Opt + Right` hotkeys.
Here is an example of panels with different widths:

![Panels proportion](Help-panel-proportion.png)

A panel can be collapsed entirely, turning the UI into single-pane mode.
This can also be done via the `Shift + Cmd + P` hotkey or the `View > Switch Dual/Single Pane` menu item.
To return to dual-pane mode, expand the collapsed panel the same way it was previously collapsed, or press `Shift + Cmd + P` again.
The following screenshot provides an example of how single-pane mode looks:

![Single-pane mode](Help-panel-collapsed.png)

### Navigation Sidebar and Volumes

Choose **View → Show Navigation Sidebar** to access favorites, frequent locations, and workspaces.
Control-click **Workspaces** and choose **Save Current Workspace…** to save both panels’ tabs.
Open that workspace later to restore the tabs in a new window. Control-click a saved workspace to
rename it or move it up or down.

Expand folders under **Home** or **Computer** in the sidebar's folder tree, and double-click one to
open it in the focused panel. The sidebar remembers which folders you expanded.

Choose **View → Show Volumes Bar** for shortcuts to mounted volumes above each file panel.

### File Collector

Choose **View → Show File Collector** (`Shift + Cmd + B`) to see your collections. With files
selected, use **File → Add to File Collector** (`Shift + Cmd + K`) to add them to the collection
in the opposite panel. You can also drag files to the shelf. Collections store references, so
collecting a file leaves it in its original location.

In the shelf, press `Return` to open the selected reference, `Space` for Quick Look, or
`Shift + Return` to reveal it in the opposite panel. Supported archives open as folders.

## Selection
Das Commander follows the UX of orthodox file managers and diverges from the typical macOS UX when it comes to item selection.
It treats item selection and cursor position separately, which means moving the cursor does not change the selection of items in the panel.
Below is an example of a panel with some selected items and the cursor focused on an item that is not selected:

![Items selection](Help-panel-selection.png)

There are numerous ways to manipulate the item selection using the keyboard or mouse in Das Commander:

- `Cmd + A`: selects all items.
- `Opt + Cmd + A`: deselects all items.
- `Ctrl + Cmd + A`: inverts the selection.
- `Shift + Up` / `Shift + Down`: inverts the selection of the currently focused item before moving the cursor. The behaviour (selection or deselection) is determined when the `Shift` key is pressed and persists while it is held down.
- `Shift + Cursor Movement`: changes the selection within the range starting at the current cursor position and ending at the new cursor position. The selection is inverted depending on the state of the initially focused item: if it was not selected, the entire range will be selected; if it was already selected, the whole range will be deselected.
- `Enter` (numeric keypad `Enter` or `Fn + Return`, distinct from `Return`): inverts the selection of the currently focused item and moves the cursor to the next item.
- `Cmd + Click`: inverts the selection of the clicked item.
- `Cmd + =`: selects all items with a filename matching the specified file mask or regular expression.
- `Cmd + -`: deselects all items with a filename matching the specified file mask or regular expression.
- `Opt + Cmd + =`: selects all items with the same extension as the currently focused item.
- `Opt + Cmd + -`: deselects all items with the same extension as the currently focused item.

### Comparing Folders
`Shift + F2` or the `Edit > Compare Folders` menu item compares the folders shown in the two panels and selects the items that differ, so they can be copied to the other side, like "Compare directories" in Total Commander:

- An item that exists only in one of the panels is selected.
- Of two files with different modification dates, the newer one is selected.
- Two files with the same modification date but different sizes are both selected.
- Files with the same name, size and modification date are considered the same, their contents are not compared. Dates that differ by up to 2 seconds are considered the same, since some file systems like FAT store them with this precision.
- Folders that exist in both panels are not compared.

The comparison replaces the current selection in both panels. If there are no differences, Das Commander says so.

### Comparing Folders in Detail
`Shift + Alt + F2` or `Edit > Compare Folders in Detail…` compares the two
folder trees and lists the differences in a separate window.

- items that exist on one side only (a folder on one side only is listed once, without its contents);
- the newer of two files, files of the same date but different size, and, with `Also compare contents of files with equal date and size`, files whose bytes differ;
- symlinks pointing to different targets (symlinks are never followed), and items of different kinds, e.g. a file on one side and a folder on the other;
- name clashes: on a case-sensitive side, two items whose names differ only in case can't be matched with the other side;
- folders that could not be read; the comparison goes on with the rest.

Names are matched the way macOS does: `Report.txt` and `report.txt` are the same item when either side ignores case, and accented letters match whether they are stored composed or decomposed.

`Copy to Right →` copies items that are missing on the right, newer on the left, or of the same date but different size, contents or link target. `← Copy to Left` does the opposite. `Sync Both Ways` copies only missing and newer items, each in its own direction. The buttons act on the selected rows, or on all listed rows if none is selected, and ask for confirmation first. Before copying, Das Commander reads the folders involved again: if an item to copy is gone or has changed, or something appeared where a missing item would go, nothing is copied and you are asked to compare again. A newer file only replaces an older one, and for files of the same date and for changed links you are asked. The copies run one after another. Each job checks its source and destination again when it starts. A changed item or a folder replaced by a symlink stops the remaining jobs. Stopping a copy also stops the rest. Items newer on the other side, items of different kinds, name clashes, unreadable items, special files, and pairs whose names differ only in case or Unicode form are never copied. The comparison runs again when the copying has finished. A folder can't be compared with a folder inside it.

The quick `Compare Folders` above stays available; both commands can be given other shortcuts in Settings > Hotkeys.

### Synchronizing Folders
`Edit > Synchronize Folders…` opens the same comparison as a synchronization window, like "Synchronize directories" in Total Commander. It has no default shortcut; you can give it one in Settings > Hotkeys.

Besides the options of the detailed comparison, it can ignore dates, so that files of the same size are treated as the same (or compared by their contents, if that option is on), and leave out subfolders, so that only the files directly in the two folders are compared and folders are left out. The `Action` column shows what will happen to each item in the chosen direction:

- `Left → Right` makes the right side like the left: items missing on the right are copied, a newer file on the left replaces the older one, and a file on the right that is newer or differs otherwise is replaced only after you are asked.
- `Right → Left` does the same the other way.
- `Both ways, newer wins` copies missing items to the other side and the newer of two files over the older one, like `Sync Both Ways`. Files that differ without a newer side are left alone.

`Synchronize…` acts on the selected rows, or on all listed rows if none is selected. It first shows how many items go each way, how many will ask before replacing, and how many are kept or left alone. The copies then go through the same checks and queue as the copy buttons above. Synchronize Folders never deletes anything: items that exist only on the target are kept. Items of different kinds, name clashes, unreadable items, special files, and pairs whose names differ only in case or Unicode form are never copied. A folder can't be synchronized with a folder inside it.

## Sorting Modes
Das Commander offers various ways to organize items in a folder.
You can sort the items in ascending or descending order based on the following properties:

- Name
- Extension
- Size
- Modified Time
- Created Time
- Added Time
- Accessed Time

A letter indicator in the top-left corner of the file panel shows the current sorting criteria:

| Indicator | Criteria      | Order      | Example         |
| --------- | ------------- | ---------- | --------------- |
| `n`       | Name          | Ascending  | a ... z         |
| `N`       | Name          | Descending | z ... a         |
| `e`       | Extension     | Ascending  | csv ... zip     |
| `E`       | Extension     | Descending | zip ... csv     |
| `s`       | Size          | Descending | 10 MB ... 1 MB  |
| `S`       | Size          | Ascending  | 1 MB ... 10 MB  |
| `m`       | Modified Time | Descending | 20:43 ... 18:15 |
| `M`       | Modified Time | Ascending  | 18:15 ... 20:43 |
| `b`       | Created Time  | Descending | 20:43 ... 18:15 |
| `B`       | Created Time  | Ascending  | 18:15 ... 20:43 |
| `a`       | Added Time    | Descending | 20:43 ... 18:15 |
| `A`       | Added Time    | Ascending  | 18:15 ... 20:43 |
| `x`       | Accessed Time | Descending | 20:43 ... 18:15 |
| `X`       | Accessed Time | Ascending  | 18:15 ... 20:43 |

This is an example of the sorting pop-up menu shown after clicking on the sorting indicator:

![Sorting pop-up](Help-panel-sorting.png)

You can change the sorting order by clicking on the indicator and selecting a new option in the pop-up menu, by using the menu `View > Sorting`, by clicking the column headers in List View mode, or via the following hotkeys:

- `Ctrl + Cmd + 1`: Sort by Name.
- `Ctrl + Cmd + 2`: Sort by Extension.
- `Ctrl + Cmd + 3`: Sort by Modified Time.
- `Ctrl + Cmd + 4`: Sort by Size.
- `Ctrl + Cmd + 5`: Sort by Creation Time.
- `Ctrl + Cmd + 6`: Sort by Added Time.
- `Ctrl + Cmd + 7`: Sort by Accessed Time.

When changing the sorting order via hotkeys or the menu, the behavior depends on the previous sorting order.
If the criteria are different, it will switch to the selected criteria with its default order (as shown in the table above).
Selecting the same sorting criteria again will toggle the order between ascending and descending.

Das Commander also provides customization options to fine-tune sorting:

- `Separate Folders from Files` places all folders before any regular files.
- `Extensionless Folders` forces extension-based sorting to treat any folder as if it doesn't have an extension.
- `Comparison` affects how filenames are compared when determining the order:
  - `Natural`: takes into account locale-specific collation rules and treats digits as numbers. This is the same ordering used by Finder and approximately follows the [Unicode collation algorithm](https://en.wikipedia.org/wiki/Unicode_collation_algorithm). The slowest of the three.
  - `Case-Insensitive`: a Unicode-based comparison that ignores the case of letters in filenames.
  - `Case-Sensitive`: a simple Unicode-based comparison that compares characters one by one without transformations. The fastest of the three.

## Hidden Items
In Das Commander, items are considered hidden if their filenames begin with a dot (`"."`) or if they have the hidden file attribute (`UF_HIDDEN`) set.
The special parent folder entry (`".."`) is never treated as hidden.
By default, hidden items are not shown in the file panels.
You can toggle their visibility using the `Shift + Cmd + .` hotkey or by selecting `View > Show Hidden Files` from the menu.

## Quick Search
Das Commander offers a fast way to locate a file in a folder by typing a few letters from its name.
This keyboard-based navigation is called Quick Search.
It's highly customizable and can behave differently based on your settings, but at its core, the idea is simple: any keyboard input can be used to filter folder items.
To remove the filtering, press the `Esc` key to clear the search query.

Quick Search underscores the items with matching filenames and offers two ways to handle non-matching items: either continue showing them or hide them from the listing.
This behavior can be changed in `Settings > File Panels > Quick Search > When searching`: `Show all items` or `Show only matching items`.
The following screenshot shows how Quick Search filters out all items except the two that match the input query `'color'`:

![Quick search](Help-panel-quicksearch.png)

An optional key modifier can be specified so that only keypresses with the chosen modifier will be registered as input for Quick Search.
There are 5 options for the modifier in `Settings > File Panels > Quick Search > Key modifier`:

- `Opt`
- `Ctrl + Opt`
- `Shift + Opt`
- `No modifier` (default)
- `Disabled` (turns off Quick Search altogether)

The input query can be interpreted in different ways.
Choose a match mode in `Settings > File Panels > Quick Search > Where to search`.

- `Fuzzy`: letters from the input query must appear anywhere in the filename, in the same order.
- `Anywhere` (default): the input query must appear as a whole anywhere in the filename.
- `Beginning`: the filename must start with the input query.
- `Ending`: the filename must end with the input query.
- `Beginning or ending`: the filename must start or end with the input query.
- `Regex`: interprets the query as a regular expression. For example, `\.pdf$` matches names
  ending in `.pdf`.

The literal matching modes also support pinyin initials for Chinese characters in filenames.

When filtered-out items are configured to still be shown, and a key modifier is set, it can be used to lock navigation within the matching files.
Using normal keyboard navigation (Arrows, Home, End, etc.) while holding the modifier will restrict the cursor movement to only the matching files.

## View Modes
Das Commander can display the contents of a panel in four modes: Brief, List, Gallery, and Columns.

- Brief mode shows only basic item information, such as the filename, icon, and tag colors, and arranges the items in consecutive columns.
  This allows more items to fit on the screen and enables the cursor to move both vertically and horizontally.
- List mode displays panel items in a table format, where each row represents a single item and each column represents an attribute.
  This mode allows only vertical cursor movement.
- Gallery mode displays items horizontally as labeled icons at the bottom of the panel, along with an interactive Quick Look preview of the currently focused item.
- Columns mode works like Finder's column view: the enclosing folders are shown as columns on the left and the contents of the folder under the cursor on the right.
  `Right` enters a folder and `Left` goes back up; a click in another column navigates there. Swipe sideways on the trackpad, or Shift-scroll, to see earlier columns.
  On FTP, SFTP and WebDAV connections the columns fill as you open folders, without loading folders in advance.

The screenshot below shows how the same folder, `/usr/bin`, is displayed in Brief and List modes:

![Brief and List modes](Help-panel-modes.png)

This screenshot shows Gallery mode with the other panel collapsed:

![Gallery mode](Help-panel-gallery.png)

By default, Das Commander has 6 preconfigured modes, which you can switch using the `View > View Mode` menu or via the hotkeys listed below:

- `Ctrl + 1` - `Short`: a Brief mode that shows 3 equal-sized columns per panel.
- `Ctrl + 2` - `Medium`: a Brief mode that uses dynamically sized columns depending on the widths of filenames.
- `Ctrl + 3` - `Full`: a List mode that shows filename, size, date created, date modified, and date added.
- `Ctrl + 4` - `Wide`: a List mode that shows two columns: filename and size.
- `Ctrl + 5` - `Gallery`: a Gallery mode that shows icons and uses two lines to display filenames.
- `Ctrl + 6` - `Columns`: shows the enclosing folders on the left and the selected folder's contents on the right.

You can fine-tune, rearrange, and add up to 10 custom panel layouts in `Settings > File Panels > Layouts`. Each of
the ten slots can use any layout type: Short, List, Gallery or Columns, or be turned off.

## Expandable Folders

Turn on `View > Expandable Folders` (`Opt + Cmd + E`) to open folders in place in List layouts,
like Finder's list view. `Right` expands the folder under the cursor and `Left` collapses it;
`Opt + Right` also expands all its subfolders and `Opt + Left` collapses the folder you are in.
Copy, move, paste and new folders keep using the panel's own folder.

## Flat View

Flat View lists everything underneath the current directory — files and folders from all levels — in a single panel, instead of showing just the immediate children. It is handy for working with a deep folder tree without jumping in and out of directories.

Toggle it with `View > Flat View` or the `Opt + Cmd + B` hotkey. The path bar shows the root of
the flattened view. Toggle it off or navigate away to return to a regular listing. The scan lists
directory symlinks without following them and skips nested cloud storage directories by default.
Open Flat View inside a cloud folder to scan it directly. The scan also caps the number of items
for very large trees.

## Quick Lists
Quick Lists is another mechanism in Das Commander for accessing specific locations with minimal keypresses, tailored for keyboard use.
It is similar to the Go To popup but provides more locations and does not mix different types of locations.
A Quick List popup is shown inside the focused panel, and its content can depend on the panel itself.
There are 6 kinds of Quick Lists, accessible via `Go > Quick Lists` or the hotkeys below:

- `Cmd + 1` - `Parent Folders`: a list of parent folders up to the root of the filesystem.
- `Cmd + 2` - `History`: a history of recent locations visited in this panel.
- `Cmd + 3` - `Favorites`: favorite and frequently visited locations.
- `Cmd + 4` - `Volumes`: currently attached system volumes.
- `Cmd + 5` - `Connections`: network locations that Das Commander can connect to. Clicking on a connection establishes it and navigates the panel to the default location on that remote resource.
- `Cmd + 6` - `Tags`: a list of known file tags. Clicking on a tag shows all items with the selected tag in the panel.

This screenshot shows a `Volumes` Quick List:

![Quick List](Help-panel-quicklist.png)

## Command Palette
Press `Cmd + P`, `Ctrl + Cmd + G`, or `Esc` while working in a file panel. All three shortcuts
open the same palette for commands, apps for the current selection, and folders. Set the aliases in
**Settings → Hotkeys**. Spotlight results appear under **Indexed Folders**. Enter an explicit
path to jump directly to a folder.

- Type `sort ext` to find **Sort by Extension**, an app name to open the selected files with it, or a favorite folder name to switch the panel to that folder.
- **Best Match** appears first when a result's name matches exactly or you recently chose a result
  for the same search. For example, search for `re` and choose **Reveal in Finder**. The next time
  you type `re` with a local item focused, you can press `Return` to reveal it. Search choices are
  saved on this Mac and can influence results for up to 30 days.
- `Up` and `Down` move through results, `Return` runs the selected result, and `Esc` closes the palette.
- `Cmd + Down` and `Cmd + Up` jump to the first result of the next or previous section, for example
  from **Open With** to **Favorites**. `Shift + Cmd + Down` and `Shift + Cmd + Up` go to the last
  or first result of the current section, and on to the next or previous section when pressed again.
- While the palette is open, other app shortcuts don't reach the file panel behind it, so for example
  `Cmd + Backspace` or `F8` can't move the selected files to the Trash. Text editing keys such as
  `Cmd + Backspace`, `Option + Backspace`, `Cmd + A`, `Cmd + C`, `Cmd + V` and `Cmd + Z` edit the search,
  and other `Cmd` shortcuts, including `Cmd + Q` and `Cmd + W`, as well as `Ctrl + Return`,
  `Ctrl + Tab` and `Ctrl + Option` shortcuts, do nothing until you close the palette.
- The row under the search field shows the palette's own shortcuts. Change them in
  **Settings → Hotkeys** under **Command Palette**. These shortcuts need `Cmd` or `Ctrl`, or a key
  that doesn't type text, such as an arrow or function key, so typing in the search keeps working.
- The palette shows menu paths and shortcuts. Unavailable commands appear in gray.
- **Reveal in Finder** selects local items in Finder, including the parent folder when you act on
  `..`. It also appears in the right-click menu. In remote folders and archives, `..` remains
  available for navigation and both shortcuts still open the palette.


## Tabs
File panels support a tabbed interface, allowing multiple locations to be opened simultaneously on either the left or right pane.
The tab bar appears automatically if more than one tab is open in a pane, and can also be forced to always show via `View > Show/Hide Tab Bar` or the `Shift + Cmd + T` hotkey.
The screenshot below shows Das Commander's window with two tabs in the left pane and three tabs in the right pane:

![Tabbed Interface](Help-panel-tabs.png)

A new tab can be opened in several ways:

- Menu `File > New Tab` or `Cmd + T` creates a new tab with the same location.
- Clicking the `+` button next to the tab bar. A long click or right-click displays a list of recently closed locations.
- Pressing `Shift + Cmd + R` restores the last closed tab and activates it.
- `Opt + Cmd + Return` reveals the currently focused item in a new tab on the opposite pane.
- **Reveal in Das Commander** and **Open Folder in Das Commander** in Finder's `Services` menu open a
  new tab in the pane you used last in the front window that shows file panels, and so do files
  dropped on the Dock icon and `open -a "Das Commander" <path>`. Windows showing the full-window
  terminal or the viewer are skipped; with no such window, a new one opens. Change this in
  **Settings → General → Reveal from other apps in**: **Current Tab** reuses the tab, and
  **New Window** opens a window.

When the tab bar fills up, scroll it or use **All Tabs** to jump to a tab. Tabs with the same
name show their parent paths in the menu.

Right-click a tab and choose **Lock Tab Location** to keep its folder in that tab, also after a
restart. Navigating away from a locked folder opens another tab on the same side. If the folder was
unavailable when the tab opened, use Refresh to try it again.

To switch the active tab, use these hotkeys:

- `Shift + Cmd + ]` or `Ctrl + Tab` to switch to the next tab.
- `Shift + Cmd + [` or `Ctrl + Shift + Tab` to switch to the previous tab.
- The `File Panels > Show Tab №1..№10` hotkeys can be assigned in `Preferences > Hotkeys` to activate a specific tab.

To close tabs:

- `Cmd + W` - closes the current tab.
- `Opt + Cmd + W` - closes all other tabs.

Enable window restoration in macOS to bring back your panels and saved tabs when you quit and
reopen Das Commander. See [window restoration](#frequently-asked-questions).

## Favorites
Favorites is a list of frequently accessed locations, similar to those in other software. Das Commander provides quick access to these locations through:

- The `Go > Favorites` menu.
- Go To popups (`F1` / `F2`).
- The Favorites quick list (`Cmd + 3`).

You can manage the list of favorite locations in the Favorites window, opened via `Go > Favorites > Manage Favorites...` or `Ctrl + Cmd + B`.
To add a directory to the list, click the `+` button in this window and select a path from the drop-down list, or press `Cmd + B` (`File > Add to Favorites`).
Use the `-` button in the Favorites window to remove a location, or reset the list to the default set of locations.
A favorite location can represent any path available in the macOS filesystem or any virtual filesystem supported by Das Commander, such as network filesystems, archive contents, file extended attributes, or the process list.

This screenshot shows the `Favorites` window:

![Favorites Window](Help-panel-favorites.png)

## Searching for Files
To recursively search for filesystem items that meet specific criteria, use the `Find Files` dialog. Press `Cmd + F` or select `File > Find...` to open it.

![Find Files](Help-panel-findfiles.png)

This dialog allows you to search for files based on:

- **Filename Matching**: search for files whose names match a specified pattern. Both file masks and regular expressions are supported.
- **Content Search**: find files containing or not containing specific text. You can customize case sensitivity, whole-word matching, and text encoding.
- **File Size**: search for files smaller than, equal to, or larger than a specified size.

Supported local searches run in parallel. You can also choose **Look in archives** to search
inside archives. Searches on servers, inside archives, or with options that need the general
search engine use the virtual filesystem.

Once files are found, you can:

- Quickly view a selected file with the built-in viewer while keeping the dialog open.
- Navigate to a selected item in the file panel, which closes the dialog automatically.
- Reveal all found items in a temporary file panel (`Panelize`) for further actions, closing the dialog in the process.

# Operations

## Introduction
Das Commander executes file operations in the background whenever possible to ensure the user interface remains responsive.
Most operations are tied to the window where they originated, allowing you to monitor progress and pause or cancel as needed.
When file operations are in progress, they are displayed in the central part of the window, just above the file panels:

![File Operations](Help-file-operations.png)

## Undo and Redo

Open **Edit → Undo History…** to see which file operations you can reverse. History covers
supported local operations, including regular-file copies, moves within one volume, batch renames,
Move to Trash, and New Folder. If a destination is already occupied, Undo and Redo stop before
replacing it. Copy Undo requires a recoverable Trash and verification of the created copy. Renames
that require Admin Mode and folder creations whose permissions require direct creation do not
appear in history.

## Copy
You can initiate copying filesystem items in several ways:

- Using `F5` or `Command > Copy To...`: opens the Copy dialog, where you can choose the destination (defaulting to the opposite panel), select which file attributes to retain, and decide whether to verify the copy (using SHA-256).
- Using `Shift + F5` or `Command > Copy As...`: pre-fills the dialog with the original item's name, allowing you to quickly duplicate the item with a new name.
- Using `Cmd + V`: if the pasteboard currently holds a filesystem path, copies that item into the active panel's folder.
- Dragging items with the mouse while holding `Opt`: copies the selected item(s) to the destination.

On supported APFS volumes, Das Commander can clone files when copying within the same volume.

## Duplicate
Pressing `Cmd + D` or selecting `File > Duplicate` duplicates the selected item(s) in the active panel within their current folder.

## Move
To move items from one location to another:

- Using `F6` or `Command > Rename/Move To...`: opens the Move dialog. Similar to copying, it lets you select which file attributes to preserve when moving across filesystems and whether to verify the result (using SHA-256).
- Using `Shift + F6` or `Command > Rename/Move As...`: pre-fills the dialog with the original item's name to quickly rename or move into a subfolder.
- Using `Opt + Cmd + V`: moves the item(s) currently on the pasteboard into the active panel's folder.
- Dragging items with the mouse: moves the selected item(s) to the destination. Hold `Shift` during a drag over a panel to shield subfolder rows so the drop always lands in the panel's current folder.

## Rename
To quickly rename an item in place, single-click its filename or press `Ctrl + F6` (`Command > Rename In Place`).

## Batch Rename
Das Commander allows you to rename multiple items at once by applying a rename pattern. Select the items you want to rename, then press `Ctrl + M` or choose `Command > Batch Rename...`:

![Batch Rename](Help-batch-rename.png)

The renaming process consists of three steps:

  1. Decomposing the original filename and constructing a new one by combining a sequence of placeholders.
  2. (Optional) Searching and replacing parts of the filename.
  3. (Optional) Transforming the letter case.

The placeholders mini-language includes the following elements:

  - Based on the original filename:
    - `[N]`: file name without extension (e.g., `example.txt` → `example`).
    - `[E]`: file extension (e.g., `example.txt` → `txt`).
    - `[A]`: full filename (e.g., `example.txt` → `example.txt`).
    - `[P]`: parent folder name (e.g., `Parent/example.txt` → `Parent`).
    - `[G]`: grandparent folder name (e.g., `Grandparent/Parent/example.txt` → `Grandparent`).
    - All these placeholders support substring slicing:
      - `[Nx]`: the **x**th character of the string.  
        `example.txt → [N4] → m`
      - `[Nx-y]`: characters from the **x**th to the **y**th position.  
        `example.txt → [N2-4] → xam`
      - `[Nx,y]`: **y** characters starting from the **x**th position.  
        `example.txt → [N5,2] → pl`
      - `[Nx-]`: characters starting from the **x**th position to the end.  
        `example.txt → [N5-] → ple`
      - `[N0x-y]`: characters from the **x**th to the **y**th position, padded with zeros.  
        `example.txt → [N05-10] → 000ple`
      - `[N x-y]`: characters from the **x**th to the **y**th position, padded with spaces.  
        `example.txt → [N 5-10] → ␣␣␣ple`
      - `[N-x,y]`: **y** characters starting from the **x**th-last position.  
        `example.txt → [N-5,3] → amp`
      - `[N-x-y]`: characters from the **x**th-last to the **y**th-last position.  
        `example.txt → [N-5-2] → ampl`
      - `[Nx--y]`: characters from the **x**th to the **y**th-last position.  
        `example.txt → [N2--2] → xampl`
      - `[N-x-]`: characters starting from the **x**th-last position to the end.  
        `example.txt → [N-4-] → mple`
  - Based on the file's modification time:
    - `[d]`: localized date (e.g., `07-12-2024`).
    - `[Y]`: year in 4-digit format (e.g., `2024`).
    - `[y]`: year in 2-digit format (e.g., `24`).
    - `[M]`: month in 2-digit format (e.g., `12`).
    - `[D]`: day in 2-digit format (e.g., `07`).
    - `[t]`: localized time (e.g., `13.58`).
    - `[h]`: hours in 2-digit, 24-hour format (e.g., `13`).
    - `[m]`: minutes in 2-digit format (e.g., `58`).
    - `[s]`: seconds in 2-digit format (e.g., `43`).
  - Based on the counter settings:
    - `[C]`: default counter; all settings are taken from the dialog.  
      `[C] → 1, 2, 3, 4, 5...`
    - `[Cx]`: counter starting at **x**.  
      `[C5] → 5, 6, 7, 8, 9...`
    - `[Cx+y]`: counter starting at **x** and incrementing by **y**.  
      `[C5+5] → 5, 10, 15, 20, 25...`
    - `[Cx+y/z]`: counter starting at **x**, incrementing by **y**, and grouping every **z** items.  
      `[C5+5/2] → 5, 5, 10, 10, 15...`
    - `[Cx+y/z:w]`: counter starting at **x**, incrementing by **y**, grouping every **z** items, and padding to **w** digits.  
      `[C5+5/2:3] → 005, 005, 010, 010, 015...`
    - Custom settings are optional and can be omitted. For instance, `[C:w]` or `[C+y:w]` are valid.
  - Capitalization commands:
    - `[U]`: converts the following text to UPPERCASE.
    - `[L]`: converts the following text to lowercase.
    - `[F]`: capitalizes the first letter of each word in the following text.
    - `[n]`: resets capitalization; the following text retains its original case.
  - Other placeholders:
    - `[[`: inserts an opening square bracket (`[`).
    - `]]`: inserts a closing square bracket (`]`).

The Rename Dialog provides a live preview of how the renamed list of files will look.
No renaming takes place until you click `OK` or press `Cmd + Return`.

## Delete & Trash
Das Commander lets you move items to the Trash or delete them permanently:

- Press `Cmd + Backward Delete` (`Command > Move To Trash`) to move selected items to the Trash. If the current volume doesn't support a Trash folder, a Delete confirmation dialog appears instead.
- Press `F8` (`Command > Delete...`) or `Shift + F8` (`Command > Delete Permanently...`) to open the Delete dialog, where the default action differs between moving to Trash and permanent deletion. In context menus, holding `Opt` reveals **Delete Permanently** highlighted in red.
- Open `Go > Trash` to browse the Trash for your volumes. Select items and choose
  `Command > Put Back` to restore them. Use the macOS Trash to empty it.

## Create Folder
There are two ways to create a folder in Das Commander:

- Using `F7` (`Command > Create Directory...`): opens the Create Directory dialog, where you can specify the folder name (including nested paths such as `New 1/New 2/New 3`) before creating it. Use `Shift + F7` (`Command > Create Directory In Opposite Panel...`) to create the folder in the opposite panel.
- Using `Shift + Cmd + N` (`File > New Folder`): creates a new empty folder with a temporary name and opens an in-place rename editor immediately.

## Create File
Press `Opt + Cmd + N` or select `File > New File` to create a new empty file with a temporary name and rename it in place immediately.

## Change Attributes
You can change an item's attributes using `Ctrl + A` or `Command > File Attributes`:

![Attributes](Help-attr-change.png)

This dialog displays permissions, flags, ownership, and timestamps, and supports editing multiple items simultaneously (differences across selected items appear as indeterminate checkboxes).
If any selected item is a folder, you can apply changes recursively to all nested items.
Changing certain attributes requires administrator rights and needs Admin Mode enabled.

## Compress
Das Commander includes a built-in compression tool that supports **ZIP**, **7z**, and **tar** containers. Configure the format, compression method, and level in `Preferences > Compression`. Only ZIP supports password protection (AES-256) — the password controls are disabled for other formats.

- Press `F9` (`Command > Compress...`) to create an archive in the active panel's folder.
- Press `Shift + F9` (`Command > Compress To...`) to place the archive in the opposite panel's folder.

## Manage Links
You can create hard links and create or edit symbolic links via `Command > Links` (no default hotkeys):

- `Create Hard Link`
- `Create Symbolic Link`
- `Edit Symbolic Link`

# Virtual File Systems
In addition to browsing the native macOS filesystem, Das Commander lets you interact with other resources as if they were normal folders.
Most operations — browsing, searching, viewing, and modifying (where writable) — work seamlessly with these virtual filesystems (VFS).
Opening a file stored on a VFS with an external application copies it to a temporary location first (automatically for small files, with confirmation for larger files).
When a file on a writable VFS is modified in an external editor, Das Commander automatically uploads the changes back to the underlying VFS.

Currently supported virtual filesystems:

- **Archives and Compressed files**  
  File types include ar, bz2, bzip2, cab, cpgz, cpio, gz, gzip, iso, jar, lha, lz, lzma, lzo, lz4,  mtree, pax, rar, tar, xar, xz, z, zip, zst, 7z.
  Browse and extract files from an archive, or open a file from it in an external editor. Das
  Commander can [save the edited file back](#saving-changes-into-archives) to supported local
  archives. Turn on [experimental archive editing](#editing-archive-contents-experimental) to
  add, rename, or delete entries in supported formats directly in the panel. Install the optional
  [RAR reader](RarSupport.md) for solid, encrypted, and multi-volume RAR archives.
- **Network protocols**
  - **FTP**: connects to FTP servers (`ftp://` prefix).
  - **SFTP**: connects over SSH using the SSH File Transfer Protocol (`sftp://` prefix), see [SFTP Connections](#sftp-connections).
  - **WebDAV**: connects to WebDAV servers (`http://` or `https://` prefix).
  - **S3 Storage**: connects to Amazon S3 and compatible object stores, see [S3 connections](S3.md).
  - **Network Share**: mounts SMB, AFP, or NFS shares through macOS.
- **Extended attributes**  
  Open an item's [extended attributes (xattrs)](https://en.wikipedia.org/wiki/Extended_file_attributes#macOS) (`Opt + Cmd + X` or `Command > Open Extended Attributes`) as a read-write folder and manipulate attributes like regular files.
- **Process list**  
  Displays running processes (`Opt + Cmd + P` or `Go > Processes List`) as files containing process details. Deleting a file in this VFS terminates the corresponding process.

## Mounting Network Shares

Choose **Go → Connect To → Network Share…**, select SMB, AFP, or NFS, and enter the server and
share details. For a custom port, use `host:port` in **Server**, for example
`nas.example:1445`. Open **Go → Connect To → Manage Connections…** to manage saved connections.

## SFTP Connections
Choose **Go → Connect To → SFTP Server…**. Das Commander uses macOS OpenSSH (`/usr/bin/ssh`)
by default, including for previously saved connections.

- **Your SSH configuration applies.** OpenSSH reads `~/.ssh/config`, including `Host` aliases,
  `HostName`, `User`, `Port`, `IdentityFile`, `ProxyJump`, `ProxyCommand`, `Include`, `Match`,
  and certificate settings.
  Port forwardings, X11 and agent forwarding, `LocalCommand` and `RemoteCommand` are switched off for these connections.
  Type an alias such as `myserver` into the `Server` field and leave the rest empty.
- **Optional fields.** `Username`, `Key file` and `Remote port` are passed to `ssh` only when filled in and then override the configuration.
  Left empty, `ssh` takes them from the configuration or uses its defaults.
- **The SSH agent and known hosts.** Keys loaded into the SSH agent (including keys in the macOS keychain) are used, and server keys are checked against `~/.ssh/known_hosts`.
- **Shared connections.** If a master connection for the host is already running (`ControlMaster`/`ControlPath`, e.g. kept alive by `ControlPersist` from Terminal), Das Commander uses it and needs no further login or prompt. Like `sftp`, it never makes its own connections a master.
- **Passwords and questions.** When `ssh` needs a password, a key passphrase or a one-time code, Das Commander answers with the password saved for the connection or asks you.
  A saved password answers only the server's own password question (`user@host's password:`, or `Password:` asked by the server), and only when the connection has no key file.
  With a key file, the saved secret answers only the passphrase question for that key file, so a passphrase is never sent to a server.
  Questions from a `ProxyJump` or `ProxyCommand` hop are always asked separately. Das Commander never reuses a saved or typed password for another hop.
  One-time and verification codes, PINs and password changes are always asked and never kept.
  If there is no saved password or it's rejected, Das Commander asks you, one question at a time, and keeps typed passwords and passphrases in memory while the connection is open, so that further `ssh` processes for it don't ask again.
  An unknown server key is shown for confirmation before connecting. Return and Escape cancel. Choose `Connect` to go ahead.
  While `ssh` waits for a security key to be touched, a small window says so until it's done.
  A question closes when its connection is cancelled or `ssh` gives up.
  The answers travel to `ssh` over a private channel and never appear in command lines or environment variables.
  While an operation waits for the server on the main thread (rare), no prompt can be shown and the connection fails instead.
- **Errors** include the messages printed by `ssh`, e.g. `Permission denied (publickey)` or `Host key verification failed`.

Several operations on the same server run in parallel over separate `ssh` processes.
Cancelling an operation stops its `ssh` process; the next operation starts a new one.

**Use built-in SSH (legacy)** in the connection sheet switches a connection back to the SSH client built into the application, as used by earlier versions.
It doesn't read the SSH configuration, the agent or known hosts, needs a user name, and supports only passwords and key files.

## Saving Changes into Archives
With **Save changes to files opened from archives** enabled in **Settings → General** (the
default), you can edit a file stored inside a supported local archive.

1. Navigate into the archive and open the file, for example with `Return`, the `Open With` menu, or an external editor via `F4`.
2. Edit the file and save it in that application.
3. Das Commander detects the change and rebuilds the archive with the updated file inside.
   The progress is shown like for any other file operation, and the panels showing the archive are refreshed once it's done.

Every subsequent save updates the archive again.
The archive keeps its format, compression, permissions and all other files.
The new archive is first written into a temporary file next to the original one, which then replaces the original, so the archive is never left half-written, even if the update fails or gets cancelled.
Rebuilding means that every file in the archive gets decompressed and compressed again, so updating a large archive may take a while.

The following archives can be updated:

| Format | Extensions                                                        |
| ------ | ----------------------------------------------------------------- |
| ZIP    | `.zip`                                                            |
| 7-Zip  | `.7z`                                                             |
| tar    | `.tar`, `.tar.gz` / `.tgz`, `.tar.bz2`, `.tar.xz`, `.tar.zst`, `.tar.lz4` |

The changes can't be saved into:

- other formats, such as RAR, CAB, LHA or ISO images;
- password-protected archives;
- archives located on network storage (FTP, SFTP, WebDAV) or inside other archives.

In these cases Das Commander tells you that the archive can't be updated and shows where the changed copy of the file is stored, so your changes aren't lost.

### Editing Archive Contents (Experimental)
Turn on **Allow editing archive contents (experimental)** in **Settings → General** to copy
items into, delete, and rename entries or create folders in supported archives. This works
with ZIP (including AES-encrypted ZIP), the tar family, and unencrypted 7z, including supported
nested archives and archives on writable servers.

This mode also handles saving changes from external editors for the archives it can write to.
The [local save-back setting](#saving-changes-into-archives) is the fallback for other compatible
archives. Experimental editing is off by default. Keep a backup of important archives you edit.

# External Editors
Configure a list of editor applications under `Preferences > Editors`.
Press `F4` or select `Command > External Editor` to open the currently focused file with the matching editor based on its filename mask/extension.
External editors can run either as standalone macOS applications or as command-line tools inside Das Commander's built-in terminal emulator.

# Tools
Similar to external editors, tools let you define external applications or commands with full control over startup parameters.
Tools can be assigned custom hotkeys and placed on the toolbar. Configure them under `Preferences > Tools`.

To execute a tool:

- Press its assigned hotkey.
- Click its icon in the toolbar.
- Select it from `Command > Tools`.

External tools can only be executed when a panel points to a native macOS filesystem location (VFS locations are not supported).

Tools run in one of two modes depending on `Startup Mode`:

- `Run Detached`: launches the tool as a standalone macOS application.
- `Run in Terminal`: executes the tool inside Das Commander's built-in terminal emulator.

Supported parameter placeholders:

- Insert the focused item:
  - From the source (current) panel:
    - `%p`: item's path.
    - `%f`: item's filename.
    - `%n`: item's filename without the extension.
    - `%e`: item's extension.
    - `%r`: panel's path.
  - From the target (opposite) panel:
    - `%-p`: item's path.
    - `%-f`: item's filename.
    - `%-n`: item's filename without the extension.
    - `%-e`: item's extension.
    - `%-r`: panel's path.
- Insert the selected items:
  - From the source (current) panel:
    - `%P`: file paths as parameters.
    - `%xP`: file paths as parameters, limited to **x** files.
    - `%LP`: file paths in a temporary text file.
    - `%xLP`: file paths in a temporary text file, limited to **x** files.
    - `%F`: filenames as parameters.
    - `%xF`: filenames as parameters, limited to **x** files.
    - `%LF`: filenames in a temporary text file.
    - `%xLF`: filenames in a temporary text file, limited to **x** files.
  - From the target (opposite) panel:
    - `%-P`: file paths as parameters.
    - `%-xP`: file paths as parameters, limited to **x** files.
    - `%-LP`: file paths in a temporary text file.
    - `%-xLP`: file paths in a temporary text file, limited to **x** files.
    - `%-F`: filenames as parameters.
    - `%-xF`: filenames as parameters, limited to **x** files.
    - `%-LF`: filenames in a temporary text file.
    - `%-xLF`: filenames in a temporary text file, limited to **x** files.
- Ask for a value when executed:
  - `%?`: prompts for the parameter value.
  - `%"message"?`: prompts for the parameter value with a custom **message**.
- Other placeholders:
  - `%%`: inserts a literal `%` character.
  - `%-`: switches between source/target panels and left/right panels.
  - `%xT`: limits the total number of files passed to the tool to **x**.

# Viewer
Das Commander features a built-in Viewer that lets you examine files without leaving the application:

![Viewer](Help-intergrated-viewer.png)

The Viewer works with both native and virtual filesystems (for example, viewing files inside archives without unpacking them first).
For large files, it loads only a small window of data at a time to keep memory usage minimal.
If a file changes on disk while open, the Viewer refreshes automatically; when positioned at the tail of an actively growing file (such as a log), it scrolls automatically to follow new data.

The built-in Viewer supports five modes (shortcuts work whenever a Viewer is open, including in the opposite panel):

- **Text Mode (`Opt + Cmd + 1`)**: displays file contents as text using the selected encoding, with syntax highlighting based on the file extension.
- **Hex Mode (`Opt + Cmd + 2`)**: shows offsets, hex bytes, and decoded text, with byte coloring
  and a column ruler. Set the row width in the footer and use the **Data Inspector** to interpret
  bytes as numeric values. The context menu offers hex, compact hex, text, and C byte array formats.
  To avoid a partial copy, the whole selection must be in the loaded file window.
- **Quick Look Mode (`Opt + Cmd + 3`)**: renders the file using macOS Quick Look.
- **Table Mode (`Opt + Cmd + 4`)**: shows `.csv`, `.tsv` and `.tab` files as a table, and is their default mode.
  It reads only the rows on screen, so even very large files open at once while the rest of the file is read in the background.
  Click a column header to sort by that column, click it again to reverse the order.
  Type in **Filter rows** (`Cmd + F` or `/` moves there) to show only the rows that contain the text; `Esc` clears the filter, and `Esc` again or `Return` goes back to the table.
  The arrow keys, `Page Up`, `Page Down`, `Home` and `End` scroll the table.
  The delimiter (comma, tab, semicolon or `|`) is detected from the start of the file.
  **View** on a content match from Find Files opens the file as Text instead, with the match selected.
- **Archive Mode (`Opt + Cmd + 5`)**: browse an expandable, read-only tree of a supported archive
  without extracting it. Press `Cmd + F` to filter entries. Large or remote archives may ask you
  to start the scan. Office documents that use ZIP internally continue to open in Quick Look.

Known limitations of Table mode:

- **At most 1,000 columns** are shown, filtered and sorted; the line above the table says how many the file has.
- **Long text is shortened.** The table shows the first 200 characters of each cell, and hovering a cell shows up to 2,000. A row longer than 1 MB is shown cut off.
- **UTF-16 files** are converted in memory before any rows appear, so a UTF-16 file over 256 MB opens as Text instead.
- **Changes to the file while it is shown.** If the file shrinks or cannot be read to its end, the table reads it again from the start, up to three times in a row, and then says that the file keeps changing. Rows added after opening appear when the viewer refreshes the file (`Cmd + R`) or opens it again.
- **Very dense files cost memory.** Rows are fetched about 4 MB at a time and the table keeps about 64 MB of rows besides those on screen, but every column of the rows on screen is drawn: with 1,000 columns of long text, the web view behind the table took 220 to 550 MB in our measurements, against about 80 MB for an ordinary file.
- **Rows deep in a stretch of very long rows** are read from the nearest indexed row (every 32nd), so reaching them can take a moment.

The Viewer can open embedded inside the active window (replacing the file panels), as a separate floating window, or in the opposite panel, where it follows the file or local folder under the cursor (`Settings > Viewer`). Focusing a local folder while the opposite-panel Viewer is open shows its permissions, item counts, contents preview, and recursive size calculation.
Open it with `Space` or `F3` (`Command > Viewer`), and close it with `Esc`, `F3`, or `Space` (in opposite-panel mode).

- **Modes by file type.** `Settings > Viewer Modes` sets which mode each kind of file opens in. Switching a file's mode with `Opt + Cmd + 1/2/3/4/5` is remembered for its extension. `View > Viewer Opens Files As` opens every file in one mode until you set it back.
- **Next Viewer Mode (`Shift + F3`, in the Command menu).** Cycles through the modes available for the file in the opposite-panel Viewer.
- **Quick Look (`Cmd + Y`).** Opens standalone macOS Quick Look (configured as a panel overlay or floating window under `Settings > Presentation`). You can also assign a panel hotkey to `File Panels ▶ Quick Look` in `Settings > Hotkeys`.
- **Loading priority.** Turn on `Settings > Viewer > Load previews at low priority` to leave more of the Mac to other apps; previews can then take many seconds to appear while the Mac is busy. This applies to the Viewer in the opposite panel, files viewed from Find Files, automatic reloading, Quick Look checks and copies of remote files made for a preview. Opening a file with `F3` in the same or a separate window always uses normal priority. Off by default.
- **Quick Look caching.** Slow Quick Look previews (EPUB books, Word, Excel and PowerPoint files, PDFs from 20 MB) are kept ready after you move on and preloaded in the background while the cursor rests on such a file. Configure this under **Quick Look caching** in `Settings > Viewer`.

# Integrated Terminal
Das Commander includes a built-in terminal emulator supporting most VT100 sequences, 256 colors, and mouse input:

![Terminal Emulator](Help-terminal.png)

Supported shells are `bash`, `zsh`, `csh`, and `tcsh`. If your login shell is fish, open
**Settings → Terminal**, select **Command (complete path)**, and enter `/bin/zsh` for Das
Commander's terminal. Reopen the terminal after changing the command. Das Commander shows a
startup error if the configured shell cannot launch.

To open a folder in a separate terminal application instead, use `File > Open in Terminal`, the same item in the
context menu of a folder or a path bar segment, or the Command Palette. Choose the application in
**Settings → Terminal → External Terminal**. The menu command opens the selected folder, or
the folder under the cursor if nothing is selected, or otherwise the current folder. It works for local folders only.

There are three ways to use the terminal emulator in Das Commander:

- Opposite Panel Mode.  
  The terminal takes the place of the inactive panel, so the files you're working with stay visible right next to it.
  Press `Alt + Cmd + O` or select the `View > Show Terminal in Opposite Panel` menu item to open it.
  The terminal starts in the folder of the active panel and follows it to other folders, as long as nothing is running or typed in the terminal.
  Following can be turned off with the `Terminal in opposite panel follows the panel's folder` option in the Terminal preferences.
  Press `Alt + Cmd + S` or select `View > Sync Terminal Folder with Panel` to move the terminal to the panel's folder at any time, this discards anything typed in the terminal.
  Syncing isn't possible while a program is running in the terminal, or when the panel shows a folder that isn't on your Mac, e.g. inside an archive or on an FTP server.
  Press `Ctrl + Tab` to switch the focus between the terminal and the panel, `Tab` in the panel and `Ctrl + Alt + Tab` work as well.
  While the terminal is shown, `Ctrl + Tab` switches between the terminal and the panel instead of switching tabs.
  A slim bar below the terminal reminds of these shortcuts: switching between the terminal and the panel, syncing the folder, hiding the terminal and ending the session.
  It always shows the shortcuts currently assigned in the Hotkeys preferences.
  To hide the terminal and bring the panel back, press `Alt + Cmd + O` again.
  The terminal session keeps running while it's hidden, so programs started in it, such as `top`, are still there when you press `Alt + Cmd + O` next time.
  To end the session, type `exit` in the terminal.
- Full-Window Mode.  
  In full-window mode, the terminal occupies the entire application window, temporarily hiding the file panels.
  This mode is ideal when you need to focus exclusively on command-line tasks.
  You can toggle this mode by pressing `Shift + Alt + Cmd + O` or selecting the `View > Show Terminal` menu item.
  Type `exit` at the shell prompt to end the session and return to the file panels. To keep the
  session running while you work in the panels, press `Shift + Alt + Cmd + O` or select
  `View > Hide Terminal`.
- Overlapped Mode.  
  In overlapped mode, the terminal is positioned below the file panels, allowing both to remain visible simultaneously.
  When folder synchronization is active, navigating in the panel updates an idle shell and
  changing folders in the shell updates the panel.
  This configuration is particularly useful for users familiar with orthodox dual-pane file managers, where a command-line interface is always accessible.
  If desired, you can configure Das Commander to redirect keyboard input directly to the overlapped terminal even when it isn’t focused by enabling the option under `Settings > File Panels > Behaviour > Redirect keyboard input to the overlapped terminal`.
  To reveal the terminal in overlapped mode, press `Ctrl + Alt + Up` to move the file panels upward.
  You can hide it again by pressing `Ctrl + Alt + Down`.
  For a clearer view of the terminal, you can fully hide the file panels by pressing `Ctrl + Alt + O`, and press the same shortcut again to bring the panels back into view.

In builds that include Ghostty, **Settings → Terminal → Terminal backend** lets you choose between
**Ghostty** and **Legacy** for integrated terminals (full-window, opposite-panel, overlapped, and
terminal external editors). Ghostty-enabled builds default to **Ghostty**.

# Hotkeys
Below are the default hotkeys. Use `Settings > Hotkeys` to customize them.
Up to four hotkeys ("key equivalents") can be assigned to a single action.
Actions with an empty key column have no default hotkey and can be invoked from the menu bar or bound manually.

| Action                                       | Key Equivalent            |
| -------------------------------------------- | ------------------------- |
| _**Das Commander Menu**_             |                           |
| &nbsp; About Das Commander           |                           |
| &nbsp; Preferences…                          | Cmd + ,                   |
| &nbsp; Turn Admin Mode On / Off              |                           |
| &nbsp; Hide Das Commander            | Cmd + H                   |
| &nbsp; Hide Others                           | Opt + Cmd + H             |
| &nbsp; Show All                              |                           |
| &nbsp; Quit Das Commander            | Cmd + Q                   |
| _**File Menu**_                              |                           |
| &nbsp; New Window                            | Cmd + N                   |
| &nbsp; New Folder                            | Shift + Cmd + N           |
| &nbsp; New Folder with Selection             | Ctrl + Cmd + N            |
| &nbsp; New File                              | Opt + Cmd + N             |
| &nbsp; New Tab                               | Cmd + T                   |
| &nbsp; Enter                                 | Return                    |
| &nbsp; Open                                  | Shift + Return            |
| &nbsp; Execute in Terminal                   |                           |
| &nbsp; Reveal In Opposite Panel              | Opt + Return              |
| &nbsp; Reveal In Opposite Panel Tab          | Opt + Cmd + Return        |
| &nbsp; Paste Filename to Terminal            | Ctrl + Opt + Return       |
| &nbsp; Paste Filenames to Terminal...        | Ctrl + Opt + Cmd + Return |
| &nbsp; Calculate Folders Sizes               | Shift + Opt + Return      |
| &nbsp; Calculate All Folders Sizes           | Ctrl + Shift + Return     |
| &nbsp; Duplicate                             | Cmd + D                   |
| &nbsp; Add to Favorites                      | Cmd + B                   |
| &nbsp; Close                                 | Cmd + W                   |
| &nbsp; Close Window                          | Shift + Cmd + W           |
| &nbsp; Close Other Tabs                      | Opt + Cmd + W             |
| &nbsp; Find...                               | Cmd + F                   |
| &nbsp; Find Next                             | Cmd + G                   |
| &nbsp; Find with Spotlight...                | Opt + Cmd + F             |
| _**Edit Menu**_                              |                           |
| &nbsp; Copy                                  | Cmd + C                   |
| &nbsp; Paste                                 | Cmd + V                   |
| &nbsp; Move Item Here                        | Opt + Cmd + V             |
| &nbsp; Select All                            | Cmd + A                   |
| &nbsp; Deselect All                          | Opt + Cmd + A             |
| &nbsp; Invert Selection                      | Ctrl + Cmd + A            |
| &nbsp; Compare Folders                       | Shift + F2                |
| &nbsp; Compare Folders in Detail             | Shift + Alt + F2          |
| &nbsp; Synchronize Folders                   |                           |
| _**View Menu**_                              |                           |
| &nbsp; Switch Dual/Single Pane               | Shift + Cmd + P           |
| &nbsp; Swap Panels                           | Cmd + U                   |
| &nbsp; Sync Panels                           | Opt + Cmd + U             |
| &nbsp; Refresh                               | Cmd + R                   |
| &nbsp; _**View Mode Submenu**_               |                           |
| &nbsp; &nbsp; Toggle Short View Mode         | Ctrl + 1                  |
| &nbsp; &nbsp; Toggle Medium View Mode        | Ctrl + 2                  |
| &nbsp; &nbsp; Toggle Full View Mode          | Ctrl + 3                  |
| &nbsp; &nbsp; Toggle Wide View Mode          | Ctrl + 4                  |
| &nbsp; &nbsp; Toggle Gallery View Mode       | Ctrl + 5                  |
| &nbsp; &nbsp; Toggle View Mode VI            | Ctrl + 6                  |
| &nbsp; &nbsp; Toggle View Mode VII           | Ctrl + 7                  |
| &nbsp; &nbsp; Toggle View Mode VIII          | Ctrl + 8                  |
| &nbsp; &nbsp; Toggle View Mode IX            | Ctrl + 9                  |
| &nbsp; &nbsp; Toggle View Mode X             | Ctrl + 0                  |
| &nbsp; _**Sorting Submenu**_                 |                           |
| &nbsp; &nbsp; Sort by Name                   | Ctrl + Cmd + 1            |
| &nbsp; &nbsp; Sort by Extension              | Ctrl + Cmd + 2            |
| &nbsp; &nbsp; Sort by Modified Time          | Ctrl + Cmd + 3            |
| &nbsp; &nbsp; Sort by Size                   | Ctrl + Cmd + 4            |
| &nbsp; &nbsp; Sort by Creation Time          | Ctrl + Cmd + 5            |
| &nbsp; &nbsp; Sort by Added Time             | Ctrl + Cmd + 6            |
| &nbsp; &nbsp; Sort by Accessed Time          | Ctrl + Cmd + 7            |
| &nbsp; &nbsp; Separate Folders from Files    |                           |
| &nbsp; &nbsp; Extensionless Folders          |                           |
| &nbsp; &nbsp; Natural Comparison             |                           |
| &nbsp; &nbsp; Case-Insensitive Comparison    |                           |
| &nbsp; &nbsp; Case-Sensitive Comparison      |                           |
| &nbsp; Show Hidden Files                     | Shift + Cmd + .           |
| &nbsp; Flat View                             | Opt + Cmd + B             |
| &nbsp; _**Panels Position Submenu**_         |                           |
| &nbsp; &nbsp; Move Left                      | Ctrl + Opt + Left         |
| &nbsp; &nbsp; Move Right                     | Ctrl + Opt + Right        |
| &nbsp; &nbsp; Move Up                        | Ctrl + Opt + Up           |
| &nbsp; &nbsp; Move Down                      | Ctrl + Opt + Down         |
| &nbsp; &nbsp; Show/Hide Panels               | Ctrl + Opt + O            |
| &nbsp; &nbsp; Focus Overlapped Terminal      | Ctrl + Opt + Tab          |
| &nbsp; Show Tab Bar                          | Shift + Cmd + T           |
| &nbsp; Show Toolbar                          | Opt + Cmd + T             |
| &nbsp; Show Terminal                         | Shift + Opt + Cmd + O     |
| &nbsp; Show Terminal in Opposite Panel       | Opt + Cmd + O             |
| &nbsp; Sync Terminal Folder with Panel       | Opt + Cmd + S             |
| &nbsp; Show/Hide Command Line                |                           |
| &nbsp; Focus Command Line                    | Ctrl + Cmd + L            |
| _**Go Menu**_                                |                           |
| &nbsp; Left Panel...                         | F1                        |
| &nbsp; Right Panel...                        | F2                        |
| &nbsp; Back                                  | Cmd + [                   |
| &nbsp; Forward                               | Cmd + ]                   |
| &nbsp; Enclosing Folder                      | Cmd + Up                  |
| &nbsp; Into Folder                           | Cmd + Down                |
| &nbsp; Follow Symlink                        | Cmd + Right               |
| &nbsp; Documents                             | Shift + Cmd + O           |
| &nbsp; Desktop                               | Shift + Cmd + D           |
| &nbsp; Downloads                             | Opt + Cmd + L             |
| &nbsp; Home                                  | Shift + Cmd + H           |
| &nbsp; Trash                                 |                           |
| &nbsp; Library                               |                           |
| &nbsp; Applications                          | Shift + Cmd + A           |
| &nbsp; Utilities                             | Shift + Cmd + U           |
| &nbsp; Root                                  |                           |
| &nbsp; Processes List                        | Opt + Cmd + P             |
| &nbsp; _**Favorites Submenu**_               |                           |
| &nbsp; &nbsp; Manage Favorites...            | Ctrl + Cmd + B            |
| &nbsp; _**Recently Closed Submenu**_         |                           |
| &nbsp; &nbsp; Restore Closed Tab             | Shift + Cmd + R           |
| &nbsp; _**Quick Lists Submenu**_             |                           |
| &nbsp; &nbsp; Parent Folders                 | Cmd + 1                   |
| &nbsp; &nbsp; History                        | Cmd + 2                   |
| &nbsp; &nbsp; Favorites                      | Cmd + 3                   |
| &nbsp; &nbsp; Volumes                        | Cmd + 4                   |
| &nbsp; &nbsp; Connections                    | Cmd + 5                   |
| &nbsp; &nbsp; Tags                           | Cmd + 6                   |
| &nbsp; Go To Folder...                       | Shift + Cmd + G           |
| &nbsp; Command Palette...                    | Ctrl + Cmd + G            |
| &nbsp; _**Connect To Submenu**_              |                           |
| &nbsp; &nbsp; FTP Server...                  |                           |
| &nbsp; &nbsp; SFTP Server...                 |                           |
| &nbsp; &nbsp; WebDAV Server...               |                           |
| &nbsp; &nbsp; S3 Storage...                  |                           |
| &nbsp; &nbsp; Network Share...               |                           |
| &nbsp; &nbsp; Manage Connections...          | Cmd + K                   |
| _**Command Menu**_                           |                           |
| &nbsp; Command Palette...                    | Cmd + P                   |
| &nbsp; Command Palette for Panel Folder...   | Ctrl + Cmd + P            |
| &nbsp; Brief System Overview                 | Cmd + L                   |
| &nbsp; Detailed Volume Information           |                           |
| &nbsp; File Attributes                       | Ctrl + A                  |
| &nbsp; Open Extended Attributes              | Opt + Cmd + X             |
| &nbsp; Copy Item Name                        | Shift + Cmd + C           |
| &nbsp; Copy Item Path                        | Opt + Cmd + C             |
| &nbsp; Copy Item Directory                   | Shift + Opt + Cmd + C     |
| &nbsp; Select by Mask...                     | Cmd + =                   |
| &nbsp; Select by Extension                   | Opt + Cmd + =             |
| &nbsp; Deselect by Mask...                   | Cmd + -                   |
| &nbsp; Deselect by Extension                 | Opt + Cmd + -             |
| &nbsp; Quick Look                            | Cmd + Y                   |
| &nbsp; Viewer                                | F3                        |
| &nbsp; External Editor                       | F4                        |
| &nbsp; Eject Volume                          | Cmd + E                   |
| &nbsp; Batch Rename...                       | Ctrl + M                  |
| &nbsp; Copy To...                            | F5                        |
| &nbsp; Copy As...                            | Shift + F5                |
| &nbsp; Rename/Move To...                     | F6                        |
| &nbsp; Rename/Move As...                     | Shift + F6                |
| &nbsp; Rename In Place                       | Ctrl + F6                 |
| &nbsp; Create Directory...                   | F7                        |
| &nbsp; Create Directory In Opposite Panel... | Shift + F7                |
| &nbsp; Move To Trash                         | Cmd + Backward Delete     |
| &nbsp; Put Back                              |                           |
| &nbsp; Delete...                             | F8                        |
| &nbsp; Delete Permanently...                 | Shift + F8                |
| &nbsp; Compress...                           | F9                        |
| &nbsp; Compress To...                        | Shift + F9                |
| &nbsp; _**Links Submenu**_                   |                           |
| &nbsp; &nbsp; Create Hard Link               |                           |
| &nbsp; &nbsp; Create Symbolic Link           |                           |
| &nbsp; &nbsp; Edit Symbolic Link             |                           |
| _**Window Menu**_                            |                           |
| &nbsp; Minimize                              | Cmd + M                   |
| &nbsp; Enter Full Screen                     | Ctrl + Cmd + F            |
| &nbsp; Zoom                                  |                           |
| &nbsp; Show Previous Tab                     | Shift + Ctrl + Tab        |
| &nbsp; Show Next Tab                         | Ctrl + Tab                |
| &nbsp; Bring All to Front                    |                           |
| _**Special Hotkeys**_                        |                           |
| &nbsp; _**File Panels**_                     |                           |
| &nbsp; &nbsp; Move Up                        | Up                        |
| &nbsp; &nbsp; Move Down                      | Down                      |
| &nbsp; &nbsp; Move Left                      | Left                      |
| &nbsp; &nbsp; Move Right                     | Right                     |
| &nbsp; &nbsp; Move to the First Element      | Home                      |
| &nbsp; &nbsp; Scroll to the First Element    | Opt + Home                |
| &nbsp; &nbsp; Move to the Last Element       | End                       |
| &nbsp; &nbsp; Scroll to the Last Element     | Opt + End                 |
| &nbsp; &nbsp; Move to the Next Page          | Page Down                 |
| &nbsp; &nbsp; Scroll to the Next Page        | Opt + Page Down           |
| &nbsp; &nbsp; Move to the Previous Page      | Page Up                   |
| &nbsp; &nbsp; Scroll to the Previous Page    | Opt + Page Up             |
| &nbsp; &nbsp; Toggle Selection               |                           |
| &nbsp; &nbsp; Toggle Selection and Move Down | Enter (Fn + Return)       |
| &nbsp; &nbsp; Change Active Panel            | Tab                       |
| &nbsp; &nbsp; Previous Tab                   | Shift + Cmd + [           |
| &nbsp; &nbsp; Next Tab                       | Shift + Cmd + ]           |
| &nbsp; &nbsp; Go into Enclosing Folder       | Backward Delete           |
| &nbsp; &nbsp; Go into Folder                 |                           |
| &nbsp; &nbsp; Go to Home Folder              | Shift + ~                 |
| &nbsp; &nbsp; Go to Root Folder              | /                         |
| &nbsp; &nbsp; Viewer / Folder Size           | Space                     |
| &nbsp; &nbsp; Command Palette                | Esc                       |
| &nbsp; &nbsp; Show Tab №1..№10               |                           |
| &nbsp; &nbsp; Focus Left Panel               | Shift + Cmd + Left        |
| &nbsp; &nbsp; Focus Right Panel              | Shift + Cmd + Right       |
| &nbsp; &nbsp; Show Context Menu              | Ctrl + Return             |
| &nbsp; _**Command Palette**_                 |                           |
| &nbsp; &nbsp; Previous Section               | Cmd + Up                  |
| &nbsp; &nbsp; Next Section                   | Cmd + Down                |
| &nbsp; &nbsp; Act on Selection               | Cmd + Left                |
| &nbsp; &nbsp; Act on Panel Folder            | Cmd + Right               |
| &nbsp; _**Viewer**_                          |                           |
| &nbsp; &nbsp; Text                           | Opt + Cmd + 1             |
| &nbsp; &nbsp; Hex                            | Opt + Cmd + 2             |
| &nbsp; &nbsp; Quick Look                     | Opt + Cmd + 3             |
| &nbsp; &nbsp; Table                          | Opt + Cmd + 4             |
| &nbsp; &nbsp; Go To                          | Cmd + L                   |
| &nbsp; &nbsp; Refresh                        | Cmd + R                   |

# Frequently Asked Questions

**Q**: I have an idea for Das Commander!  
**A**: Feel free to open a discussion or pull request in [the repository](https://github.com/e-kotov/das-commander).
Be sure to read [CONTRIBUTING.md](https://github.com/e-kotov/das-commander/blob/main/CONTRIBUTING.md) before submitting changes.

---

**Q**: Can you implement a specific feature or request?  
**A**: Maintainer time is limited, so not every feature request can be prioritized immediately.
Well-tested pull requests from the community are welcome — see [CONTRIBUTING.md](https://github.com/e-kotov/das-commander/blob/main/CONTRIBUTING.md).

---

**Q**: Das Commander crashes or behaves unexpectedly. Can you fix it?  
**A**: Please open an issue with your macOS version, app build number, and clear reproduction steps (plus crash report or logs if available). That makes diagnosing and fixing the problem much faster.

---

**Q**: Preview lacks a feature XYZ, is it possible to add it?  
**A**: Preview rendering is managed by macOS through the [Quick Look framework](https://en.wikipedia.org/wiki/Quick_Look).
Rendering and behavior for individual file types depend on the Quick Look extensions installed on macOS, so Das Commander has limited control over it.

---

**Q**: Can Das Commander access iCloud storage?  
**A**: Das Commander does not provide dedicated CloudKit/iCloud integration, but you can navigate directly to `~/Library/Mobile Documents/com~apple~CloudDocs` and work with files there through the normal panel UI.

---

**Q**: Which Macs can run Das Commander?

**A**: Das Commander requires an Apple Silicon Mac running macOS 13 Ventura or later.

---

**Q**: How can I download a previous version?  
**A**: Previous stable releases are available on [GitHub Releases](https://github.com/e-kotov/das-commander/releases). You can also check out any git tag and build from source — see [Building.md](Building.md).

---

**Q**: How do I add or rename files in an archive?

**A**: Enable **Settings → General → Allow editing archive contents (experimental)**.
See [supported formats and behavior](#editing-archive-contents-experimental).

---

**Q**: How can I make Das Commander restore the state of its windows after restarting?  
**A**: Turn off `System Settings > Desktop & Dock > Close windows when quitting an application`.

---

**Q**: Can I see hidden files and folders (such as `.git` or `.folder`)?  
**A**: Yes. Toggle hidden items via `View > Show Hidden Files` or press `Shift + Cmd + .`.

---

**Q**: Can I open an archive that has a non-standard extension (for example, `.xlsx`, `.pak`, etc.)?  
**A**: Yes. Select `Go > Into Folder` or press `Cmd + Down`.

---

**Q**: Do dialogs in Das Commander have hotkeys?  
**A**: Yes, many dialog controls have hotkeys using the `Ctrl` (`^`) modifier. Hovering the mouse cursor over a control displays a tooltip showing its shortcut when available.

---

**Q**: Where does Das Commander store its state?  
**A**: In these locations:

- Main configuration files:
  `~/Library/Application Support/Das Commander/Config`
- Volatile state file:
  `~/Library/Application Support/Das Commander/State`
- Windows state (managed by macOS):  
  `~/Library/Saved Application State/pro.ekotov.dascommander.savedState`
- Application defaults (managed by macOS):  
  `~/Library/Preferences/pro.ekotov.dascommander.plist`
- Admin Mode helper daemon (managed by macOS via `SMAppService`):  
  embedded inside the application bundle (`Contents/Library/LaunchDaemons/pro.ekotov.dascommander.PrivilegedIOHelper.plist` and `Contents/Library/LaunchServices/pro.ekotov.dascommander.PrivilegedIOHelper`) and controlled in `System Settings > General > Login Items & Extensions`

---

**Q**: Why does Das Commander keep switching back from the theme I selected?  
**A**: Most likely, automatic theme switching is enabled and switches themes whenever macOS changes between Light and Dark appearance (or when the app restarts).
You can change or disable this under `Preferences > Themes > (...) > Configure automatic switching...`.

---

**Q**: Where can I find the logs?  
**A**: Hold `Opt` and select `Help > Debug > Show Logs...`.
Click the settings (gear) icon in the Logs window to choose the desired log level per subsystem or globally. By default, logging is set to `Off`.
