#!/bin/zsh
# Builds an ad-hoc signed Ledgepad for iOS (Release: CloudKit Production, production push) and
# installs it on a paired device over the network.
#
# Debug builds from Xcode get the *development* push environment, so CloudKit's pushes from the
# Production database do not reach them; this build behaves like the App Store version.
#
# Usage: Scripts/install-ios.sh <device id or name>   (see `xcrun devicectl list devices`)
set -euo pipefail

cd "$(dirname "$0")/.."

DEVICE="${1:?Usage: Scripts/install-ios.sh <device id or name>}"
OUT="build/ios-adhoc"
ARCHIVE="$OUT/Ledgepad.xcarchive"

rm -rf "$OUT"
mkdir -p "$OUT"

echo "==> Generating project"
xcodegen generate --quiet

echo "==> Archiving (Release, iOS)"
xcodebuild archive \
  -project Ledgepad.xcodeproj \
  -scheme Ledgepad \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -archivePath "$ARCHIVE" \
  -allowProvisioningUpdates \
  -quiet

echo "==> Exporting (ad hoc)"
xcodebuild -exportArchive \
  -archivePath "$ARCHIVE" \
  -exportPath "$OUT/export" \
  -exportOptionsPlist Config/ExportOptions-iOS-AdHoc.plist \
  -allowProvisioningUpdates \
  -quiet

IPA=$(ls "$OUT"/export/*.ipa | head -1)
echo "==> Installing $IPA"
xcrun devicectl device install app --device "$DEVICE" "$IPA"
echo "Done."
