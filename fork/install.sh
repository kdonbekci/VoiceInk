#!/bin/bash
# Build the fork with upstream's `make local` and install it as "/Applications/VoiceInk Fork.app",
# next to (never over) the official /Applications/VoiceInk.app.
# Extra arguments go to make, e.g. fork/install.sh LOCAL_CODESIGN_IDENTITY=-
set -euo pipefail

cd "$(dirname "$0")/.."

FORK_ID="design.wiggle.VoiceInk"
BUILT="$HOME/Downloads/VoiceInk.app"
DEST="/Applications/VoiceInk Fork.app"

make local "$@"

built_id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$BUILT/Contents/Info.plist")
if [ "$built_id" != "$FORK_ID" ]; then
    echo "Refusing to install: $BUILT has bundle ID $built_id, expected $FORK_ID."
    echo "Check that LocalBuild.xcconfig still ends with the fork/Fork.xcconfig include."
    exit 1
fi

# Both apps' executables are named VoiceInk, so match the fork by its path, never by name.
if pgrep -f "$DEST/Contents/MacOS/" >/dev/null; then
    echo "Quitting the running fork..."
    osascript -e "tell application id \"$FORK_ID\" to quit"
    for _ in $(seq 1 20); do pgrep -f "$DEST/Contents/MacOS/" >/dev/null || break; sleep 0.5; done
fi

rm -rf "$DEST"
ditto "$BUILT" "$DEST"
rm -rf "$BUILT"
echo ""
echo "Installed $DEST ($FORK_ID). Ignore the ~/Downloads path printed above."
echo "Open with: open \"$DEST\""
