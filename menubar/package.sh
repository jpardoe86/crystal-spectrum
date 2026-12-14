#!/bin/bash
# Builds a shareable copy of Crystal Spectrum: a zip with the app and install steps, for any Mac on macOS 13 or later.
# Usage: menubar/package.sh [output folder]   (default: ~/approvals/<date>-crystal-spectrum-share)
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
OUT="${1:-$HOME/approvals/$(date +%y%m%d)-crystal-spectrum-share}"
STAGE="$(mktemp -d)/Crystal Spectrum"
mkdir -p "$STAGE" "$OUT"
"$HERE/build.sh" "$STAGE/Crystal Spectrum.app"
cp "$HERE/HOW-TO-INSTALL.txt" "$STAGE/How to install.txt"
rm -f "$OUT/Crystal-Spectrum.zip"
ditto -c -k --keepParent "$STAGE" "$OUT/Crystal-Spectrum.zip"
echo "Packaged $OUT/Crystal-Spectrum.zip"
echo "Staging folder: $(dirname "$STAGE")"
