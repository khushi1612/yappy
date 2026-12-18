#!/bin/bash
# Rebuild Yappy and reinstall it to /Applications.
# Double-click in Finder to run. Follows the build/install sequence in the project notes.

cd "$(dirname "$0")" || exit 1

echo "==> Building Yappy…"
if ! ./build.sh; then
    echo ""
    echo "❌ Build failed — see the error above."
    read -n 1 -s -r -p "Press any key to close…"
    exit 1
fi

echo "==> Installing to /Applications…"
killall Yappy 2>/dev/null
rm -rf /Applications/Yappy.app
cp -R Yappy.app /Applications/
touch /Applications/Yappy.app

echo "==> Resetting permissions (macOS forgets them after every rebuild)…"
tccutil reset ScreenCapture com.local.yappy
tccutil reset Microphone com.local.yappy
tccutil reset Accessibility com.local.yappy

echo "==> Launching Yappy…"
open /Applications/Yappy.app

echo ""
echo "✅ Done. Next: hold the dictation hotkey → allow Accessibility →"
echo "   enable Yappy in System Settings → Privacy & Security → Accessibility →"
echo "   quit and relaunch Yappy. Allow the Microphone prompt when it appears."
read -n 1 -s -r -p "Press any key to close…"
