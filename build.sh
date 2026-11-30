#!/bin/bash
# Builds build/ClipStrip.app. Pass "install" to also copy it to /Applications.
set -euo pipefail
cd "$(dirname "$0")"

APP=build/ClipStrip.app
SWIFT_FLAGS=(-O -swift-version 5 -target "$(uname -m)-apple-macos13.0")

rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

swiftc "${SWIFT_FLAGS[@]}" Tools/IconRenderer/main.swift -o build/icon-renderer
build/icon-renderer build/AppIcon.iconset
iconutil -c icns build/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"

swiftc "${SWIFT_FLAGS[@]}" Sources/ClipStrip/*.swift -o "$APP/Contents/MacOS/ClipStrip"
cp Info.plist "$APP/Contents/Info.plist"
# Identifier-only designated requirement keeps the Accessibility grant (needed to paste) across rebuilds.
codesign --force --sign - --requirements '=designated => identifier "com.morrishoresh.ClipStrip"' "$APP"
echo "Built $APP"

if [[ "${1:-}" == "install" ]]; then
    pkill -x ClipStrip || true
    rm -rf /Applications/ClipStrip.app
    cp -R "$APP" /Applications/
    echo "Installed /Applications/ClipStrip.app"
fi
