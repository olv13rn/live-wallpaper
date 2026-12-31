#!/bin/bash
# Builds "build/Live Wallpaper.app" for this Mac. Needs only Apple's Command Line Tools.
set -euo pipefail
cd "$(dirname "$0")"

app="build/Live Wallpaper.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"

swiftc -O -swift-version 5 -target "$(uname -m)-apple-macos13.0" \
    -o "$app/Contents/MacOS/LiveWallpaper" Sources/*.swift
cp Info.plist "$app/Contents/Info.plist"
cp Sources/Shaders.metal "$app/Contents/Resources/Shaders.metal"
codesign --force --sign - "$app"

echo "Built $app"
