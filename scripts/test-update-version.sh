#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
root="$(mktemp -d /tmp/clicla-version.XXXXXX)"
trap 'rm -rf "$root"' EXIT
mkdir -p "$root"/{Sources,scripts,installed/Contents}
sed 's|^TARGET_APP=.*|TARGET_APP="${SCRIPT_DIR}/installed"|' update.sh > "$root/update.sh"
cd "$root"
grep -q '^TARGET_APP="${SCRIPT_DIR}/installed"$' update.sh
touch Package.swift scripts/{generate-icon.swift,build-app.sh}
plutil -create xml1 installed/Contents/Info.plist
plutil -insert CFBundleShortVersionString -string 1.10.0 installed/Contents/Info.plist
echo 1.9.9 > VERSION
bash update.sh --check --no-pull --force > result
grep -q '"updateAvailable": false' result
grep -q '"appUpdateNeeded": false' result
if bash update.sh --no-pull --force > result 2>&1; then exit 1; fi
grep -q 'Refusing downgrade' result
for version in 1.10.0 1.10.1 2.0.0; do
    echo "$version" > VERSION
    bash update.sh --check --no-pull > result
    grep -q '"appUpdateNeeded": true' result
done
