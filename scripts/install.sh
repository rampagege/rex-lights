#!/bin/sh
# Install or update Rex Lights from GitHub Releases on macOS 14+.
#
# Usage:
#   curl -fsSL https://raw.githubusercontent.com/rampagege/rex-lights/main/scripts/install.sh | sh
#
# Environment variables:
#   REXLIGHTS_VERSION       Release version to install (default: latest), e.g. 1.5.1
#   REXLIGHTS_INSTALL_DIR   Destination folder (default: /Applications, or ~/Applications if not writable)
#   REXLIGHTS_NO_LAUNCH     Set to 1 to install without launching the app
set -eu

REPO="rampagege/rex-lights"
APP_NAME="Rex Lights.app"
BUNDLE_ID="dev.rexlights.RexLights"

fail() {
  printf 'rex-lights: %s\n' "$1" >&2
  exit 1
}

[ "$(uname -s)" = "Darwin" ] || fail "Rex Lights requires macOS 14 or later."

MACOS_VER="$(/usr/bin/sw_vers -productVersion)"
MACOS_MAJOR="${MACOS_VER%%.*}"
case "$MACOS_MAJOR" in
  ''|*[!0-9]*) fail "Could not determine macOS version ($MACOS_VER)." ;;
esac
[ "$MACOS_MAJOR" -ge 14 ] || fail "Rex Lights requires macOS 14 or later (found macOS $MACOS_VER)."

VERSION="${REXLIGHTS_VERSION:-${1:-}}"
if [ -n "$VERSION" ]; then
  VERSION="${VERSION#v}"
else
  LATEST_URL="$(/usr/bin/curl -fsSL -o /dev/null -w '%{url_effective}' "https://github.com/$REPO/releases/latest")" \
    || fail "Could not determine latest release from GitHub."
  case "$LATEST_URL" in
    */releases/tag/*) VERSION="${LATEST_URL##*/releases/tag/}" ;;
    *) fail "No GitHub release found for $REPO." ;;
  esac
  VERSION="${VERSION#v}"
fi

case "$VERSION" in
  ''|*/*|*[[:space:]]*) fail "Invalid release version: $VERSION" ;;
esac

if [ -n "${REXLIGHTS_INSTALL_DIR:-}" ]; then
  INSTALL_DIR="$REXLIGHTS_INSTALL_DIR"
elif [ -w /Applications ]; then
  INSTALL_DIR="/Applications"
else
  INSTALL_DIR="$HOME/Applications"
fi
mkdir -p "$INSTALL_DIR"
[ -w "$INSTALL_DIR" ] || fail "Install directory is not writable: $INSTALL_DIR"

WORK="$(/usr/bin/mktemp -d "${TMPDIR:-/tmp}/rex-lights-install.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM

ZIP_URL="https://github.com/$REPO/releases/download/v$VERSION/RexLights-$VERSION.zip"
ZIP_FILE="$WORK/RexLights-$VERSION.zip"

printf 'Downloading Rex Lights %s...\n' "$VERSION"
/usr/bin/curl -fsSL -o "$ZIP_FILE" "$ZIP_URL" \
  || fail "Download failed: $ZIP_URL"

/usr/bin/ditto -x -k "$ZIP_FILE" "$WORK" \
  || fail "Could not unpack $ZIP_FILE."

APP="$WORK/$APP_NAME"
PLIST="$APP/Contents/Info.plist"
[ -d "$APP" ] && [ -f "$PLIST" ] && [ -x "$APP/Contents/MacOS/RexLights" ] \
  || fail "Release archive does not contain a valid $APP_NAME."

FOUND_ID="$(/usr/bin/plutil -extract CFBundleIdentifier raw -o - "$PLIST" 2>/dev/null || true)"
[ "$FOUND_ID" = "$BUNDLE_ID" ] \
  || fail "Unexpected bundle identifier: ${FOUND_ID:-none}"

FOUND_VER="$(/usr/bin/plutil -extract CFBundleShortVersionString raw -o - "$PLIST" 2>/dev/null || true)"
[ "$FOUND_VER" = "$VERSION" ] \
  || fail "Bundle version ($FOUND_VER) does not match release ($VERSION)."

/usr/bin/codesign --verify --deep --strict "$APP" >/dev/null 2>&1 \
  || fail "App bundle failed code signature verification."

DEST="$INSTALL_DIR/$APP_NAME"
if [ -e "$DEST" ] || [ "${REXLIGHTS_NO_LAUNCH:-0}" != "1" ]; then
  if /usr/bin/pgrep -x RexLights >/dev/null 2>&1; then
    printf 'Stopping running Rex Lights...\n'
    /usr/bin/pkill -x RexLights 2>/dev/null || true
    i=0
    while /usr/bin/pgrep -x RexLights >/dev/null 2>&1 && [ "$i" -lt 25 ]; do
      sleep 0.2
      i=$((i + 1))
    done
  fi
fi

BACKUP="$WORK/previous.app"
if [ -e "$DEST" ]; then
  mv "$DEST" "$BACKUP" || fail "Could not replace existing $DEST."
fi

if ! mv "$APP" "$DEST"; then
  if [ -e "$BACKUP" ]; then
    mv "$BACKUP" "$DEST" 2>/dev/null || true
  fi
  fail "Could not move $APP_NAME into $INSTALL_DIR."
fi

/usr/bin/xattr -dr com.apple.quarantine "$DEST" 2>/dev/null || true

printf 'Installed Rex Lights %s to %s\n' "$VERSION" "$DEST"

if [ "${REXLIGHTS_NO_LAUNCH:-0}" != "1" ]; then
  /usr/bin/open "$DEST"
  printf 'Launched Rex Lights.\n'
fi

printf '\nNext step: in Rex, open Settings -> General and turn on Remote Control\n'
printf 'so clicking a light switches straight to that agent'\''s session.\n'
