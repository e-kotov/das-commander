# Folders in the Command Palette

**Cmd + P**, **Esc**, and **Ctrl + Cmd + G** open the same Command Palette. The first screen lists favorites, recent folders in
the active panel, and frequently visited folders. Type at least two characters to discover folders by name
on Spotlight-indexed volumes, or enter an explicit path beginning with `/`, `~/`, `./`, or `../`.
The typed path opens on the active panel's filesystem. Spotlight results always open on the local filesystem.

Das Commander asks Spotlight for folder names and file URLs. It issues the query after a short pause in
typing and shows history matches immediately. It looks up exact folder names first, then contiguous
substring matches, and for multi-word queries fills any remaining slots with all-words matches so loose
hits cannot crowd out exact or contiguous names within the result limit. Results are ranked as exact,
prefix, contiguous substring, and multi-word matches in that order. It stops the old query
when the input changes or the palette closes. The palette reads only indexed metadata. Unindexed and
excluded folders remain reachable by path. macOS may ask for access after you choose a destination.

Navigation uses the normal panel loading pipeline. A selection made in a closed window, a replaced tab,
or an older navigation context cannot redirect the current panel.

## Verification

- Add a folder to a Spotlight-indexed location and wait for macOS to index it. Search by part of its name
  before visiting it in Das Commander. Verify that Return opens the folder in the original panel.
- Type an explicit path outside the index, such as `/tmp`. In a connected panel, try a path within that
  server. Verify that the result opens on the correct filesystem.
- Change the query repeatedly, clear it, and close the palette during a search. Verify that stale results
  and restores do not appear in the new context.
- Exercise accented names, literal wildcard characters, emoji, CJK input, paste, and Escape.
- Check external volumes, excluded folders, and protected paths. The index's coverage and privacy
  behavior depend on macOS and the state of the volume.
