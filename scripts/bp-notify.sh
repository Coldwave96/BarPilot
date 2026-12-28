#!/bin/bash
set -euo pipefail

SOCK_PATH="${BARPILOT_SOCK:-$HOME/Library/Application Support/BarPilot/barpilot.sock}"

usage() {
    cat <<'EOF'
Usage:
  bp-notify.sh '{"state":"working","label":"正在处理任务","app":"com.microsoft.VSCode","ttl":300}'
  bp-notify.sh <state> [label] [app] [ttl]

States:
  idle | working | waiting | done | error

Environment:
  BARPILOT_SOCK   Override socket path (default: ~/Library/Application Support/BarPilot/barpilot.sock)
EOF
}

if [[ $# -lt 1 || "$1" == "-h" || "$1" == "--help" ]]; then
    usage
    exit $([[ $# -lt 1 ]] && echo 1 || echo 0)
fi

if [[ ! -S "$SOCK_PATH" ]]; then
    echo "Error: BarPilot status socket not found at: $SOCK_PATH" >&2
    echo "Make sure BarPilot is running." >&2
    exit 1
fi

/usr/bin/python3 - "$SOCK_PATH" "$@" <<'PY'
import json
import socket
import sys

sock_path = sys.argv[1]
args = sys.argv[2:]

if args[0].lstrip().startswith("{"):
    raw = args[0]
    try:
        parsed = json.loads(raw)
        if not isinstance(parsed, dict) or "state" not in parsed:
            raise ValueError("JSON object must include 'state'")
        payload = json.dumps(parsed, ensure_ascii=False, separators=(",", ":"))
    except Exception as exc:
        print(f"Error: invalid JSON payload: {exc}", file=sys.stderr)
        sys.exit(1)
else:
    state = args[0]
    if state not in {"idle", "working", "waiting", "done", "error"}:
        print(f"Error: unknown state '{state}'. Expected: idle, working, waiting, done, error.", file=sys.stderr)
        sys.exit(1)
    obj = {"state": state}
    if len(args) >= 2 and args[1] != "":
        obj["label"] = args[1]
    if len(args) >= 3 and args[2] != "":
        obj["app"] = args[2]
    if len(args) >= 4 and args[3] != "":
        try:
            obj["ttl"] = float(args[3])
        except ValueError:
            print(f"Error: invalid ttl '{args[3]}' (expected number of seconds).", file=sys.stderr)
            sys.exit(1)
    payload = json.dumps(obj, ensure_ascii=False, separators=(",", ":"))

try:
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as client:
        client.settimeout(2.0)
        client.connect(sock_path)
        client.sendall((payload + "\n").encode("utf-8"))
except OSError as exc:
    print(f"Error: failed to send to {sock_path}: {exc}", file=sys.stderr)
    sys.exit(1)
PY
