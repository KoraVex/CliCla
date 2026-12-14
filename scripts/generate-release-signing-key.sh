#!/usr/bin/env bash
set -euo pipefail

# Generates an Ed25519 signing keypair for CliCla GitHub Releases.
# Store PRIVATE_KEY_BASE64 in GitHub Actions Secret: RELEASE_SIGNING_PRIVATE_KEY
# Paste PUBLIC_KEY_BASE64 into GitHubReleaseUpdater.trustedPublicKeysBase64

swift - <<'SWIFT'
import Foundation
import CryptoKit

let priv = Curve25519.Signing.PrivateKey()
let pub = priv.publicKey

print("PRIVATE_KEY_BASE64 (GitHub Secret RELEASE_SIGNING_PRIVATE_KEY):")
print(priv.rawRepresentation.base64EncodedString())
print("")
print("PUBLIC_KEY_BASE64 (GitHubReleaseUpdater.trustedPublicKeysBase64):")
print(pub.rawRepresentation.base64EncodedString())
SWIFT
