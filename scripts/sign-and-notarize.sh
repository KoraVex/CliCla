#!/usr/bin/env bash
set -euo pipefail

# Signs CliCla.app with Developer ID Application + Hardened Runtime,
# builds the DMG, submits to Apple Notary Service, staples the ticket,
# and verifies with Gatekeeper (spctl).
#
# Required environment variables:
#   DEVELOPER_ID_IDENTITY  e.g. "Developer ID Application: Your Name (TEAMID)"
#   NOTARY_KEYCHAIN_PROFILE  e.g. "clicla-notary" (created via `xcrun notarytool store-credentials`)

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

: "${DEVELOPER_ID_IDENTITY:?Set DEVELOPER_ID_IDENTITY (e.g. 'Developer ID Application: Name (TEAMID)')}"
: "${NOTARY_KEYCHAIN_PROFILE:?Set NOTARY_KEYCHAIN_PROFILE (created with xcrun notarytool store-credentials)}"

VERSION="${CLICLA_VERSION:-1.3.0}"
APP_DIR="$ROOT_DIR/build/CliCla.app"
DMG_PATH="$ROOT_DIR/build/CliCla-${VERSION}.dmg"

echo "1/5 Building release CliCla.app..."
"$ROOT_DIR/scripts/build-app.sh"

echo "2/5 Signing CliCla.app with Hardened Runtime..."
codesign --force --deep --options runtime --timestamp \
  --sign "$DEVELOPER_ID_IDENTITY" \
  "$APP_DIR"
codesign --verify --deep --strict --verbose=2 "$APP_DIR"

echo "3/5 Creating signed DMG..."
STAGE_DIR="$ROOT_DIR/build/dmg-stage"
rm -rf "$STAGE_DIR" "$DMG_PATH"
mkdir -p "$STAGE_DIR"
cp -R "$APP_DIR" "$STAGE_DIR/CliCla.app"
ln -s /Applications "$STAGE_DIR/Applications"
hdiutil create -volname "CliCla ${VERSION}" -srcfolder "$STAGE_DIR" -ov -format UDZO "$DMG_PATH"
rm -rf "$STAGE_DIR"

codesign --force --timestamp --sign "$DEVELOPER_ID_IDENTITY" "$DMG_PATH"

echo "4/5 Submitting DMG to Apple Notary Service..."
xcrun notarytool submit "$DMG_PATH" \
  --keychain-profile "$NOTARY_KEYCHAIN_PROFILE" \
  --wait

echo "5/5 Stapling notarization ticket & verifying Gatekeeper..."
xcrun stapler staple "$DMG_PATH"
xcrun stapler validate "$DMG_PATH"
spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG_PATH" || true

echo "Release artifact notarized and ready: $DMG_PATH"
