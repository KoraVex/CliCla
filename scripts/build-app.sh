#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

VERSION="$(tr -d '[:space:]' < "$ROOT_DIR/VERSION")"
# Apple silicon only. A Rosetta terminal reports x86_64, so the processor is not detected here.
ARCH="arm64"
# Runnable build products stay outside LaunchServices-indexed project folders.
STAGE=""
cleanup() {
    [[ -z "$STAGE" ]] || rm -rf -- "$STAGE"
}
trap cleanup EXIT
if [[ $# -eq 0 ]]; then
    STAGE="$(mktemp -d /tmp/clicla-package.XXXXXX)"
    APP_DIR="$STAGE/CliCla.app"
else
    parent="$(cd "$(dirname "$1")" && pwd -P)"
    [[ $# -eq 1 && "$(basename "$1")" == CliCla.app &&
        "$parent" =~ ^/private/tmp/clicla-[a-z]+\.[[:alnum:]]+$ &&
        -O "$parent" && ! -e "$1" && ! -L "$1" ]] || {
        echo "Use a fresh /tmp/clicla-<purpose>.XXXXXX/CliCla.app or omit the path to build a ZIP." >&2
        exit 1
    }
    APP_DIR="$parent/CliCla.app"
fi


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
swift build -c release --arch "$ARCH" --product clicla

BIN_PATH="$ROOT_DIR/.build/release/CliClaApp"
if [[ ! -x "$BIN_PATH" ]]; then
    BIN_PATH="$ROOT_DIR/.build/${ARCH}-apple-macosx/release/CliClaApp"
fi

mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

cp "$BIN_PATH" "$APP_DIR/Contents/MacOS/CliClaApp"
strip -x "$APP_DIR/Contents/MacOS/CliClaApp"
# The terminal command travels with the app and has to be signed before it.
mkdir -p "$APP_DIR/Contents/Helpers"
cp "$(dirname "$BIN_PATH")/clicla" "$APP_DIR/Contents/Helpers/clicla"
strip -x "$APP_DIR/Contents/Helpers/clicla"

# Generate native AppIcon.icns
ICONSET_DIR="$(mktemp -d "/tmp/clicla-iconset.XXXXXX")/AppIcon.iconset"
swift "$ROOT_DIR/scripts/generate-icon.swift" "$ICONSET_DIR"
iconutil -c icns "$ICONSET_DIR" -o "$APP_DIR/Contents/Resources/AppIcon.icns"
rm -rf "$(dirname "$ICONSET_DIR")"

# Finder shows the service name in the system language.
mkdir -p "$APP_DIR/Contents/Resources/ru.lproj" "$APP_DIR/Contents/Resources/en.lproj"
printf '"Проверить в CliCla" = "Проверить в CliCla";\n' > "$APP_DIR/Contents/Resources/ru.lproj/ServicesMenu.strings"
printf '"Проверить в CliCla" = "Check with CliCla";\n' > "$APP_DIR/Contents/Resources/en.lproj/ServicesMenu.strings"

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
<key>NSServices</key>
<array><dict>
    <key>NSMenuItem</key><dict><key>default</key><string>Проверить в CliCla</string></dict>
    <key>NSMessage</key><string>inspectInCliCla</string>
    <key>NSPortName</key><string>CliCla</string>
    <key>NSSendTypes</key><array><string>public.file-url</string><string>NSFilenamesPboardType</string></array>
    <key>NSRequiredContext</key><dict/>
</dict></array>
</dict>
</plist>
EOF

# Signing is the last mutation. Never use local credentials for the distribution ZIP.
xattr -cr "$APP_DIR"
if [[ -z "$STAGE" && -n "${CLICLA_LOCAL_IDENTITY:-}" ]]; then
    [[ "$CLICLA_LOCAL_IDENTITY" =~ ^[a-fA-F0-9]{40}$ ]] || exit 1
    /usr/bin/codesign --force --timestamp=none --identifier com.clicla.cli --sign "$CLICLA_LOCAL_IDENTITY" "$APP_DIR/Contents/Helpers/clicla"
    /usr/bin/codesign --force --timestamp=none --sign "$CLICLA_LOCAL_IDENTITY" "$APP_DIR"
else
    /usr/bin/codesign --force --identifier com.clicla.cli --sign - "$APP_DIR/Contents/Helpers/clicla"
    /usr/bin/codesign --force --sign - "$APP_DIR"
fi
codesign --verify --deep --strict "$APP_DIR"

if [[ -n "$STAGE" ]]; then
    mkdir -p build
    ditto -c -k --sequesterRsrc --keepParent "$APP_DIR" "$STAGE/CliCla.zip"
    mv -f "$STAGE/CliCla.zip" "build/CliCla-${VERSION}.zip"
    echo "Created build/CliCla-${VERSION}.zip"
else
    echo "Staged $APP_DIR"
fi
