# Das Commander

Das Commander is a free dual-pane file manager for macOS (Apple Silicon, macOS 13 or newer), focused
on speed and keyboard-driven work.

## Where it comes from

Das Commander is a fork, and most of its code is other people's work:

- **[Nimble Commander](https://github.com/mikekazakov/nimble-commander)** by Michael Kazakov is the
  original application. Its development ended with version 1.9.0 (November 2026).
- **[Nimble Commander-Fork](https://github.com/cfanmaoli/nimble-commander)** by the Nimble
  Commander-Fork contributors continues Nimble Commander 1.9.0. Das Commander is a GitHub fork of
  this project. It starts from its version 2.0.2 plus its archive editing work of 1 December 2026
  (commit `f6dd368`), so everything listed under "From Nimble Commander-Fork" below is theirs.
- **[Dextra Commander](https://github.com/ai-informatics/dextra-commander)** by Alexey Irkhin is a
  separate fork of Nimble Commander 1.9.0. Its file-management features up to version 2.2.0, listed under
  "From Dextra Commander" below, were ported into Das Commander commit by commit. The commits keep
  Alexey Irkhin as their author.

What Das Commander adds itself is the integration of the two forks, its own name and app identity,
and smaller changes listed in [WHATS_NEW.md](WHATS_NEW.md). Thanks to all of these authors.

## What it has on top of Nimble Commander

From Dextra Commander:

- **Open With picker** (`Esc`): open the selected items with a recently used or any installed app.
- **Terminal in the opposite panel** (`Opt + Cmd + O`), following the active panel's folder.
- **Compare Folders** (`Shift + F2`): select the items that differ between the two panels.
- **Folder size on `Space`**, network shares on custom ports (`host:port`), and saving files edited
  from inside ZIP, 7z and tar archives back into the archive.

From Nimble Commander-Fork:

- **Fast with huge folders**: a million-entry folder shows its first screen in well under a
  second and keeps up with changes incrementally (see [Docs/Performance.md](Docs/Performance.md)).
- **Flat view** (`View > Flat View`, `Option + Command + B`): the whole subtree of a folder in one
  panel.
- **Trash**: browse the Trash of every volume and put items back.
- **Archives**: experimental in-place editing of archive contents (off by default). RAR is read
  through libarchive, with optional
  full RAR support through the separate [ncrar-helper](https://github.com/cfanmaoli/ncrar-helper/releases)
  component (see [Docs/RarSupport.md](Docs/RarSupport.md)). Compression format and level are set
  in *Settings → Compression*.
- **More themes**: Solarized, Nord, Dracula, Gruvbox, One Dark, Tokyo Night, Catppuccin, GitHub
  Dark and Monokai.
- **Smaller things**: a regular-expression quick filter, mouse back/forward buttons, a modern
  Admin Mode helper, and many bug fixes.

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
- remove the quarantine flag in Terminal:
  `xattr -dr com.apple.quarantine "/Applications/Das Commander.app"`.

Builds you make yourself from source are unsigned, and Admin Mode does not work in them.

## Building from source

See [Docs/Building.md](Docs/Building.md). The bundled libraries are precompiled; the app links
their arm64 slices. Run `3rd_Party/bootstrap.sh` to rebuild them from their sources.

## Documentation

The user guide is [Docs/Help.md](Docs/Help.md). The changes in each version are in
[WHATS_NEW.md](WHATS_NEW.md).

## License

Das Commander is distributed under the GNU General Public License version 3.

- Copyright (C) 2013-2026 Michael Kazakov.
- Copyright (C) 2026 the Nimble Commander-Fork contributors, for their changes.
- Copyright (C) 2026 Alexey Irkhin, for the changes ported from Dextra Commander.
- Copyright (C) 2026 the Das Commander contributors, for their changes.

The optional RAR support component (`ncrar-helper.app`) is a separate program. Its own code is
MIT-licensed, and the UnRAR sources it bundles are distributed under the UnRAR license by RARLAB.
It is not part of this application and is not covered by the GPLv3.
