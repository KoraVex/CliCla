#!/usr/bin/env bash
# ==============================================================================
# install-app.sh — One-Command Verified Installer for CliCla on macOS
# Usage: CLICLA_REPO="owner/clicla" bash install-app.sh
# ==============================================================================
set -euo pipefail

if [[ "$(uname -s)" != "Darwin" ]]; then
    echo "[!] CliCla requires macOS 14+." >&2
    exit 1
fi

REPO="${CLICLA_REPO:-KoraVex/CliCla}"
if [[ -z "${REPO}" ]]; then
    echo "[!] Set CLICLA_REPO=\"owner/clicla\" before running install-app.sh." >&2
    exit 1
fi

TARGET_APP="/Applications/CliCla.app"
TMP_DIR="$(mktemp -d "/tmp/clicla-install.XXXXXX")"
BACKUP_APP="/Applications/.CliCla.app.old.$$"
NEW_APP="/Applications/.CliCla.app.new.$$"
SWAP_COMPLETED=0

cleanup() {
    if [[ "${SWAP_COMPLETED}" -eq 0 && ! -d "${TARGET_APP}" && -d "${BACKUP_APP}" ]]; then
        mv "${BACKUP_APP}" "${TARGET_APP}" 2>/dev/null || true
    fi
    rm -rf "${NEW_APP}" "${TMP_DIR}" 2>/dev/null || true
}
trap cleanup EXIT

echo "==> [1/4] Fetching latest release metadata for ${REPO}..."
API_JSON="$(curl -fsSL -H "Accept: application/vnd.github+json" "https://api.github.com/repos/${REPO}/releases/latest")"
ZIP_URL="$(printf '%s' "${API_JSON}" | grep -oE 'https://[^"]+\.zip' | head -n 1 || true)"
SHA_URL="$(printf '%s' "${API_JSON}" | grep -oE 'https://[^"]+\.zip\.sha256' | head -n 1 || true)"

if [[ -z "${ZIP_URL}" ]]; then
    echo "[!] No .zip release asset found in ${REPO}." >&2
    exit 1
fi

echo "==> [2/4] Downloading ${ZIP_URL}..."
curl -fsSL "${ZIP_URL}" -o "${TMP_DIR}/CliCla.zip"

if [[ -n "${SHA_URL}" ]]; then
    echo "==> [3/4] Verifying SHA-256 checksum..."
    curl -fsSL "${SHA_URL}" -o "${TMP_DIR}/CliCla.zip.sha256"
    EXPECTED="$(awk '{print $1}' "${TMP_DIR}/CliCla.zip.sha256" | tr -d '[:space:]')"
    ACTUAL="$(shasum -a 256 "${TMP_DIR}/CliCla.zip" | awk '{print $1}')"
    if [[ "${EXPECTED}" != "${ACTUAL}" ]]; then
        echo "[!] SHA-256 mismatch! Expected ${EXPECTED}, got ${ACTUAL}." >&2
        exit 1
    fi
    echo "    ✓ SHA-256 verified (${ACTUAL:0:12}...)"
fi

echo "==> [4/4] Extracting & installing atomically to ${TARGET_APP}..."
ditto -x -k "${TMP_DIR}/CliCla.zip" "${TMP_DIR}/extracted"
if [[ ! -x "${TMP_DIR}/extracted/CliCla.app/Contents/MacOS/CliClaApp" ]]; then
    echo "[!] Invalid archive: CliCla.app missing." >&2
    exit 1
fi

cp -R "${TMP_DIR}/extracted/CliCla.app" "${NEW_APP}"
[[ -d "${TARGET_APP}" ]] && mv "${TARGET_APP}" "${BACKUP_APP}"
mv "${NEW_APP}" "${TARGET_APP}"
SWAP_COMPLETED=1
rm -rf "${BACKUP_APP}"

echo "==> CliCla installed successfully! Launching..."
open -a "${TARGET_APP}"
