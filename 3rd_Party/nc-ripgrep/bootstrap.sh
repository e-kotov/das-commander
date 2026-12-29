#!/usr/bin/env bash
# Build the pinned literal matcher for optional Find Files acceleration.
set -euo pipefail
cd -- "$(dirname -- "$0")"
export MACOSX_DEPLOYMENT_TARGET=13.0
export CARGO_TARGET_DIR=${CARGO_TARGET_DIR:-"$PWD/target"}
if ! command -v cargo >/dev/null 2>&1; then
    printf '%s\n' 'Install Rust and Cargo to enable the optional ripgrep matcher.' >&2
    exit 1
fi
cargo test --release --locked --target aarch64-apple-darwin
cargo build --release --locked --target aarch64-apple-darwin
archive="$CARGO_TARGET_DIR/aarch64-apple-darwin/release/libnc_ripgrep.a"
/usr/bin/otool -l "$archive" | awk '
    $1 == "minos" || ($1 == "version" && old_macos) {
        split($2, version, ".")
        if (version[1] > 13 || (version[1] == 13 && version[2] > 0)) incompatible = 1
        found = 1
    }
    $1 == "cmd" {old_macos = $2 == "LC_VERSION_MIN_MACOSX"}
    END {exit (!found || incompatible)}
'
mkdir -p lib
/usr/bin/install -m 0644 "$archive" lib/libnc_ripgrep.a
