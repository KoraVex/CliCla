#!/usr/bin/env bash
# The installer must refuse an unsuitable Mac before it downloads or changes anything.
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$(mktemp -d /tmp/clicla-installtest.XXXXXX)"
trap 'rm -rf "$WORK"' EXIT
mkdir "$WORK/bin" "$WORK/apps"
stub() { printf '#!/bin/bash\n%s\n' "$2" > "$WORK/bin/$1"; chmod +x "$WORK/bin/$1"; }

refuses() {
    local expected="$1" output
    if output="$(PATH="$WORK/bin:$PATH" CLICLA_INSTALL_DIR="$WORK/apps" CLICLA_NO_LAUNCH=1 \
        bash "$ROOT_DIR/scripts/install-app.sh" 2>&1)"; then
        echo "FAIL: installed although expected: $expected" >&2; exit 1
    fi
    [[ "$output" == *"$expected"* ]] || { echo "FAIL: expected '$expected', got: $output" >&2; exit 1; }
    [[ -z "$(find "$WORK/apps" -name '*new*' -o -name '*old*')" ]] || { echo "FAIL: leftovers" >&2; exit 1; }
}

stub curl 'echo "network used" >&2; exit 1'
stub sysctl 'exit 1';  stub sw_vers 'echo 15.0'
refuses "Intel Macs are not supported"
stub sysctl 'echo 1';  stub sw_vers 'echo 13.6'
refuses "needs macOS 14"
stub sw_vers 'echo 15.0'
refuses "GitHub did not answer"
mkdir "$WORK/apps/CliCla.app"; stub pgrep 'exit 0'
refuses "CliCla is open"

# A wrong checksum must keep the installed copy.
stub pgrep 'exit 1'; touch "$WORK/apps/CliCla.app/keep"
stub curl 'case "$*" in
  *api.github.com*) echo "\"browser_download_url\": \"https://example.invalid/CliCla.zip\"" ;;
  *sha256*) printf "%064d  CliCla.zip\n" 0 > "${@: -1}" ;;
  *) echo broken > "${@: -1}" ;;
esac'
refuses "checksum does not match"
[[ -f "$WORK/apps/CliCla.app/keep" ]] || { echo "FAIL: the installed copy was changed" >&2; exit 1; }
echo "Installer checks passed."
