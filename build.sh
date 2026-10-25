#!/bin/bash
# Builds BaarTaar.app into ./build.
#   ./build.sh            release build
#   ./build.sh run        build, then (re)launch it
#   ./build.sh install    build, copy to /Applications, launch
set -euo pipefail
cd "$(dirname "$0")"

# The macOS 27 SDK needs Xcode's SwiftUI macro plugin; the Command Line Tools'
# 26.x SDK compiles the same code without it.
if ! xcode-select -p | grep -q "Xcode"; then
    SDK=$(ls -d /Library/Developer/CommandLineTools/SDKs/MacOSX26*.sdk 2>/dev/null | sort -V | tail -1 || true)
    if [ -n "$SDK" ]; then export SDKROOT="$SDK"; fi
fi

swift build -c release

APP=build/BaarTaar.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/BaarTaar" "$APP/Contents/MacOS/BaarTaar"
cp Resources/Info.plist "$APP/Contents/Info.plist"

if [ ! -f Resources/AppIcon.icns ]; then
    ICONSET=$(mktemp -d)/AppIcon.iconset
    mkdir -p "$ICONSET"
    swift scripts/make-icon.swift "$ICONSET/icon_512x512@2x.png"
    for s in 16 32 128 256 512; do
        sips -z $s $s "$ICONSET/icon_512x512@2x.png" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
        sips -z $((s * 2)) $((s * 2)) "$ICONSET/icon_512x512@2x.png" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
    done
    iconutil -c icns "$ICONSET" -o Resources/AppIcon.icns
fi
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

codesign --force --sign - "$APP"
echo "Built $APP"

case "${1:-}" in
    run)
        pkill -x BaarTaar 2>/dev/null && sleep 0.5 || true
        open "$APP"
        ;;
    install)
        pkill -x BaarTaar 2>/dev/null && sleep 0.5 || true
        rm -rf /Applications/BaarTaar.app
        cp -R "$APP" /Applications/
        open /Applications/BaarTaar.app
        echo "Installed to /Applications/BaarTaar.app"
        ;;
esac
