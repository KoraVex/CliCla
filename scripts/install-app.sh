#!/usr/bin/env bash
# ==============================================================================
# install-app.sh: installs or updates CliCla from the latest GitHub release.
#   curl -fsSL https://github.com/KoraVex/CliCla/releases/latest/download/install-app.sh | bash
# Needs macOS 14 or later and a Mac with Apple silicon. Never asks for a password.
# ==============================================================================
set -euo pipefail

REPO="${CLICLA_REPO:-KoraVex/CliCla}"
INSTALL_DIR="${CLICLA_INSTALL_DIR:-/Applications}"
TARGET_APP="${INSTALL_DIR}/CliCla.app"
BACKUP_APP="${INSTALL_DIR}/.CliCla.app.old.$$"
NEW_APP="${INSTALL_DIR}/.CliCla.app.new.$$"
TMP_DIR=""

fail() { echo "[!] $1" >&2; exit 1; }

cleanup() {
    if [[ ! -d "${TARGET_APP}" && -d "${BACKUP_APP}" ]]; then
        mv "${BACKUP_APP}" "${TARGET_APP}" 2>/dev/null || true
    fi
    rm -rf "${NEW_APP}" 2>/dev/null || true
    [[ -z "${TMP_DIR}" ]] || rm -rf "${TMP_DIR}" 2>/dev/null || true
}

check_mac() {
    [[ "$(uname -s)" == "Darwin" ]] || fail "CliCla works on macOS only."
    # uname reports x86_64 in a Rosetta terminal, so ask about the processor itself.
    [[ "$(sysctl -n hw.optional.arm64 2>/dev/null || echo 0)" == "1" ]] ||
        fail "CliCla needs a Mac with Apple silicon (M1 or later). Intel Macs are not supported."
    local version
    version="$(sw_vers -productVersion)"
    [[ "${version%%.*}" -ge 14 ]] || fail "CliCla needs macOS 14 or later. This Mac has ${version}."
    [[ -d "${INSTALL_DIR}" && -w "${INSTALL_DIR}" ]] ||
        fail "No permission to write to ${INSTALL_DIR}. Run this from an administrator account."
    if [[ -d "${TARGET_APP}" ]] && pgrep -x CliClaApp >/dev/null; then
        fail "CliCla is open. Quit it and run the command again."
    fi
}

# Everything runs from main, so an interrupted download of this script does nothing.
main() {
    check_mac
    trap cleanup EXIT
    TMP_DIR="$(mktemp -d /tmp/clicla-install.XXXXXX)"

    echo "==> [1/3] Downloading CliCla..."
    local release zip_url expected actual
    release="$(curl -fsSL -H "Accept: application/vnd.github+json" "https://api.github.com/repos/${REPO}/releases/latest")" ||
        fail "GitHub did not answer. Check the connection and try again."
    zip_url="$(printf '%s' "${release}" | grep -oE 'https://[^"]+\.zip"' | head -n 1 | tr -d '"' || true)"
    [[ -n "${zip_url}" ]] || fail "The latest release has no ZIP archive."
    curl -fsSL "${zip_url}" -o "${TMP_DIR}/CliCla.zip" || fail "Could not download the archive."
    curl -fsSL "${zip_url}.sha256" -o "${TMP_DIR}/CliCla.zip.sha256" || fail "Could not download the checksum."

    echo "==> [2/3] Checking the archive..."
    expected="$(awk '{print $1}' "${TMP_DIR}/CliCla.zip.sha256")"
    actual="$(shasum -a 256 "${TMP_DIR}/CliCla.zip" | awk '{print $1}')"
    [[ "${expected}" =~ ^[0-9a-f]{64}$ && "${expected}" == "${actual}" ]] ||
        fail "The checksum does not match. Nothing was installed."
    ditto -x -k "${TMP_DIR}/CliCla.zip" "${TMP_DIR}/extracted"
    [[ -x "${TMP_DIR}/extracted/CliCla.app/Contents/MacOS/CliClaApp" ]] &&
        codesign --verify --deep --strict "${TMP_DIR}/extracted/CliCla.app" 2>/dev/null ||
        fail "The archive is damaged. Nothing was installed."

    echo "==> [3/3] Installing to ${TARGET_APP}..."
    ditto "${TMP_DIR}/extracted/CliCla.app" "${NEW_APP}"
    if [[ -d "${TARGET_APP}" ]]; then mv "${TARGET_APP}" "${BACKUP_APP}"; fi
    mv "${NEW_APP}" "${TARGET_APP}"
    rm -rf "${BACKUP_APP}"

    echo "==> CliCla $(defaults read "${TARGET_APP}/Contents/Info" CFBundleShortVersionString) is installed."
    [[ -n "${CLICLA_NO_LAUNCH:-}" ]] || open "${TARGET_APP}"
}

main "$@"
