#!/bin/bash
# Makes the disk image people download: Inkwell and an Applications shortcut on a background that says what to do.
#
#   scripts/make_dmg.sh dist/Inkwell.app dist/Inkwell.dmg
#
# The window layout is set by asking Finder; if that isn't allowed (no Automation permission, or no login session), the
# image is still made, just with Finder's plain window.
set -euo pipefail
APP="$1"; OUT="$2"; VOL="Inkwell"
cd "$(dirname "$0")/.."
STAGE="$(mktemp -d)"; RW="$(mktemp -u).dmg"
trap 'rm -rf "$STAGE" "$RW"' EXIT
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
mkdir "$STAGE/.background"
cp Resources/dmg-background.tiff "$STAGE/.background/background.tiff"

# An old mount of the same name would get in the way.
[ -d "/Volumes/$VOL" ] && hdiutil detach "/Volumes/$VOL" -quiet -force 2>/dev/null || true
hdiutil create -srcfolder "$STAGE" -volname "$VOL" -fs HFS+ -format UDRW -ov "$RW" >/dev/null 2>&1
DEV="$(hdiutil attach "$RW" -readwrite -noverify -noautoopen 2>/dev/null | awk '/Apple_HFS/ {print $1; exit}')"
if [ -n "$DEV" ] && [ -d "/Volumes/$VOL" ]; then
  osascript >/dev/null 2>&1 <<OSA || echo "make_dmg: Finder layout skipped (plain window)" >&2
tell application "Finder"
  tell disk "$VOL"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set the bounds of container window to {200, 120, 860, 548}
    set opts to the icon view options of container window
    set arrangement of opts to not arranged
    set icon size of opts to 112
    set text size of opts to 13
    set background picture of opts to file ".background:background.tiff"
    set position of item "Inkwell.app" of container window to {170, 220}
    set position of item "Applications" of container window to {490, 220}
    update without registering applications
    delay 1
    close
  end tell
end tell
OSA
  sync
  hdiutil detach "$DEV" -quiet 2>/dev/null || hdiutil detach "$DEV" -force -quiet 2>/dev/null || true
fi
rm -f "$OUT"
hdiutil convert "$RW" -format UDZO -imagekey zlib-level=9 -o "$OUT" >/dev/null 2>&1
echo "Disk image: $OUT"
