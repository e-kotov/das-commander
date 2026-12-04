#!/bin/sh
set -o pipefail

XC="xcodebuild \
    -project ../Source/NimbleCommander/NimbleCommander.xcodeproj \
    -scheme NimbleCommander-Unsigned \
    -configuration Debug"

APP_DIR=$($XC -showBuildSettings | grep " BUILT_PRODUCTS_DIR =" | sed -e 's/.*= *//' )
APP_NAME=$($XC -showBuildSettings | grep " FULL_PRODUCT_NAME =" | sed -e 's/.*= *//' )
APP_PATH=$APP_DIR/$APP_NAME

$XC build
# Start it like the Dock would, so the shell's variables do not leak into the app (see launch_app.sh)
"$(dirname "$0")/launch_app.sh" "$APP_PATH"
