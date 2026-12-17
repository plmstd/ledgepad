#!/bin/zsh
# Publishes the update built by Scripts/release.sh as a GitHub release of the
# public repo plmstd/ledgepad. Installed copies pick it up through
# https://github.com/plmstd/ledgepad/releases/latest/download/appcast.xml
# (checked once a day) and install it on their own.
#
# Usage: Scripts/publish.sh
set -euo pipefail

cd "$(dirname "$0")/.."

RELEASES_REPO="plmstd/ledgepad"
OUT="build/release"
UPDATE="$OUT/update"
APP="$OUT/Ledgepad.app"

[[ -f "$UPDATE/appcast.xml" && -f "$UPDATE/Ledgepad.zip" ]] || { echo "No update found. Run Scripts/release.sh first." >&2; exit 1; }

VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")
BUILD=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$APP/Contents/Info.plist")
TAG="v$VERSION"

echo "==> Checking $VERSION ($BUILD)"
spctl --assess --type execute "$APP"
grep -q "<sparkle:version>$BUILD</sparkle:version>" "$UPDATE/appcast.xml" || { echo "appcast.xml doesn't match the app's build $BUILD" >&2; exit 1; }
if gh release view "$TAG" -R "$RELEASES_REPO" >/dev/null 2>&1; then
  echo "Release $TAG already exists in $RELEASES_REPO. Bump the version first." >&2
  exit 1
fi
# Sparkle compares build numbers: the new one must be higher than the published one.
PUBLISHED=$(curl -fsL "https://github.com/$RELEASES_REPO/releases/latest/download/appcast.xml" 2>/dev/null \
  | sed -n 's:.*<sparkle\:version>\([0-9]*\)</sparkle\:version>.*:\1:p' | head -1 || true)
if [[ -n "$PUBLISHED" && "$BUILD" -le "$PUBLISHED" ]]; then
  echo "Build $BUILD is not newer than the published build $PUBLISHED." >&2
  exit 1
fi

NOTES_FILE=$(mktemp)
if [[ -f "$UPDATE/Ledgepad.md" ]]; then cp "$UPDATE/Ledgepad.md" "$NOTES_FILE"; else echo "Ledgepad $VERSION" > "$NOTES_FILE"; fi

echo "==> Publishing $TAG to $RELEASES_REPO"
gh release create "$TAG" -R "$RELEASES_REPO" \
  --title "Ledgepad $VERSION" \
  --notes-file "$NOTES_FILE" \
  --latest \
  "$UPDATE/Ledgepad.zip" "$UPDATE/appcast.xml"
rm -f "$NOTES_FILE"

echo "Done: https://github.com/$RELEASES_REPO/releases/tag/$TAG"
