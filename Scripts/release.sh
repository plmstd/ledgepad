#!/bin/zsh
# Builds a Developer ID signed, notarized and stapled Ledgepad.app, plus the
# Sparkle update (ZIP + appcast.xml) for it. Publishing is a separate step:
# Scripts/publish.sh uploads it as a GitHub release of plmstd/ledgepad.
#
# Prerequisites (once per Mac):
#   xcrun notarytool store-credentials "ledgepad-notary" --team-id 2244MP44PP
#   Sparkle key "ledgepad" in the login keychain (see README › Updates)
#
# Usage:  Scripts/release.sh [release-notes.md]
# Output: build/release/Ledgepad.app, build/release/Ledgepad.zip
#         build/release/update/ (Ledgepad.zip, appcast.xml, release notes)
set -euo pipefail

cd "$(dirname "$0")/.."

NOTARY_PROFILE="${NOTARY_PROFILE:-ledgepad-notary}"
SPARKLE_ACCOUNT="${SPARKLE_ACCOUNT:-ledgepad}"
RELEASES_REPO="plmstd/ledgepad"
NOTES="${1:-}"
OUT="build/release"
ARCHIVE="$OUT/Ledgepad.xcarchive"
EXPORT="$OUT/export"
PACKAGES="build/SourcePackages"
SPARKLE_BIN="$PACKAGES/artifacts/sparkle/Sparkle/bin"

if [[ -n "$NOTES" && ! -f "$NOTES" ]]; then
  echo "Release notes not found: $NOTES" >&2
  exit 1
fi

rm -rf "$OUT"
mkdir -p "$OUT"

echo "==> Generating project"
xcodegen generate --quiet

echo "==> Archiving (Release, macOS)"
xcodebuild archive \
  -project Ledgepad.xcodeproj \
  -scheme Ledgepad \
  -configuration Release \
  -destination 'generic/platform=macOS' \
  -archivePath "$ARCHIVE" \
  -clonedSourcePackagesDirPath "$PACKAGES" \
  -allowProvisioningUpdates \
  -quiet

echo "==> Exporting with Developer ID"
xcodebuild -exportArchive \
  -archivePath "$ARCHIVE" \
  -exportPath "$EXPORT" \
  -exportOptionsPlist Config/ExportOptions-DeveloperID.plist \
  -allowProvisioningUpdates \
  -quiet

APP="$EXPORT/Ledgepad.app"
SUBMIT_ZIP="$OUT/Ledgepad-notarize.zip"

echo "==> Submitting for notarization"
ditto -c -k --keepParent "$APP" "$SUBMIT_ZIP"
xcrun notarytool submit "$SUBMIT_ZIP" --keychain-profile "$NOTARY_PROFILE" --wait

echo "==> Stapling"
xcrun stapler staple "$APP"
rm -f "$SUBMIT_ZIP"

mv "$APP" "$OUT/Ledgepad.app"
ditto -c -k --keepParent "$OUT/Ledgepad.app" "$OUT/Ledgepad.zip"

echo "==> Verifying"
spctl --assess --type execute --verbose=2 "$OUT/Ledgepad.app"
xcrun stapler validate "$OUT/Ledgepad.app"

VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$OUT/Ledgepad.app/Contents/Info.plist")
BUILD=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$OUT/Ledgepad.app/Contents/Info.plist")
TAG="v$VERSION"

echo "==> Sparkle update for $VERSION ($BUILD)"
# Every update is a full ZIP, so the appcast only needs the newest version.
UPDATE="$OUT/update"
mkdir -p "$UPDATE"
cp "$OUT/Ledgepad.zip" "$UPDATE/Ledgepad.zip"
[[ -n "$NOTES" ]] && cp "$NOTES" "$UPDATE/Ledgepad.md"
# generate_keys created the key, so it may read it from the keychain without a prompt.
# The private key exists as a file only for this step.
KEY_DIR=$(mktemp -d)
KEY_FILE="$KEY_DIR/key"
trap 'rm -P -f "$KEY_FILE" 2>/dev/null; rm -rf "$KEY_DIR"' EXIT
(umask 077; "$SPARKLE_BIN/generate_keys" --account "$SPARKLE_ACCOUNT" -x "$KEY_FILE" >/dev/null)
"$SPARKLE_BIN/generate_appcast" \
  --ed-key-file "$KEY_FILE" \
  --download-url-prefix "https://github.com/$RELEASES_REPO/releases/download/$TAG/" \
  --link "https://github.com/$RELEASES_REPO" \
  --embed-release-notes \
  "$UPDATE"
grep -q "sparkle:edSignature" "$UPDATE/appcast.xml" || { echo "appcast.xml is not signed" >&2; exit 1; }
rm -P -f "$KEY_FILE" 2>/dev/null; rm -rf "$KEY_DIR"

echo "Done: $OUT/Ledgepad.app ($OUT/Ledgepad.zip)"
echo "Update for $VERSION ($BUILD) in $UPDATE. Publish it with: Scripts/publish.sh"
