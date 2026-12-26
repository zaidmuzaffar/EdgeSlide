#!/bin/bash
# Builds EdgeSlide.app, unsigned. Used by install.sh and make-dmg.sh.
#   bundle.sh <path/to/EdgeSlide.app> <arch> [arch...]
set -euo pipefail
cd "$(dirname "$0")"

APP="$1"
shift

if ! xcrun --find swiftc >/dev/null 2>&1; then
  echo "Swift compiler not found. Run this first:  xcode-select --install"
  exit 1
fi

BUILD="$(mktemp -d)"
trap 'rm -rf "$BUILD"' EXIT

SLICES=()
for ARCH in "$@"; do
  echo "Building for $ARCH..."
  xcrun swiftc -O -swift-version 5 -parse-as-library \
    -target "$ARCH-apple-macos13.0" \
    -module-name EdgeSlide \
    Sources/*.swift -o "$BUILD/EdgeSlide-$ARCH"
  SLICES+=("$BUILD/EdgeSlide-$ARCH")
done
xcrun lipo -create "${SLICES[@]}" -output "$BUILD/EdgeSlide"

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp "$BUILD/EdgeSlide" "$APP/Contents/MacOS/EdgeSlide"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>com.zaid.edgeslide</string>
  <key>CFBundleName</key><string>EdgeSlide</string>
  <key>CFBundleExecutable</key><string>EdgeSlide</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>2.6</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
</dict>
</plist>
PLIST
