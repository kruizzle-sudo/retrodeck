#!/bin/bash
# Archive RetroDeck and upload it to App Store Connect (TestFlight).
# Prereqs: Apple ID signed in under Xcode > Settings > Accounts, and an App Store Connect app record
# for the bundle ID in project.yml. Xcode bumps the build number itself.
#
#   scripts/testflight.sh                 normal build
#   STAMP_SDK=27.1 scripts/testflight.sh  stopgap for machines without Xcode 27.1: rewrites the SDK version
#                                         recorded in the binary (LC_BUILD_VERSION) so iOS 27 treats the app as
#                                         linked against that SDK and lets it resize on iPhone Duo. Use a real
#                                         Xcode 27.1 build as soon as you have one.
set -euo pipefail
cd "$(dirname "$0")/.."
xcodegen generate
rm -rf build/RetroDeck.xcarchive build/export
xcodebuild archive -project RetroDeck.xcodeproj -scheme RetroDeck -destination 'generic/platform=iOS' \
  -archivePath build/RetroDeck.xcarchive -allowProvisioningUpdates

if [ -n "${STAMP_SDK:-}" ]; then
  BIN=build/RetroDeck.xcarchive/Products/Applications/RetroDeck.app/RetroDeck
  MINOS=$(vtool -show-build "$BIN" | awk '/minos/{print $2}')
  vtool -set-build-version ios "$MINOS" "$STAMP_SDK" -replace -output "$BIN.patched" "$BIN"
  mv "$BIN.patched" "$BIN"
  vtool -show-build "$BIN" | grep -E "minos|sdk"
fi

xcodebuild -exportArchive -archivePath build/RetroDeck.xcarchive \
  -exportOptionsPlist scripts/ExportOptions.plist -exportPath build/export -allowProvisioningUpdates
echo "Uploaded. Processing takes a few minutes; then add testers in App Store Connect > TestFlight."
