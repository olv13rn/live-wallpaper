#!/bin/bash
# Builds "build/Live Wallpaper.app". Needs only Apple's Command Line Tools.
#
#   ./build.sh            for this Mac
#   ./build.sh release    for Apple silicon and Intel Macs, zipped for sharing
set -euo pipefail
cd "$(dirname "$0")"

case "${1:-}" in
    "") archs=("$(uname -m)") ;;
    release) archs=(arm64 x86_64) ;;
    *) echo "usage: ./build.sh [release]" >&2; exit 2 ;;
esac

app="build/Live Wallpaper.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"

binaries=()
for arch in "${archs[@]}"; do
    swiftc -O -whole-module-optimization -swift-version 5 -target "$arch-apple-macos13.0" \
        -o "build/LiveWallpaper-$arch" Sources/*.swift
    binaries+=("build/LiveWallpaper-$arch")
done
lipo -create "${binaries[@]}" -output "$app/Contents/MacOS/LiveWallpaper"
rm "${binaries[@]}"

cp Info.plist "$app/Contents/Info.plist"
cp Sources/Shaders.metal "$app/Contents/Resources/Shaders.metal"
codesign --force --sign - "$app"
echo "Built $app"

if [ "${1:-}" = release ]; then
    version=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Info.plist)
    zip="build/Live-Wallpaper-$version.zip"
    rm -f "$zip"
    ditto -c -k --norsrc --keepParent "$app" "$zip"
    echo "Built $zip"
fi
