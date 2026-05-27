#!/bin/bash
# Build Yappy.app from sources using only Command Line Tools.
# Outputs Yappy.app in the project root.

set -euo pipefail

cd "$(dirname "$0")"

ARCH="$(uname -m)"
CONFIG="release"
APP="Yappy.app"

echo "==> swift build (config=$CONFIG, arch=$ARCH) — first build pulls WhisperKit, ~2-4 min"
swift build -c "$CONFIG" --arch "$ARCH"

BIN_PATH="$(swift build -c "$CONFIG" --arch "$ARCH" --show-bin-path)"
EXEC="$BIN_PATH/Yappy"

if [[ ! -x "$EXEC" ]]; then
    echo "ERROR: built executable not found at $EXEC" >&2
    exit 1
fi

echo "==> Assembling $APP bundle"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp "$EXEC" "$APP/Contents/MacOS/Yappy"
cp Resources/Info.plist "$APP/Contents/Info.plist"

# Generate the icon if it's missing, then copy it in.
if [[ ! -f Resources/AppIcon.icns ]]; then
    echo "==> Generating AppIcon.icns"
    ./Scripts/make-icon.swift >/dev/null
    iconutil -c icns AppIcon.iconset -o Resources/AppIcon.icns
fi
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# Menu bar template icon (transparent + black-on-alpha; macOS auto-tints).
if [[ -f Resources/MenuBarIcon.png ]]; then
    cp Resources/MenuBarIcon.png "$APP/Contents/Resources/MenuBarIcon.png"
fi

# Copy any SwiftUI/SPM resource bundles produced by the build.
for bundle in "$BIN_PATH"/*.bundle; do
    [[ -e "$bundle" ]] || continue
    cp -R "$bundle" "$APP/Contents/Resources/"
done

echo "==> Ad-hoc codesigning"
codesign --force --deep --sign - \
    --entitlements Resources/Yappy.entitlements \
    "$APP"

echo "==> Done. Run with:  open $APP"
