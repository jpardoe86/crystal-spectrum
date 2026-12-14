#!/bin/bash
# Builds Crystal Spectrum.app (default ~/Applications) from CrystalSpectrum.swift, the tuner page, CamillaDSP and the BlackHole installer.
# Usage: menubar/build.sh [path/to/Crystal Spectrum.app]
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(dirname "$HERE")"
APP="${1:-$HOME/Applications/Crystal Spectrum.app}"
BUILD="$HERE/build"
mkdir -p "$BUILD"
# CamillaDSP is downloaded once from its GitHub release and joined into one binary for Apple silicon and Intel.
CDSP_VERSION=4.1.3
if [[ ! -x "$ROOT/bin/camilladsp" ]]; then
  mkdir -p "$ROOT/bin" "$BUILD/cdsp"
  for a in aarch64 amd64; do
    curl -fsSL "https://github.com/HEnquist/camilladsp/releases/download/v$CDSP_VERSION/camilladsp-macos-$a.tar.gz" | tar xz -C "$BUILD/cdsp"
    mv "$BUILD/cdsp/camilladsp" "$BUILD/cdsp/camilladsp-$a"
  done
  lipo -create "$BUILD/cdsp/camilladsp-aarch64" "$BUILD/cdsp/camilladsp-amd64" -output "$ROOT/bin/camilladsp"
fi
for arch in arm64 x86_64; do
  swiftc -O -target "$arch-apple-macos13.0" -o "$BUILD/CrystalSpectrum-$arch" "$HERE/CrystalSpectrum.swift" -framework Cocoa -framework WebKit -framework CoreAudio -framework ServiceManagement
done
lipo -create "$BUILD/CrystalSpectrum-arm64" "$BUILD/CrystalSpectrum-x86_64" -output "$BUILD/CrystalSpectrum"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BUILD/CrystalSpectrum" "$APP/Contents/MacOS/CrystalSpectrum"
cp "$ROOT/index.html" "$APP/Contents/Resources/index.html"
cp "$ROOT/bin/camilladsp" "$APP/Contents/Resources/camilladsp"
cp "$ROOT/pkg/BlackHole2ch-0.7.1.pkg" "$APP/Contents/Resources/BlackHole2ch.pkg"
cp "$HERE/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
cp "$HERE/Info.plist" "$APP/Contents/Info.plist"
codesign --force --deep --sign - "$APP"
echo "Built $APP"
