#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

VERSION="$(tr -d '[:space:]' < "$ROOT_DIR/VERSION")"
ARCH="${CLICLA_ARCH:-$(uname -m)}"
APP_DIR="${1:-$ROOT_DIR/build/CliCla.app}"

compute_app_hash() {
    (
        cd "$ROOT_DIR"
        {
            printf 'VERSION\0'
            printf 'Package.swift\0'
            printf 'scripts/build-app.sh\0'
            printf 'scripts/generate-icon.swift\0'
            find Sources -type f -print0
        } | LC_ALL=C sort -z | xargs -0 shasum -a 256 | shasum -a 256 | awk '{print $1}'
    )
}

echo "Building CliClaApp v${VERSION} (${ARCH}, release)..."
swift build -c release --arch "$ARCH" --product CliClaApp

BIN_PATH="$ROOT_DIR/.build/release/CliClaApp"
if [[ ! -x "$BIN_PATH" ]]; then
    BIN_PATH="$ROOT_DIR/.build/${ARCH}-apple-macosx/release/CliClaApp"
fi

rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

cp "$BIN_PATH" "$APP_DIR/Contents/MacOS/CliClaApp"
strip -x "$APP_DIR/Contents/MacOS/CliClaApp" 2>/dev/null || true

# Generate native AppIcon.icns
ICONSET_DIR="$(mktemp -d "/tmp/clicla-iconset.XXXXXX")/AppIcon.iconset"
swift "$ROOT_DIR/scripts/generate-icon.swift" "$ICONSET_DIR"
iconutil -c icns "$ICONSET_DIR" -o "$APP_DIR/Contents/Resources/AppIcon.icns"
rm -rf "$(dirname "$ICONSET_DIR")"

# Write canonical workspace hash for update.sh
compute_app_hash > "$APP_DIR/Contents/Resources/app.sha256"

cat > "$APP_DIR/Contents/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>ru</string>
    <key>CFBundleExecutable</key>
    <string>CliClaApp</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.clicla.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>CliCla</string>
    <key>CFBundleDisplayName</key>
    <string>CliCla</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${VERSION}</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
EOF

# Strip extended attributes strictly BEFORE signing, then ad-hoc sign
xattr -cr "$APP_DIR" 2>/dev/null || true
codesign --force --deep --sign - "$APP_DIR" >/dev/null 2>&1 || true

echo "Done! App bundle created at: $APP_DIR (v${VERSION})"
