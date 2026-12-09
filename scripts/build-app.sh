#!/usr/bin/env bash
# Builds a Universal (arm64 + x86_64) CleanSpace.app into ./build.
# Works with just the Command Line Tools — full Xcode is not required.
#
#   scripts/build-app.sh            # signs with "CleanSpace Development" if present
#                                   # (scripts/make-dev-cert.sh), otherwise ad-hoc
#   SIGN_ID="Developer ID Application: …" scripts/build-app.sh   # for distribution
set -euo pipefail

cd "$(dirname "$0")/.."
APP_NAME="CleanSpace"
BUILD_DIR="build"
APP="$BUILD_DIR/$APP_NAME.app"

for arch in arm64 x86_64; do
  echo "▸ Building $arch"
  swift build -c release --arch "$arch" --scratch-path ".build/$arch"
done

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "▸ Creating universal binary"
lipo -create \
  ".build/arm64/arm64-apple-macosx/release/$APP_NAME" \
  ".build/x86_64/x86_64-apple-macosx/release/$APP_NAME" \
  -output "$APP/Contents/MacOS/$APP_NAME"

cp "Sources/$APP_NAME/Resources/Info.plist" "$APP/Contents/Info.plist"
[ -f "Assets/AppIcon.icns" ] && cp "Assets/AppIcon.icns" "$APP/Contents/Resources/"
# The Google OAuth client (Desktop app) ships inside the bundle so Sign in with
# Google works with no setup. The file is git-ignored; see Config/README.
[ -f "Config/google-client.json" ] && cp "Config/google-client.json" "$APP/Contents/Resources/google-client.json"

if [ -z "${SIGN_ID:-}" ] && security find-identity -v -p codesigning | grep -q "CleanSpace Development"; then
  SIGN_ID="CleanSpace Development"
fi
echo "▸ Signing (${SIGN_ID:-ad-hoc})"
codesign --force --options runtime --timestamp=none \
  --entitlements "Sources/$APP_NAME/Resources/$APP_NAME.entitlements" \
  --sign "${SIGN_ID:--}" "$APP"

lipo -info "$APP/Contents/MacOS/$APP_NAME"
echo "✓ $APP"
