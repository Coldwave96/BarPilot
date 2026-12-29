#!/bin/bash
set -euo pipefail

SOCK_PATH="${BARPILOT_SOCK:-$HOME/Library/Application Support/BarPilot/barpilot.sock}"
PYTHON_BIN="$(command -v python3 2>/dev/null || echo /usr/bin/python3)"

usage() {
    cat <<'EOF'
Usage:
  bp-wrap.sh [--label <label>] [--source <source>] [--app <bundle-id>] [--] <command...>

Wraps any shell command and streams its lifecycle (working -> done / error) to BarPilot.
Preserves the wrapped command's exact exit code.

Environment:
  BARPILOT_SOCK   Override socket path (default: ~/Library/Application Support/BarPilot/barpilot.sock)
  BARPILOT_APP    Override bundle identifier activated when tapping the pet
EOF
}

LABEL=""
SOURCE_ID="wrap-$$"
APP_ID="${BARPILOT_APP:-}"

while [[ $# -gt 0 ]]; do
    case "$1" in
        -h|--help)
            usage
            exit 0
            ;;
        --label)
            [[ $# -ge 2 ]] || { echo "Error: --label requires an argument" >&2; exit 2; }
            LABEL="$2"
            shift 2
            ;;
        --source)
            [[ $# -ge 2 ]] || { echo "Error: --source requires an argument" >&2; exit 2; }
            SOURCE_ID="$2"
            shift 2
            ;;
        --app)
            [[ $# -ge 2 ]] || { echo "Error: --app requires an argument" >&2; exit 2; }
            APP_ID="$2"
            shift 2
            ;;
        --)
            shift
            break
            ;;
        *)
            break
            ;;
    esac
done

if [[ $# -lt 1 ]]; then
    usage
    exit 1
fi

detect_app() {
    if [[ -n "$APP_ID" ]]; then
        printf '%s' "$APP_ID"
        return
    fi
    if [[ -n "${__CFBundleIdentifier:-}" ]]; then
        printf '%s' "$__CFBundleIdentifier"
        return
    fi
    case "${TERM_PROGRAM:-}" in
        iTerm.app)      printf '%s' "com.googlecode.iterm2" ;;
        Apple_Terminal) printf '%s' "com.apple.Terminal" ;;
        vscode)         printf '%s' "com.microsoft.VSCode" ;;
        WarpTerminal)   printf '%s' "dev.warp.Warp-Stable" ;;
        WezTerm)        printf '%s' "com.github.wez.wezterm" ;;
        ghostty)        printf '%s' "com.mitchellh.ghostty" ;;
        *)              printf '' ;;
    esac
}

send_status() {
    local state="$1"
    local label="$2"
    local app="$3"
    local ttl="$4"
    local source_id="$5"

    [[ -S "$SOCK_PATH" && -x "$PYTHON_BIN" ]] || return 0
    "$PYTHON_BIN" - "$SOCK_PATH" "$state" "$label" "$app" "$ttl" "$source_id" <<'PY' 2>/dev/null || true
import json
import socket
import sys

sock_path, state, label, app, ttl_raw, source_id = sys.argv[1:7]
obj = {"state": state, "source": source_id}
if label:
    obj["label"] = label
if app:
    obj["app"] = app
if ttl_raw:
    obj["ttl"] = float(ttl_raw)
payload = json.dumps(obj, ensure_ascii=False, separators=(",", ":"), allow_nan=False) + "\n"
with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as client:
    client.settimeout(1.0)
    client.connect(sock_path)
    client.sendall(payload.encode("utf-8"))
PY
}

if [[ -z "$LABEL" ]]; then
    cmd_base="$(basename -- "$1")"
    LABEL="${cmd_base:0:18}"
fi

RESOLVED_APP="$(detect_app)"
FINISHED=0

cleanup() {
    if [[ "$FINISHED" -eq 0 ]]; then
        FINISHED=1
        send_status "idle" "" "" "" "$SOURCE_ID"
    fi
}
trap cleanup EXIT
trap 'cleanup; exit 130' INT
trap 'cleanup; exit 143' TERM

send_status "working" "$LABEL" "$RESOLVED_APP" "3600" "$SOURCE_ID"

set +e
"$@"
rc=$?
set -e

FINISHED=1
if [[ $rc -eq 0 ]]; then
    send_status "done" "$LABEL" "$RESOLVED_APP" "" "$SOURCE_ID"
elif [[ $rc -eq 130 ]]; then
    send_status "idle" "" "" "" "$SOURCE_ID"
else
    send_status "error" "${LABEL} (${rc})" "$RESOLVED_APP" "10" "$SOURCE_ID"
fi

exit "$rc"
