#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
BUILD="$ROOT/build"
APP="$BUILD/Take It.app"
SDK="$(xcrun --show-sdk-path)"
TARGET="arm64-apple-macos13.0"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "→ compilation"
swiftc \
  -O \
  -swift-version 5 \
  -target "$TARGET" \
  -sdk "$SDK" \
  -framework AppKit \
  -framework WebKit \
  -framework CFNetwork \
  "$ROOT"/Sources/*.swift \
  -o "$APP/Contents/MacOS/Take It"

cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
if [ -f "$ROOT/Resources/AppIcon.icns" ]; then
  cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
fi
if [ -f "$ROOT/Resources/LauncherGlyph.png" ]; then
  cp "$ROOT/Resources/LauncherGlyph.png" "$APP/Contents/Resources/LauncherGlyph.png"
fi
printf 'APPL????' > "$APP/Contents/PkgInfo"

echo "→ signature ad-hoc"
codesign --force --sign - --timestamp=none "$APP" >/dev/null 2>&1

echo "✓ $APP"
