#!/bin/bash
# Builds a shareable copy of Ear Tuner: a zip with the app and install steps, for any Mac on macOS 13 or later.
# Usage: menubar/package.sh [output folder]   (default: ~/approvals/<date>-ear-tuner-share)
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
OUT="${1:-$HOME/approvals/$(date +%y%m%d)-ear-tuner-share}"
STAGE="$(mktemp -d)/Ear Tuner"
mkdir -p "$STAGE" "$OUT"
"$HERE/build.sh" "$STAGE/Ear Tuner.app"
cp "$HERE/HOW-TO-INSTALL.txt" "$STAGE/How to install.txt"
rm -f "$OUT/Ear-Tuner.zip"
ditto -c -k --keepParent "$STAGE" "$OUT/Ear-Tuner.zip"
echo "Packaged $OUT/Ear-Tuner.zip"
echo "Staging folder: $(dirname "$STAGE")"
