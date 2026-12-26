#!/bin/bash
# Makes EdgeSlide.dmg, a file you can send to anyone with a Mac.
# Works on Apple Silicon and Intel, macOS 13 or later.
set -euo pipefail
cd "$(dirname "$0")"

NAME="EdgeSlide"
OUT="$PWD/$NAME.dmg"
WORK="$(mktemp -d)"
MOUNT=""
cleanup() {
  if [ -n "$MOUNT" ]; then hdiutil detach "$MOUNT" -force >/dev/null 2>&1 || true; fi
  rm -rf "$WORK"
}
trap cleanup EXIT

mkdir -p "$WORK/dmg/.background"
bash bundle.sh "$WORK/dmg/$NAME.app" arm64 x86_64

# A plain signature on purpose: a personal Apple Development certificate would
# put your name in the app and would not be trusted on another Mac anyway.
codesign --force --sign - "$WORK/dmg/$NAME.app"
codesign --verify --strict "$WORK/dmg/$NAME.app"

ln -s /Applications "$WORK/dmg/Applications"
cp Resources/dmg-background.png "$WORK/dmg/.background/background.png"

echo "Making the disk image..."
hdiutil create -quiet -srcfolder "$WORK/dmg" -volname "$NAME" -fs HFS+ -format UDRW "$WORK/rw.dmg"
MOUNT="$(hdiutil attach "$WORK/rw.dmg" -readwrite -noverify -noautoopen | awk -F'\t' '/\/Volumes\// {print $NF; exit}')"
DISK="$(basename "$MOUNT")"

# Arrange the window. macOS may ask whether Terminal may control Finder. Where
# there is no Finder to ask, as on GitHub, use the arrangement saved earlier.
if [ -n "${CI:-}" ]; then
  cp Resources/dmg-window-layout "$MOUNT/.DS_Store"
elif ! osascript >/dev/null <<APPLESCRIPT
tell application "Finder"
  tell disk "$DISK"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set bounds of container window to {200, 120, 900, 648}
    set opts to the icon view options of container window
    set arrangement of opts to not arranged
    set icon size of opts to 112
    set text size of opts to 13
    set background picture of opts to file ".background:background.png"
    set position of item "$NAME.app" of container window to {190, 165}
    set position of item "Applications" of container window to {510, 165}
    update without registering applications
    delay 2
    close
  end tell
end tell
APPLESCRIPT
then
  cp Resources/dmg-window-layout "$MOUNT/.DS_Store"
fi

sync
hdiutil detach "$MOUNT" -quiet || hdiutil detach "$MOUNT" -force -quiet
MOUNT=""
rm -f "$OUT"
hdiutil convert -quiet "$WORK/rw.dmg" -format UDZO -o "$OUT"

echo "Done: $OUT"
[ -n "${CI:-}" ] || open -R "$OUT"
