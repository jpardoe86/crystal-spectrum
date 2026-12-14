#!/bin/bash
# Installs the latest Ear Tuner release into /Applications and opens it.
# Usage: curl -fsSL https://raw.githubusercontent.com/jpardoe86/ear-tuner/main/install.sh | bash
set -euo pipefail

URL="https://github.com/jpardoe86/ear-tuner/releases/latest/download/Ear-Tuner.zip"
APP_NAME="Ear Tuner.app"

if [[ "$(uname)" != "Darwin" ]]; then echo "Ear Tuner runs on macOS only."; exit 1; fi
major=$(sw_vers -productVersion | cut -d. -f1)
if (( major < 13 )); then echo "Ear Tuner needs macOS 13 (Ventura) or later. This Mac has $(sw_vers -productVersion)."; exit 1; fi

# /Applications when it is writable, otherwise the user's own Applications folder.
DEST="/Applications"
[[ -w "$DEST" ]] || { DEST="$HOME/Applications"; mkdir -p "$DEST"; }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
echo "Downloading Ear Tuner..."
curl -fsSL "$URL" -o "$TMP/Ear-Tuner.zip"
ditto -x -k "$TMP/Ear-Tuner.zip" "$TMP"

# Quit a running copy before replacing it.
osascript -e 'quit app "Ear Tuner"' >/dev/null 2>&1 || true
sleep 1
rm -rf "$DEST/$APP_NAME"
ditto "$TMP/Ear Tuner/$APP_NAME" "$DEST/$APP_NAME"
# The app is not signed with an Apple Developer ID. Clearing the download flag lets it open
# without the "Open Anyway" step, for this copy only.
xattr -dr com.apple.quarantine "$DEST/$APP_NAME" 2>/dev/null || true

echo "Installed in $DEST. Opening Ear Tuner..."
open "$DEST/$APP_NAME"
echo "Look for the ear icon in the menu bar. On first launch Ear Tuner offers to install its sound driver."
