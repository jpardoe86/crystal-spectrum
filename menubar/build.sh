#!/bin/bash
# Builds Crystal Spectrum.app (default ~/Applications) from CrystalSpectrum.swift and the tuner page.
# Usage: menubar/build.sh [path/to/Crystal Spectrum.app]
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(dirname "$HERE")"
APP="${1:-$HOME/Applications/Crystal Spectrum.app}"
BUILD="$HERE/build"
mkdir -p "$BUILD"
for arch in arm64 x86_64; do
  swiftc -O -target "$arch-apple-macos14.2" -o "$BUILD/CrystalSpectrum-$arch" "$HERE/CrystalSpectrum.swift" -framework Cocoa -framework WebKit -framework CoreAudio -framework AudioToolbox -framework ServiceManagement -framework IOBluetooth
done
lipo -create "$BUILD/CrystalSpectrum-arm64" "$BUILD/CrystalSpectrum-x86_64" -output "$BUILD/CrystalSpectrum"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BUILD/CrystalSpectrum" "$APP/Contents/MacOS/CrystalSpectrum"
cp "$ROOT/index.html" "$APP/Contents/Resources/index.html"
mkdir -p "$APP/Contents/Resources/song"
cp "$ROOT"/song/intro.flac "$ROOT"/song/loop.flac "$ROOT"/song/song.json "$APP/Contents/Resources/song/"
cp "$HERE/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
cp "$HERE/Info.plist" "$APP/Contents/Info.plist"
codesign --force --deep --sign - "$APP"
echo "Built $APP"
