#!/bin/zsh
# Builds the app and installs it into /Applications, replacing the running version.
# Usage: ./install.sh        — build and install
#        ./install.sh --dmg  — also make "build/the kot.dmg" to share
set -euo pipefail
cd "$(dirname "$0")"

./build-app.sh

TARGET="/Applications/the kot.app"
osascript -e 'tell application id "local.layoutswitcher" to quit' 2>/dev/null || true
for _ in {1..20}; do pgrep -x thekot >/dev/null || break; sleep 0.2; done
pkill -x thekot 2>/dev/null || true
rm -rf "$TARGET"
ditto "build/the kot.app" "$TARGET"
open "$TARGET"
echo "Installed $TARGET"

if [[ "${1:-}" == "--dmg" ]]; then
    DMG="build/the kot.dmg"
    STAGE=$(mktemp -d)
    trap 'rm -rf "$STAGE"' EXIT
    ditto "build/the kot.app" "$STAGE/the kot.app"
    ln -s /Applications "$STAGE/Applications"
    rm -f "$DMG"
    hdiutil create -volname "the kot" -srcfolder "$STAGE" -format UDZO -quiet "$DMG"
    echo "Made $DMG"
fi
