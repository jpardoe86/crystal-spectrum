#!/bin/bash
# Installs the latest Crystal Spectrum release into /Applications and opens it.
# Usage: curl -fsSL https://raw.githubusercontent.com/jpardoe86/crystal-spectrum/main/install.sh | bash
set -euo pipefail

URL="https://github.com/jpardoe86/crystal-spectrum/releases/latest/download/Crystal-Spectrum.zip"
APP_NAME="Crystal Spectrum.app"

if [[ "$(uname)" != "Darwin" ]]; then echo "Crystal Spectrum runs on macOS only."; exit 1; fi
IFS=. read -r major minor _ <<< "$(sw_vers -productVersion)"
if (( major < 14 || (major == 14 && ${minor:-0} < 2) )); then echo "Crystal Spectrum needs macOS 14.2 (Sonoma) or later. This Mac has $(sw_vers -productVersion)."; exit 1; fi

# /Applications when it is writable, otherwise the user's own Applications folder.
DEST="/Applications"
[[ -w "$DEST" ]] || { DEST="$HOME/Applications"; mkdir -p "$DEST"; }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
echo "Downloading Crystal Spectrum..."
curl -fsSL "$URL" -o "$TMP/Crystal-Spectrum.zip"
ditto -x -k "$TMP/Crystal-Spectrum.zip" "$TMP"

# Quit a running copy before replacing it.
osascript -e 'quit app "Crystal Spectrum"' >/dev/null 2>&1 || true
sleep 1
rm -rf "$DEST/$APP_NAME"
ditto "$TMP/Crystal Spectrum/$APP_NAME" "$DEST/$APP_NAME"
# The app is not signed with an Apple Developer ID. Clearing the download flag lets it open
# without the "Open Anyway" step, for this copy only.
xattr -dr com.apple.quarantine "$DEST/$APP_NAME" 2>/dev/null || true

echo "Installed in $DEST. Opening Crystal Spectrum..."
open "$DEST/$APP_NAME"
echo "Look for the ear icon in the menu bar. When the tuning first starts, macOS asks to let it record system audio."
