#!/usr/bin/env bash

set -euo pipefail
shopt -s nullglob
dmg_files=(dist/*.dmg)
if [ ${#dmg_files[@]} -eq 0 ]; then
  echo 'No DMG in the artifact' >&2
  exit 1
fi
dmg="${dmg_files[0]}"
asset=das-commander-nightly.dmg
cp "$dmg" "$asset"
sha256sum "$asset" > "$asset.sha256"

notes=$(mktemp)
{
  printf 'Nightly build of %s at commit [%s](https://github.com/%s/commit/%s) (%s).\n' \
    "$REF_NAME" "$SHA" "$GITHUB_REPOSITORY" "$SHA" "$(date -u +%Y-%m-%d)"
  echo
  echo '**This build is unsigned and not notarised.** On the first launch allow it in'
  echo 'System Settings -> Privacy & Security ("Open Anyway"), or remove the quarantine'
  echo 'attribute (only after checking the sha256 below):'
  echo
  echo '```sh'
  echo 'xattr -dr com.apple.quarantine "/Applications/Das Commander.app"'
  echo '```'
  echo
  echo 'Nightly builds are meant for testing.'
  echo
  echo 'Administrator Mode is unavailable in an unsigned build: macOS installs the privileged'
  echo 'helper only for an application signed with an Apple-issued certificate of team'
  echo '2MC7X68AVT - an Apple Development or a Developer ID certificate. A signed build (such'
  echo 'as the stable releases) can use it.'
  echo
  echo 'Requires macOS 13 Ventura or newer, Apple Silicon only.'
  echo
  echo '```'
  cat "$asset.sha256"
  echo '```'
  echo
  echo '## Changes since the previous nightly'
  if git rev-parse -q --verify refs/tags/nightly >/dev/null; then
    git log --max-count=60 --no-merges --pretty='- %s (%h)' "nightly..$SHA"
  else
    echo '- first nightly build'
  fi
} > "$notes"

# Recreate the release so that the tag points at the built commit and the assets are
# always the freshest ones.
gh release delete nightly --repo "$GITHUB_REPOSITORY" --cleanup-tag --yes >/dev/null 2>&1 || true
gh api -X DELETE "repos/$GITHUB_REPOSITORY/git/refs/tags/nightly" >/dev/null 2>&1 || true
gh release create nightly "$asset" "$asset.sha256" \
  --repo "$GITHUB_REPOSITORY" \
  --target "$SHA" --prerelease --title 'Nightly build' --notes-file "$notes"
