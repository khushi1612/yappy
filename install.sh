#!/bin/bash
# Install Yappy.app into /Applications, clear any quarantine flag macOS may
# have attached, and launch it once via `open` — that combo gets past the
# first-launch Gatekeeper warning so future double-clicks work normally.

set -euo pipefail

cd "$(dirname "$0")"

if [[ ! -d "Yappy.app" ]]; then
    echo "Yappy.app not found in $(pwd). Run ./build.sh first." >&2
    exit 1
fi

DEST="/Applications/Yappy.app"

echo "==> Copying Yappy.app to $DEST"
rm -rf "$DEST"
cp -R Yappy.app "$DEST"

echo "==> Clearing extended attributes (quarantine, etc.)"
xattr -cr "$DEST" || true

echo "==> Launching once to register the app with Gatekeeper"
open "$DEST"

cat <<EOF

Done. A microphone icon should appear in your menu bar within a few seconds.

If macOS shows "Yappy can't be opened because Apple cannot check it":
  • Right-click /Applications/Yappy.app in Finder → choose "Open"
  • Click "Open" in the dialog that appears
  • Future double-clicks will work without prompting.

To start it automatically at login:
  System Settings → General → Login Items & Extensions
  → click + → choose /Applications/Yappy.app
EOF
