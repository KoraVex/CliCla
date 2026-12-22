#!/usr/bin/env bash
# Signing must stop on a missing, broken or unknown key and work with a trusted one. Uses throwaway keys only.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
TMP_DIR="$(mktemp -d /tmp/clicla-sign.XXXXXX)"
trap 'rm -rf "$TMP_DIR"' EXIT
cd "$TMP_DIR"
echo data > a.zip
swiftc -o sign "$ROOT_DIR/scripts/sign-release.swift"

refuse() {
  if RELEASE_SIGNING_PRIVATE_KEY="$1" ./sign a.zip 2>/dev/null || [[ -e a.zip.sig ]]; then
    echo "Signed with a bad key: $2" >&2
    exit 1
  fi
}

cat > key.swift <<'SWIFT'
import CryptoKit
let key = Curve25519.Signing.PrivateKey()
print(key.rawRepresentation.base64EncodedString(), key.publicKey.rawRepresentation.base64EncodedString())
SWIFT
read -r private public < <(swift key.swift)
target=Sources/CliClaCore/Updater/GitHubReleaseUpdater.swift
mkdir -p "$(dirname "$target")"
cp "$ROOT_DIR/$target" "$target"

refuse "" missing
refuse "bm90IGEga2V5" broken
refuse "$private" unknown
printf '"%s"\n' "$public" >> "$target"
RELEASE_SIGNING_PRIVATE_KEY="$private" ./sign a.zip
[[ "$(stat -f %z a.zip.sig)" == 64 ]]
echo "Release signing checks passed."
