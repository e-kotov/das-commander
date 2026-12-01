# Das Commander

Das Commander is a free dual-pane file manager for macOS (Apple Silicon, macOS 13 or newer), focused
on speed and keyboard-driven work.

It is a fork of [Nimble Commander-Fork](https://github.com/cfanmaoli/nimble-commander) by the
Nimble Commander-Fork contributors, which in turn continues
[Nimble Commander](https://github.com/mikekazakov/nimble-commander) by Michael Kazakov. It also
carries features ported from [Dextra Commander](https://github.com/ai-informatics/dextra-commander)
by Alexey Irkhin. Thanks to all of them.

## What it has on top of Nimble Commander

From Nimble Commander-Fork:

- **Fast with huge folders**: a million-entry folder shows its first screen in well under a
  second and keeps up with changes incrementally (see [Docs/Performance.md](Docs/Performance.md)).
- **Flat view** (`View > Flat View`, `Option + Command + B`): the whole subtree of a folder in one
  panel.
- **Trash**: browse the Trash of every volume and put items back.
- **Archives**: edit archive contents in place. RAR is read through libarchive, with optional
  full RAR support through the separate [ncrar-helper](https://github.com/cfanmaoli/ncrar-helper/releases)
  component (see [Docs/RarSupport.md](Docs/RarSupport.md)). Compression format and level are set
  in *Settings → Compression*.
- **More themes**: Solarized, Nord, Dracula, Gruvbox, One Dark, Tokyo Night, Catppuccin, GitHub
  Dark and Monokai.
- **Smaller things**: a regular-expression quick filter, mouse back/forward buttons, a modern
  Admin Mode helper, and many bug fixes.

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
