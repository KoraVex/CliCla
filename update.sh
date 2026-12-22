#!/bin/bash
# ==============================================================================
# update.sh - Native Atomic Updater for CliCla (Pure Bash, VPNGuard-style)
# ==============================================================================
set -euo pipefail

if [[ $EUID -eq 0 ]]; then
    echo "[!] Do not run update.sh as root/sudo. Run it as your regular user." >&2
    exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_BUNDLE_NAME="CliCla.app"
TARGET_APP="/Applications/${APP_BUNDLE_NAME}"
INSTALLED_HASH_FILE="${TARGET_APP}/Contents/Resources/app.sha256"

DO_PULL=1
FORCE_APP=0
CHECK_ONLY=0
DEVELOPMENT_SIGNING=0
FROM_APP_PID=""
RELAUNCH=0

while [[ $# -gt 0 ]]; do
    case "$1" in
        --development-signing)
            DEVELOPMENT_SIGNING=1
            FORCE_APP=1
            shift
            ;;
        --check)
            CHECK_ONLY=1
            shift
            ;;
        --no-pull)
            DO_PULL=0
            shift
            ;;
        --force|--force-app)
            FORCE_APP=1
            shift
            ;;
        --from-app-pid)
            FROM_APP_PID="${2:-}"
            RELAUNCH=1
            shift 2
            ;;
        --relaunch)
            RELAUNCH=1
            shift
            ;;
        *)
            echo "Unknown option: $1" >&2
            exit 1
            ;;
    esac
done

compute_app_hash() {
    (
        cd "${SCRIPT_DIR}"
        {
            printf 'VERSION\0'
            printf 'Package.swift\0'
            printf 'scripts/build-app.sh\0'
            printf 'scripts/generate-icon.swift\0'
            find Sources -type f -print0
        } | LC_ALL=C sort -z | xargs -0 shasum -a 256 | shasum -a 256 | awk '{print $1}'
    )
}

read_trimmed_file() {
    local f="$1"
    if [[ -f "${f}" ]]; then
        tr -d '[:space:]' < "${f}" 2>/dev/null || true
    fi
}

run_with_timeout() {
    local timeout_sec="$1"
    shift
    local ticks=$(( timeout_sec * 5 ))
    "$@" &
    local pid=$!
    local i=0
    while kill -0 "${pid}" 2>/dev/null; do
        if (( i >= ticks )); then
            kill -TERM "${pid}" 2>/dev/null || true
            sleep 0.2
            kill -KILL "${pid}" 2>/dev/null || true
            wait "${pid}" 2>/dev/null || true
            return 124
        fi
        sleep 0.2
        (( i += 1 ))
    done
    local rc=0
    wait "${pid}" || rc=$?
    return "${rc}"
}

json_escape() {
    local s="$1"
    s="${s//\\/\\\\}"
    s="${s//\"/\\\"}"
    s="${s//$'\n'/\\n}"
    s="${s//$'\r'/\\r}"
    s="${s//$'\t'/\\t}"
    printf '%s' "${s}"
}

REMOTE_AHEAD_COUNT=0
LOCAL_DIRTY=0
GIT_HEAD_SHORT=""
FETCH_FAILED=0
WORKSPACE_VERSION="$(read_trimmed_file "${SCRIPT_DIR}/VERSION")"
INSTALLED_VERSION=""
if [[ -f "${TARGET_APP}/Contents/Info.plist" ]]; then
    INSTALLED_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "${TARGET_APP}/Contents/Info.plist" 2>/dev/null || true)"
fi

if [[ -d "${SCRIPT_DIR}/.git" ]]; then
    cd "${SCRIPT_DIR}"
    GIT_HEAD_SHORT="$(git rev-parse --short HEAD 2>/dev/null || true)"
    if [[ -n "$(git status --porcelain 2>/dev/null || true)" ]]; then
        LOCAL_DIRTY=1
    fi
    if [[ "${DO_PULL}" -eq 1 ]] && git remote get-url origin &>/dev/null; then
        if [[ "${CHECK_ONLY}" -eq 1 ]]; then
            if ! GIT_TERMINAL_PROMPT=0 run_with_timeout 5 git -c http.lowSpeedLimit=1 -c http.lowSpeedTime=5 fetch --quiet origin >/dev/null 2>&1; then
                FETCH_FAILED=1
            fi
            if git rev-parse --abbrev-ref '@{u}' &>/dev/null; then
                REMOTE_AHEAD_COUNT="$(git rev-list --count 'HEAD..@{u}' 2>/dev/null || echo 0)"
            fi
        else
            echo "==> [1/3] Checking repository updates..."
            if [[ "${LOCAL_DIRTY}" -eq 0 ]]; then
                echo "    Pulling latest changes from origin (10s timeout)..."
                if GIT_TERMINAL_PROMPT=0 run_with_timeout 10 git -c http.lowSpeedLimit=1 -c http.lowSpeedTime=5 pull --ff-only; then
                    GIT_HEAD_SHORT="$(git rev-parse --short HEAD 2>/dev/null || true)"
                    WORKSPACE_VERSION="$(read_trimmed_file "${SCRIPT_DIR}/VERSION")"
                else
                    echo "    [!] git pull timed out or failed; continuing with local workspace."
                fi
            else
                echo "    [i] Local uncommitted changes detected; skipping git pull and checking local workspace hashes."
            fi
        fi
    elif [[ "${CHECK_ONLY}" -eq 0 ]]; then
        echo "==> [1/3] Skipping git pull; checking local workspace hashes."
    fi
fi

CURRENT_APP_HASH="$(compute_app_hash)"
INSTALLED_APP_HASH="$(read_trimmed_file "${INSTALLED_HASH_FILE}")"

NEEDS_APP_UPDATE=0
# A newer GitHub installation must survive local rebuilds, including --force.
if [[ -n "$INSTALLED_VERSION" ]] && awk -v localVer="$WORKSPACE_VERSION" -v installed="$INSTALLED_VERSION" '
    BEGIN {
        split(localVer, a, /[.]/)
        split(installed, b, /[.]/)
        for (i = 1; i <= 3; i++) {
            if (a[i]+0 < b[i]+0) exit 0
            if (a[i]+0 > b[i]+0) exit 1
        }
        exit 1
    }'; then
    if [[ "$CHECK_ONLY" -eq 0 ]]; then
        echo "Refusing downgrade: installed $INSTALLED_VERSION, workspace $WORKSPACE_VERSION" >&2
        exit 1
    fi
elif [[ "${FORCE_APP}" -eq 1 || ! -d "${TARGET_APP}" || -z "${INSTALLED_APP_HASH}" || "${CURRENT_APP_HASH}" != "${INSTALLED_APP_HASH}" ]]; then
    NEEDS_APP_UPDATE=1
fi

if [[ "${CHECK_ONLY}" -eq 1 ]]; then
    UPDATE_AVAILABLE=false
    if [[ "${NEEDS_APP_UPDATE}" -eq 1 || "${REMOTE_AHEAD_COUNT}" -gt 0 ]]; then
        UPDATE_AVAILABLE=true
    fi
    APP_BOOL="false"; [[ "${NEEDS_APP_UPDATE}" -eq 1 ]] && APP_BOOL="true"
    DIRTY_BOOL="false"; [[ "${LOCAL_DIRTY}" -eq 1 ]] && DIRTY_BOOL="true"
    FETCH_BOOL="false"; [[ "${FETCH_FAILED}" -eq 1 ]] && FETCH_BOOL="true"
    printf '{\n  "updateAvailable": %s,\n  "appUpdateNeeded": %s,\n  "remoteAheadCount": %d,\n  "localDirty": %s,\n  "headCommit": "%s",\n  "workspaceVersion": "%s",\n  "installedVersion": "%s",\n  "installedAppHash": "%s",\n  "currentAppHash": "%s",\n  "fetchFailed": %s\n}\n' \
        "${UPDATE_AVAILABLE}" \
        "${APP_BOOL}" \
        "${REMOTE_AHEAD_COUNT}" \
        "${DIRTY_BOOL}" \
        "$(json_escape "${GIT_HEAD_SHORT}")" \
        "$(json_escape "${WORKSPACE_VERSION}")" \
        "$(json_escape "${INSTALLED_VERSION}")" \
        "$(json_escape "${INSTALLED_APP_HASH:0:12}")" \
        "$(json_escape "${CURRENT_APP_HASH:0:12}")" \
        "${FETCH_BOOL}"
    exit 0
fi

echo "==> [2/3] Comparing installed version vs workspace..."
if [[ "${NEEDS_APP_UPDATE}" -eq 0 ]]; then
    echo "    ✓ CliCla is already up to date (v${WORKSPACE_VERSION}, hash: ${CURRENT_APP_HASH:0:12})."
    echo "CLICLA_UP_TO_DATE"
    exit 0
fi

STAGING_ROOT="$(mktemp -d "/tmp/clicla-update.XXXXXX")"
STAGED_APP="${STAGING_ROOT}/${APP_BUNDLE_NAME}"
SYNC_BACKUP_APP=""
SYNC_NEW_APP=""
SYNC_SWAP_COMPLETED=0

cleanup() {
    if [[ "${SYNC_SWAP_COMPLETED}" -eq 0 && -n "${SYNC_BACKUP_APP}" && ! -d "${TARGET_APP}" && -d "${SYNC_BACKUP_APP}" ]]; then
        mv "${SYNC_BACKUP_APP}" "${TARGET_APP}" 2>/dev/null || true
    fi
    [[ -n "${SYNC_NEW_APP}" ]] && rm -rf "${SYNC_NEW_APP}" 2>/dev/null || true
    [[ -n "${STAGING_ROOT}" ]] && rm -rf "${STAGING_ROOT}" 2>/dev/null || true
}
trap cleanup EXIT

echo "==> [2.5/3] Building ${APP_BUNDLE_NAME} v${WORKSPACE_VERSION} as user $(id -un)..."
# Preserve the installed development identity, including in-app updates.
unset CLICLA_LOCAL_IDENTITY
previous_requirement=""
if [[ -d "$TARGET_APP" ]]; then
    existing="$(/usr/bin/codesign -dv --verbose=4 "$TARGET_APP" 2>&1 || true)"
    if grep -q '^Authority=Apple Development:' <<< "$existing"; then
        /usr/bin/codesign --verify --deep --strict "$TARGET_APP"
        /usr/bin/codesign -d --extract-certificates="$STAGING_ROOT/leaf" "$TARGET_APP" 2>/dev/null
        CLICLA_LOCAL_IDENTITY="$(shasum -a 1 "$STAGING_ROOT/leaf0" | awk '{print toupper($1)}')"
        previous_requirement="$(/usr/bin/codesign -d -r- "$TARGET_APP" 2>&1 | sed -n 's/^designated => //p')"
        [[ -n "$previous_requirement" && -n "$CLICLA_LOCAL_IDENTITY" ]] || exit 1
    elif ! grep -q '^Signature=adhoc$' <<< "$existing"; then
        echo "Existing app uses a different signing identity. Keep its signed update channel." >&2
        exit 1
    fi
fi
if [[ "$DEVELOPMENT_SIGNING" == 1 || -n "${CLICLA_LOCAL_IDENTITY:-}" ]]; then
    identities="$(/usr/bin/security find-identity -v -p codesigning | awk '/"Apple Development:/ {print toupper($2)}')"
    if [[ -z "${CLICLA_LOCAL_IDENTITY:-}" ]]; then CLICLA_LOCAL_IDENTITY="$identities"; fi
    if [[ ! "$CLICLA_LOCAL_IDENTITY" =~ ^[0-9A-F]{40}$ ]] || ! grep -Fxq "$CLICLA_LOCAL_IDENTITY" <<< "$identities"; then
        echo "A unique valid Apple Development signing identity is required. Existing installation preserved." >&2
        exit 1
    fi
    export CLICLA_LOCAL_IDENTITY
fi
"${SCRIPT_DIR}/scripts/build-app.sh" "${STAGED_APP}"
if [[ -n "${CLICLA_LOCAL_IDENTITY:-}" ]]; then
    /usr/bin/codesign -d --extract-certificates="$STAGING_ROOT/next" "$STAGED_APP" 2>/dev/null
    [[ "$(shasum -a 1 "$STAGING_ROOT/next0" | awk '{print toupper($1)}')" == "$CLICLA_LOCAL_IDENTITY" ]] || exit 1
    /usr/bin/codesign --verify --strict -R='identifier "com.clicla.app" and anchor apple generic' "$STAGED_APP"
    if [[ -n "$previous_requirement" ]]; then
        /usr/bin/codesign --verify --strict -R="$previous_requirement" "$STAGED_APP"
    fi
fi

echo "==> [3/3] Installing ${APP_BUNDLE_NAME} atomically into ${TARGET_APP}..."
if [[ -n "${FROM_APP_PID}" ]]; then
    RELAUNCH_LOG_DIR="${HOME}/Library/Logs/CliCla"
    mkdir -p "${RELAUNCH_LOG_DIR}"
    RELAUNCH_LOG_FILE="${RELAUNCH_LOG_DIR}/update-relaunch.log"

    nohup /bin/bash -c '
        set -euo pipefail
        OLD_PID="$1"
        STAGING_ROOT="$2"
        STAGED_APP="$3"
        TARGET_APP="$4"
        BACKUP_APP="/Applications/.CliCla.app.old.$$"
        NEW_APP="/Applications/.CliCla.app.new.$$"
        SWAP_COMPLETED=0

        relaunch_cleanup() {
            if [[ "${SWAP_COMPLETED}" -eq 0 && ! -d "${TARGET_APP}" && -d "${BACKUP_APP}" ]]; then
                mv "${BACKUP_APP}" "${TARGET_APP}" 2>/dev/null || true
            fi
            rm -rf "${NEW_APP}" "${STAGING_ROOT}" 2>/dev/null || true
        }
        trap relaunch_cleanup EXIT

        for _ in $(seq 1 50); do
            if ! kill -0 "${OLD_PID}" 2>/dev/null; then break; fi
            sleep 0.2
        done
        if kill -0 "${OLD_PID}" 2>/dev/null; then
            kill -TERM "${OLD_PID}" 2>/dev/null || true
            for _ in $(seq 1 15); do
                if ! kill -0 "${OLD_PID}" 2>/dev/null; then break; fi
                sleep 0.2
            done
        fi
        if kill -0 "${OLD_PID}" 2>/dev/null; then
            kill -KILL "${OLD_PID}" 2>/dev/null || true
            sleep 0.5
        fi

        rm -rf "${NEW_APP}" "${BACKUP_APP}"
        if ! cp -R "${STAGED_APP}" "${NEW_APP}" || [[ ! -x "${NEW_APP}/Contents/MacOS/CliClaApp" ]]; then
            echo "[!] Failed to copy staged app into ${NEW_APP}; keeping existing ${TARGET_APP}." >&2
            exit 1
        fi
        if [[ -d "${TARGET_APP}" ]]; then
            mv "${TARGET_APP}" "${BACKUP_APP}"
        fi
        if mv "${NEW_APP}" "${TARGET_APP}"; then
            SWAP_COMPLETED=1
            rm -rf "${BACKUP_APP}"
        else
            [[ -d "${BACKUP_APP}" ]] && mv "${BACKUP_APP}" "${TARGET_APP}" || true
            exit 1
        fi
        open -a "${TARGET_APP}"
    ' _ "${FROM_APP_PID}" "${STAGING_ROOT}" "${STAGED_APP}" "${TARGET_APP}" </dev/null >"${RELAUNCH_LOG_FILE}" 2>&1 &
    STAGING_ROOT=""
    echo "CLICLA_RELAUNCH_SCHEDULED"
else
    SYNC_BACKUP_APP="/Applications/.CliCla.app.old.$$"
    SYNC_NEW_APP="/Applications/.CliCla.app.new.$$"
    rm -rf "${SYNC_NEW_APP}" "${SYNC_BACKUP_APP}"
    if ! cp -R "${STAGED_APP}" "${SYNC_NEW_APP}" || [[ ! -x "${SYNC_NEW_APP}/Contents/MacOS/CliClaApp" ]]; then
        echo "[!] Failed to copy staged app into ${SYNC_NEW_APP}; keeping existing ${TARGET_APP}." >&2
        exit 1
    fi
    if [[ -d "${TARGET_APP}" ]]; then
        mv "${TARGET_APP}" "${SYNC_BACKUP_APP}"
    fi
    if mv "${SYNC_NEW_APP}" "${TARGET_APP}"; then
        SYNC_SWAP_COMPLETED=1
        SYNC_NEW_APP=""
        rm -rf "${SYNC_BACKUP_APP}"
        SYNC_BACKUP_APP=""
    else
        if [[ -d "${SYNC_BACKUP_APP}" ]]; then
            mv "${SYNC_BACKUP_APP}" "${TARGET_APP}" || true
            SYNC_BACKUP_APP=""
        fi
        exit 1
    fi

    if [[ "${RELAUNCH}" -eq 1 ]] || pgrep -x CliClaApp >/dev/null 2>&1; then
        echo "    ↻ Restarting ${APP_BUNDLE_NAME} so the running app matches the installed bundle..."
        killall CliClaApp 2>/dev/null || true
        sleep 0.5
        open -a "${TARGET_APP}"
    fi
    echo "==> CliCla v${WORKSPACE_VERSION} installed successfully into ${TARGET_APP}!"
fi
