#!/usr/bin/env bash
# Publish a release the app's updater accepts:
#   1. bump VERSION, write docs/releases/<version>.md, commit;
#   2. scripts/release.sh
# Tests, builds with local paths stripped from the binary, signs it ("Rex Lights release"),
# zips it, signs the zip with the update key (~/.config/rex-lights-release/update.key,
# never in the repo), tags, pushes and uploads both files to GitHub releases.
set -euo pipefail
cd "$(dirname "$0")/.."
REPO="rampagege/rex-lights"
VERSION="$(tr -d '[:space:]' < VERSION)"
TAG="v$VERSION"
NOTES="docs/releases/$VERSION.md"
# The shell's GITHUB_TOKEN may be stale; the keychain login works.
gh_() { env -u GITHUB_TOKEN gh "$@"; }

[ -f "$HOME/.config/rex-lights-release/update.key" ] || { echo "no update key (RexLights release-keygen makes one)"; exit 1; }
[ -f "$NOTES" ] || { echo "write $NOTES first"; exit 1; }
git diff --quiet && git diff --cached --quiet || { echo "commit your changes first"; exit 1; }
case "$(git config user.email)" in
  *@users.noreply.github.com) ;;
  *) echo "this repo's git identity isn't the GitHub noreply address; public commits would carry it"; exit 1 ;;
esac
if gh_ release view "$TAG" --repo "$REPO" >/dev/null 2>&1; then echo "$TAG is already released"; exit 1; fi

swift test 2>&1 | tail -1
./scripts/make-signing-identity.sh >/dev/null
./scripts/build-app.sh --release
APP="build/Rex Lights.app"
BIN="$APP/Contents/MacOS/RexLights"
# (Counted, not `grep -q`: an early exit would fail `strings` and, under pipefail, the check.)
LEAKS=$(strings "$BIN" | grep -c -e "$HOME" -e "/Users/" || true)
if [ "$LEAKS" != "0" ]; then echo "the binary still names a local path ($LEAKS); not publishing"; exit 1; fi
codesign --verify --deep --strict "$APP"
[ "$(plutil -extract CFBundleShortVersionString raw -o - "$APP/Contents/Info.plist")" = "$VERSION" ] || { echo "the app isn't $VERSION"; exit 1; }

OUT="build/release-$VERSION"
rm -rf "$OUT"; mkdir -p "$OUT"
ZIP="$OUT/RexLights-$VERSION.zip"
ditto -c -k --keepParent "$APP" "$ZIP"
# The binary just built signs it, and checks the key matches the public key it carries.
"$BIN" release-sign "$ZIP" >/dev/null

git tag -a "$TAG" -m "Rex Lights $VERSION"
git push origin HEAD "$TAG"
gh_ release create "$TAG" "$ZIP" "$ZIP.sig" --repo "$REPO" --title "Rex Lights $VERSION" --notes-file "$NOTES"
echo "released $TAG"
