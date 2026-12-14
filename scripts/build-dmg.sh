#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

"$ROOT_DIR/scripts/build-app.sh"

VERSION="1.2.0"
STAGE_DIR="$ROOT_DIR/build/dmg-stage"
DMG_PATH="$ROOT_DIR/build/CliCla-${VERSION}.dmg"

rm -rf "$STAGE_DIR" "$DMG_PATH"
mkdir -p "$STAGE_DIR"
cp -R "$ROOT_DIR/build/CliCla.app" "$STAGE_DIR/CliCla.app"
ln -s /Applications "$STAGE_DIR/Applications"

echo "Creating $DMG_PATH ..."
hdiutil create \
  -volname "CliCla ${VERSION}" \
  -srcfolder "$STAGE_DIR" \
  -ov \
  -format UDZO \
  "$DMG_PATH"

rm -rf "$STAGE_DIR"
echo "Done! Distributable DMG ready at: $DMG_PATH"
