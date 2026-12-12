#!/usr/bin/env bash
# Packs build/CleanSpace.app into build/CleanSpace-<version>.dmg (drag to Applications).
#
#   scripts/build-app.sh && scripts/make-dmg.sh
#   SIGN_ID="Developer ID Application: …" NOTARY_PROFILE=cleanspace scripts/make-dmg.sh
#
# NOTARY_PROFILE is a Keychain profile you create once yourself with
# `xcrun notarytool store-credentials`; no password ever goes in this script.
set -euo pipefail
cd "$(dirname "$0")/.."
APP="build/CleanSpace.app"
[ -d "$APP" ] || { echo "Build the app first: scripts/build-app.sh"; exit 1; }
codesign --verify --deep --strict "$APP"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$APP/Contents/Info.plist")"
DMG="build/CleanSpace-$VERSION.dmg"
STAGE="$(mktemp -d)"; trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/CleanSpace.app"
ln -s /Applications "$STAGE/Applications"
rm -f "$DMG"
hdiutil create -quiet -volname "CleanSpace" -srcfolder "$STAGE" -fs HFS+ -format UDZO "$DMG"
if [ -n "${SIGN_ID:-}" ]; then codesign --force --timestamp --sign "$SIGN_ID" "$DMG"; fi
if [ -n "${NOTARY_PROFILE:-}" ]; then
  xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$DMG"
else
  echo "! Not notarized: other Macs will refuse to open it. Needs an Apple Developer account."
fi
echo "✓ $DMG ($(du -h "$DMG" | cut -f1))"
