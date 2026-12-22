#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
probe="$(mktemp -d build/clicla-probe.XXXXXX)"
trap 'rm -rf "$probe"' EXIT
if ./scripts/build-app.sh "$probe/CliCla.app"; then
    echo "Build unexpectedly left an indexable application in the workspace" >&2
    exit 1
fi
[[ ! -e "$probe/CliCla.app" ]]
