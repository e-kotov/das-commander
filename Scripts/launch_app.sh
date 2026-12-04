#!/bin/sh
# Starts a macOS app the way the Dock or Finder would, without the calling shell's environment.
#
# `open` passes the caller's environment on to the app it launches, and the app passes it on to
# everything it starts in turn. Launched from an agent or IDE shell, Das Commander would inherit
# variables such as ELECTRON_RUN_AS_NODE=1 (which makes VS Code, Positron and other Electron apps
# exit as soon as Das Commander opens them), PAGER=cat or TERM=dumb. With only these four variables,
# launchd adds the rest (SHELL, TMPDIR, SSH_AUTH_SOCK, ...) exactly as for a Dock launch.
#
# Usage: launch_app.sh <path/to/App.app> [open arguments, e.g. a folder to open]
# If the app is already running, `open` only activates it and its environment stays as it was:
# quit it first.
set -eu

if [ $# -lt 1 ] || [ -z "$1" ]; then
    echo "usage: $0 <path/to/App.app> [open arguments]" >&2
    exit 64
fi

app=$1
shift
user=${USER:-$(/usr/bin/id -un)}
home=${HOME:-}
if [ -z "$home" ]; then
    home=$(unset HOME; printf '%s' ~) # tilde expansion falls back to the password database
fi
exec /usr/bin/env -i HOME="$home" USER="$user" LOGNAME="${LOGNAME:-$user}" \
    PATH=/usr/bin:/bin:/usr/sbin:/sbin /usr/bin/open -a "$app" "$@"
