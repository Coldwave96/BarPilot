#!/bin/bash
set -euo pipefail

SOCK_PATH="${BARPILOT_SOCK:-$HOME/Library/Application Support/BarPilot/barpilot.sock}"
PYTHON_BIN="$(command -v python3 2>/dev/null || echo /usr/bin/python3)"

usage() {
    cat <<'EOF'
Usage:
  bp-notify.sh '{"state":"working","label":"正在处理任务","app":"com.microsoft.VSCode","ttl":300,"source":"build"}'
  bp-notify.sh <state> [label] [app] [ttl] [source]

States:
  idle | working | waiting | done | error

Environment:
  BARPILOT_SOCK   Override socket path (default: ~/Library/Application Support/BarPilot/barpilot.sock)
EOF
}

if [[ $# -lt 1 ]]; then
    usage
    exit 1
fi
if [[ "$1" == "-h" || "$1" == "--help" ]]; then
    usage
    exit 0
fi

if [[ ! -S "$SOCK_PATH" ]]; then
    echo "Error: BarPilot status socket not found at: $SOCK_PATH" >&2
    echo "Make sure BarPilot is running." >&2
    exit 1
fi

"$PYTHON_BIN" - "$SOCK_PATH" "$@" <<'PY'
import json
import math
import socket
import sys

VALID_STATES = {"idle", "working", "waiting", "done", "error"}
sock_path = sys.argv[1]
args = sys.argv[2:]

if args[0].lstrip().startswith("{"):
    raw = args[0]
    try:
        parsed = json.loads(raw)
        if not isinstance(parsed, dict) or parsed.get("state") not in VALID_STATES:
            raise ValueError("JSON object must include valid 'state' (idle|working|waiting|done|error)")
        if "ttl" in parsed and parsed["ttl"] is not None:
            ttl = parsed["ttl"]
            if not isinstance(ttl, (int, float)) or isinstance(ttl, bool) or not math.isfinite(ttl) or ttl < 0:
                raise ValueError("'ttl' must be a non-negative finite number")
        for str_field in ("label", "app", "source"):
            if str_field in parsed and parsed[str_field] is not None:
                if not isinstance(parsed[str_field], str):
                    raise ValueError(f"'{str_field}' must be a string")
        payload = json.dumps(parsed, ensure_ascii=False, separators=(",", ":"), allow_nan=False)
    except Exception as exc:
        print(f"Error: invalid JSON payload: {exc}", file=sys.stderr)
        sys.exit(1)
else:
    state = args[0]
    if state not in VALID_STATES:
        print(f"Error: unknown state '{state}'. Expected: idle, working, waiting, done, error.", file=sys.stderr)
        sys.exit(1)
    obj = {"state": state}
    if len(args) >= 2 and args[1] != "":
        obj["label"] = args[1]
    if len(args) >= 3 and args[2] != "":
        obj["app"] = args[2]
    if len(args) >= 4 and args[3] != "":
        try:
            ttl = float(args[3])
            if not math.isfinite(ttl) or ttl < 0:
                raise ValueError("non-finite or negative")
            obj["ttl"] = ttl
        except ValueError:
            print(f"Error: invalid ttl '{args[3]}' (expected non-negative finite number of seconds).", file=sys.stderr)
            sys.exit(1)
    if len(args) >= 5 and args[4] != "":
        obj["source"] = args[4]
    payload = json.dumps(obj, ensure_ascii=False, separators=(",", ":"), allow_nan=False)

try:
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as client:
        client.settimeout(2.0)
        client.connect(sock_path)
        client.sendall((payload + "\n").encode("utf-8"))
except OSError as exc:
    print(f"Error: failed to send to {sock_path}: {exc}", file=sys.stderr)
    sys.exit(1)
PY
