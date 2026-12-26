#!/bin/bash
# Builds EdgeSlide and installs it in ~/Applications. No sudo needed.
set -euo pipefail
cd "$(dirname "$0")"

BUNDLE_ID="com.zaid.edgeslide"
APP="$HOME/Applications/EdgeSlide.app"

BUILD="$(mktemp -d)"
trap 'rm -rf "$BUILD"' EXIT
bash bundle.sh "$BUILD/EdgeSlide.app" "$(uname -m)"

echo "Installing..."
pkill -x EdgeSlide 2>/dev/null || true
mkdir -p "$APP"
cp -R "$BUILD/EdgeSlide.app/." "$APP/"

# Your own Apple Development certificate, if Xcode made one, keeps permissions
# valid after an update. Otherwise use a plain local signature.
IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | awk '/Apple Development/ {print $2; exit}' || true)"
if [ -n "$IDENTITY" ] && codesign --force --sign "$IDENTITY" "$APP" 2>/dev/null; then
  echo "Signed with your Apple Development certificate."
else
  codesign --force --sign - "$APP"
fi

# Version 1.0 asked for Accessibility. It is not needed any more, so remove
# any old entry, for EdgeSlide only.
tccutil reset Accessibility "$BUNDLE_ID" >/dev/null 2>&1 || true

# Make Finder notice a changed icon.
touch "$APP"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP" 2>/dev/null || true

open "$APP"
echo "Done. Look for the colourful EdgeSlide icon in the menu bar."
