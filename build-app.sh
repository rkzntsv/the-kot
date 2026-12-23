#!/bin/zsh
set -euo pipefail

cd "$(dirname "$0")"

APP="build/the kot.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"

swiftc -O -swift-version 5 \
    -target "$(uname -m)-apple-macos13.0" \
    -o "$APP/Contents/MacOS/thekot" \
    Sources/TheKot/*.swift

cp Info.plist "$APP/Contents/"
# Version from VERSION, update source from UPDATE_REPOSITORY ("owner/name" on GitHub; no file — no updates).
VERSION=$(tr -d '[:space:]' < VERSION)
PLIST="$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" -c "Set :CFBundleVersion $VERSION" "$PLIST"
if [[ -f UPDATE_REPOSITORY ]]; then
    /usr/libexec/PlistBuddy -c "Add :UpdateRepository string $(tr -d '[:space:]' < UPDATE_REPOSITORY)" "$PLIST"
fi

ICONSET="build/AppIcon.iconset"
rm -rf "$ICONSET"
mkdir -p "$ICONSET" "$APP/Contents/Resources"
for size in 16 32 128 256 512; do
    sips -z $size $size Resources/icon.png --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
    sips -z $((size * 2)) $((size * 2)) Resources/icon.png --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

# The certificate keeps its old name on purpose: the permission and the update check are tied to it.
# A fixed certificate keeps the app the same for macOS across builds, so its permission survives updates.
IDENTITY="LayoutSwitcher Local Signing"
if ! security find-certificate -c "$IDENTITY" >/dev/null 2>&1; then
    ./setup-signing.sh
fi
# Hardened runtime: no other code can be loaded into the app and use its keyboard permission.
codesign --force --options runtime --sign "$IDENTITY" "$APP"

echo "Built $APP $VERSION"
echo "Install or update: ./install.sh"
