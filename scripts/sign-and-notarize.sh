#!/usr/bin/env bash
set -euo pipefail

# Signs CliCla.app with Developer ID Application + Hardened Runtime, notarizes and staples it,
# then packs the stapled app into the ZIP (in-app update, Homebrew) and the DMG.
# Gatekeeper must accept both; any refusal stops the script.
# The ZIP still needs its Ed25519 signature: swift scripts/sign-release.swift build/CliCla-<version>.zip
#
# Required environment variables:
#   DEVELOPER_ID_IDENTITY  e.g. "Developer ID Application: Your Name (TEAMID)"
#   NOTARY_KEYCHAIN_PROFILE  e.g. "clicla-notary" (created via `xcrun notarytool store-credentials`)

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

: "${DEVELOPER_ID_IDENTITY:?Set DEVELOPER_ID_IDENTITY (e.g. 'Developer ID Application: Name (TEAMID)')}"
: "${NOTARY_KEYCHAIN_PROFILE:?Set NOTARY_KEYCHAIN_PROFILE (created with xcrun notarytool store-credentials)}"

VERSION="$(tr -d '[:space:]' < VERSION)"
mkdir -p build
STAGE_DIR="$(mktemp -d /tmp/clicla-notary.XXXXXX)"
trap 'rm -rf "$STAGE_DIR"' EXIT
APP_DIR="$STAGE_DIR/CliCla.app"
DMG_PATH="$ROOT_DIR/build/CliCla-${VERSION}.dmg"
ZIP_PATH="$ROOT_DIR/build/CliCla-${VERSION}.zip"

echo "1/5 Building release CliCla.app..."
"$ROOT_DIR/scripts/build-app.sh" "$APP_DIR"

echo "2/5 Signing CliCla.app with Hardened Runtime..."
codesign --force --options runtime --timestamp --identifier com.clicla.cli --sign "$DEVELOPER_ID_IDENTITY" "$APP_DIR/Contents/Helpers/clicla"
codesign --force --options runtime --timestamp --sign "$DEVELOPER_ID_IDENTITY" "$APP_DIR"
codesign --verify --deep --strict --verbose=2 "$APP_DIR"

notarize() {
  xcrun notarytool submit "$1" --keychain-profile "$NOTARY_KEYCHAIN_PROFILE" --wait
}

echo "3/5 Notarizing the app..."
ditto -c -k --sequesterRsrc --keepParent "$APP_DIR" "$ZIP_PATH"
notarize "$ZIP_PATH"
xcrun stapler staple "$APP_DIR"
spctl --assess --type execute --verbose=2 "$APP_DIR"

echo "4/5 Packing the stapled app..."
rm -f "$ZIP_PATH"
ditto -c -k --sequesterRsrc --keepParent "$APP_DIR" "$ZIP_PATH"
ln -s /Applications "$STAGE_DIR/Applications"
hdiutil create -volname "CliCla ${VERSION}" -srcfolder "$STAGE_DIR" -ov -format UDZO "$DMG_PATH"
codesign --force --timestamp --sign "$DEVELOPER_ID_IDENTITY" "$DMG_PATH"

echo "5/5 Notarizing the DMG..."
notarize "$DMG_PATH"
xcrun stapler staple "$DMG_PATH"
spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG_PATH"
for file in "$ZIP_PATH" "$DMG_PATH"; do
  (cd build && shasum -a 256 "$(basename "$file")" > "$(basename "$file").sha256")
done

echo "Notarized and ready: $ZIP_PATH, $DMG_PATH"
