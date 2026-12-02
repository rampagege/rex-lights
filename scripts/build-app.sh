#!/usr/bin/env bash
# Builds "Rex Lights.app" into ./build.
#   scripts/build-app.sh            build only
#   scripts/build-app.sh --install  also copy to ~/Applications and launch it
#   scripts/build-app.sh --release  the build scripts/release.sh publishes: no local
#                                   paths or debug symbols in the binary, signed with
#                                   the "Rex Lights release" identity
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$PWD"
APP="$ROOT/build/Rex Lights.app"
BUNDLE_ID="dev.rexlights.RexLights"
VERSION="$(tr -d '[:space:]' < VERSION)"
RELEASE=false
INSTALL=false
for arg in "$@"; do
  case "$arg" in
    --release) RELEASE=true ;;
    --install) INSTALL=true ;;
    *) echo "unknown option $arg"; exit 1 ;;
  esac
done

if $RELEASE; then
  # Its own build folder, with this checkout and the home folder written as . and ~.
  FLAGS=(-c release --product RexLights --scratch-path "$ROOT/.build/dist"
         -Xswiftc -file-prefix-map -Xswiftc "$ROOT=." -Xswiftc -file-prefix-map -Xswiftc "$HOME=~")
  swift build "${FLAGS[@]}"
  BIN="$(swift build "${FLAGS[@]}" --show-bin-path)/RexLights"
else
  swift build -c release --product RexLights
  BIN="$(swift build -c release --show-bin-path)/RexLights"
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/RexLights"
# Debug symbols name the object files by their full paths.
$RELEASE && strip -S -x "$APP/Contents/MacOS/RexLights"
# The icon is drawn by the app's own code (BrandMark.swift), at build time.
ICONS="$(mktemp -d)"
"$BIN" app-icon "$ICONS/AppIcon.iconset"
iconutil -c icns "$ICONS/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$ICONS"
# Text lives in code (L("English", "中文")); these folders only tell macOS
# which languages exist, so per-app language in System Settings offers both.
for lang in en zh-Hans; do
  mkdir -p "$APP/Contents/Resources/$lang.lproj"
  printf '"CFBundleDisplayName" = "Rex Lights";\n' > "$APP/Contents/Resources/$lang.lproj/InfoPlist.strings"
done

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Rex Lights</string>
  <key>CFBundleDisplayName</key><string>Rex Lights</string>
  <key>CFBundleIdentifier</key><string>${BUNDLE_ID}</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key><array><string>en</string><string>zh-Hans</string></array>
  <key>CFBundleExecutable</key><string>RexLights</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

if $RELEASE; then
  codesign --force --timestamp=none --sign "Rex Lights release" "$APP" >/dev/null
else
  codesign --force --sign - "$APP" >/dev/null
fi
echo "Built: $APP ($VERSION)"

if $INSTALL; then
  DEST="$HOME/Applications/Rex Lights.app"
  mkdir -p "$HOME/Applications"
  pkill -x RexLights 2>/dev/null || true
  rm -rf "$DEST"
  cp -R "$APP" "$DEST"
  open "$DEST"
  echo "Installed and launched: $DEST"
fi
