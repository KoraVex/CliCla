#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

VERSION="$(tr -d '[:space:]' < "$ROOT_DIR/VERSION")"
DMG_PATH="$ROOT_DIR/build/CliCla-${VERSION}.dmg"

mkdir -p "$ROOT_DIR/build"
# Keep packaging copies out of Spotlight and remove them even on failure.
STAGE_DIR="$(mktemp -d /tmp/clicla-dmg.XXXXXX)"
trap 'rm -rf "$STAGE_DIR"' EXIT
"$ROOT_DIR/scripts/build-app.sh" "$STAGE_DIR/CliCla.app"
codesign --verify --deep --strict "$STAGE_DIR/CliCla.app"
ln -s /Applications "$STAGE_DIR/Applications"

echo "Creating $DMG_PATH ..."
hdiutil create \
  -volname "CliCla ${VERSION}" \
  -srcfolder "$STAGE_DIR" \
  -ov \
  -format UDZO \
  "$DMG_PATH"

echo "Done! Distributable DMG ready at: $DMG_PATH"
