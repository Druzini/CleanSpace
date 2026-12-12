#!/usr/bin/env bash
# Builds a Universal (arm64 + x86_64) CleanSpace.app into ./build.
# Works with just the Command Line Tools — full Xcode is not required.
#
#   scripts/build-app.sh            # signs with your "Apple Development" identity if present
#                                   # (Xcode › Settings › Accounts), else "CleanSpace Development"
#                                   # (scripts/make-dev-cert.sh), otherwise ad-hoc. Apple Development
#                                   # carries a Team ID, so Keychain approvals survive rebuilds.
#   ARCHS="$(uname -m)" scripts/build-app.sh   # only for this Mac, twice as fast
#   SIGN_ID="Developer ID Application: …" scripts/build-app.sh   # for distribution
set -euo pipefail

cd "$(dirname "$0")/.."
APP_NAME="CleanSpace"
ARCHS="${ARCHS:-arm64 x86_64}"
BUILD_DIR="build"
APP="$BUILD_DIR/$APP_NAME.app"

BINARIES=()
for arch in $ARCHS; do
  echo "▸ Building $arch"
  swift build -c release --arch "$arch" --scratch-path ".build/$arch"
  BINARIES+=(".build/$arch/$arch-apple-macosx/release/$APP_NAME")
done

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "▸ Joining binaries"
lipo -create "${BINARIES[@]}" -output "$APP/Contents/MacOS/$APP_NAME"

cp "Sources/$APP_NAME/Resources/Info.plist" "$APP/Contents/Info.plist"
[ -f "Assets/AppIcon.icns" ] && cp "Assets/AppIcon.icns" "$APP/Contents/Resources/"
mkdir -p "$APP/Contents/Resources/Wallpapers" && cp Assets/Wallpapers/*.jpg "$APP/Contents/Resources/Wallpapers/"
# The Google OAuth client (Desktop app) ships inside the bundle so Sign in with
# Google works with no setup. The file is git-ignored; see Config/README.
[ -f "Config/google-client.json" ] && cp "Config/google-client.json" "$APP/Contents/Resources/google-client.json"

if [ -z "${SIGN_ID:-}" ]; then
  IDS="$(security find-identity -v -p codesigning)"
  # The identity's SHA-1, so two certificates with the same name can't make codesign stop.
  APPLE_DEV="$(printf '%s\n' "$IDS" | awk '/"Apple Development: /{print $2; exit}')"
  if [ -n "$APPLE_DEV" ]; then
    SIGN_ID="$APPLE_DEV"
  elif printf '%s\n' "$IDS" | grep -q "CleanSpace Development"; then
    SIGN_ID="CleanSpace Development"
  fi
fi
echo "▸ Signing (${SIGN_ID:-ad-hoc})"
# Apple only notarizes builds with a secure timestamp.
case "${SIGN_ID:-}" in "Developer ID"*) STAMP="--timestamp";; *) STAMP="--timestamp=none";; esac
codesign --force --options runtime "$STAMP" \
  --entitlements "Sources/$APP_NAME/Resources/$APP_NAME.entitlements" \
  --sign "${SIGN_ID:--}" "$APP"

lipo -info "$APP/Contents/MacOS/$APP_NAME"
echo "✓ $APP"
