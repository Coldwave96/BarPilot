#!/bin/bash
# BarPilot unified AI Agent hook adapter.
# Supports:
#   - Claude Code (~/.claude/settings.json)
#   - OpenAI Codex CLI (~/.codex/hooks.json and ~/.codex/config.toml notify)
#   - Antigravity (~/.gemini/config/hooks.json or .agents/hooks.json)
#
# Usage:
#   agent-hook.sh [--source claude-code|codex|antigravity] [json_payload|state]
#
# Always exits 0 so hook execution never interrupts the agent.
# For Antigravity, always emits valid strict protojson on stdout even if BarPilot is not running.

SOCK_PATH="${BARPILOT_SOCK:-$HOME/Library/Application Support/BarPilot/barpilot.sock}"
PYTHON_BIN="$(command -v python3 2>/dev/null || echo /usr/bin/python3)"

is_explicit_non_agy=0
is_explicit_agy=0
prev=""
for arg in "$@"; do
    if [[ "$prev" == "--source" ]]; then
        if [[ "$arg" == "antigravity" ]]; then
            is_explicit_agy=1
        else
            is_explicit_non_agy=1
        fi
        prev=""
        continue
    fi
    case "$arg" in
        --source)
            prev="--source"
            ;;
        --source=antigravity)
            is_explicit_agy=1
            ;;
        --source=*)
            is_explicit_non_agy=1
            ;;
    esac
done
if [[ "${BARPILOT_SOURCE:-}" == "antigravity" ]]; then
    is_explicit_agy=1
fi

# Fast-path exit when BarPilot isn't running, unless this could be an Antigravity hook
# (which requires valid JSON on stdout even when BarPilot is stopped).
if [[ ! -S "$SOCK_PATH" ]] && (( is_explicit_agy == 0 )); then
    if (( is_explicit_non_agy == 1 )) || [[ -t 0 ]]; then
        exit 0
    fi
fi

if [[ ! -x "$PYTHON_BIN" ]]; then
    if (( is_explicit_agy == 1 )); then
        printf '{}\n'
    fi
    exit 0
fi

if ! "$PYTHON_BIN" -c '
import json
import os
import socket
import stat
import sys

VALID_STATES = ("idle", "working", "waiting", "done", "error")
sock_path = sys.argv[1]
args = sys.argv[2:]

explicit_source = ""
positional = []
i = 0
while i < len(args):
    arg = args[i]
    if arg == "--source" and i + 1 < len(args):
        explicit_source = args[i + 1].strip()
        i += 2
        continue
    if arg.startswith("--source="):
        explicit_source = arg[len("--source="):].strip()
        i += 1
        continue
    positional.append(arg)
    i += 1

argv_json = None
fallback_arg = ""
for arg in positional:
    stripped = arg.strip()
    if not stripped:
        continue
    if stripped.startswith("{") and argv_json is None:
        try:
            obj = json.loads(stripped)
            if isinstance(obj, dict):
                argv_json = obj
                continue
        except Exception:
            pass
    if not fallback_arg:
        fallback_arg = stripped

# Only read stdin when payload/state was not already provided via argv, avoiding pipe hangs.
raw_stdin = ""
if argv_json is None and fallback_arg not in VALID_STATES:
    try:
        if not sys.stdin.isatty():
            raw_stdin = sys.stdin.read()
    except Exception:
        raw_stdin = ""

parsed = {}
if argv_json is not None:
    parsed = argv_json
elif raw_stdin.strip():
    try:
        obj = json.loads(raw_stdin)
        if isinstance(obj, dict):
            parsed = obj
    except Exception:
        parsed = {}

def detect_app() -> str:
    if os.environ.get("BARPILOT_APP"):
        return os.environ["BARPILOT_APP"]
    if os.environ.get("__CFBundleIdentifier"):
        return os.environ["__CFBundleIdentifier"]
    term = os.environ.get("TERM_PROGRAM", "")
    mapping = {
        "iTerm.app": "com.googlecode.iterm2",
        "Apple_Terminal": "com.apple.Terminal",
        "vscode": "com.microsoft.VSCode",
        "WarpTerminal": "dev.warp.Warp-Stable",
        "WezTerm": "com.github.wez.wezterm",
        "ghostty": "com.mitchellh.ghostty",
    }
    return mapping.get(term, "")

def is_unix_socket(path: str) -> bool:
    try:
        return stat.S_ISSOCK(os.stat(path).st_mode)
    except OSError:
        return False

transcript_path = str(parsed.get("transcript_path") or parsed.get("transcriptPath") or "")
if explicit_source:
    source = explicit_source
elif os.environ.get("BARPILOT_SOURCE"):
    source = os.environ["BARPILOT_SOURCE"].strip()
elif "hookEventName" in parsed:
    source = "antigravity"
elif parsed.get("type") == "agent-turn-complete" or ".codex" in transcript_path:
    source = "codex"
elif ".claude" in transcript_path:
    source = "claude-code"
else:
    source = "ai-agent"

is_antigravity = (source == "antigravity") or ("hookEventName" in parsed)

display_names = {
    "claude-code": "Claude",
    "codex": "Codex",
    "antigravity": "Antigravity",
}
display_name = display_names.get(source, "Agent")

state = None
label = None
ttl = None
agy_event_name = ""

if is_antigravity:
    agy_event_name = str(parsed.get("hookEventName") or "")
    tool_call = parsed.get("toolCall") if isinstance(parsed.get("toolCall"), dict) else {}
    tool_name = str(tool_call.get("name") or "")
    term_reason = str(parsed.get("terminationReason") or "")
    err_msg = str(parsed.get("error") or "").strip()

    if agy_event_name == "PreInvocation":
        state = "working"
        label = display_name
        ttl = 300
    elif agy_event_name == "PreToolUse":
        state = "working"
        label = (tool_name[:16] if tool_name else display_name)
        ttl = 300
    elif agy_event_name == "PostToolUse":
        if err_msg:
            state = "error"
            label = (tool_name[:16] if tool_name else "Tool error")
            ttl = 8
    elif agy_event_name == "SessionStart":
        state = "idle"
    elif agy_event_name == "Stop":
        if term_reason == "ERROR" or err_msg:
            state = "error"
            label = f"{display_name} err"[:16]
            ttl = 10
        elif term_reason == "USER_CANCELED":
            state = "idle"
        else:
            state = "done"
            label = f"{display_name} done"[:16]
    elif fallback_arg in VALID_STATES:
        state = fallback_arg
        label = display_name if state != "idle" else None
        if state in ("working", "waiting"):
            ttl = 300
        elif state == "error":
            ttl = 10
else:
    event_name = str(parsed.get("hook_event_name") or parsed.get("event") or "")
    notify_type = str(parsed.get("type") or "")
    tool_name = str(parsed.get("tool_name") or "")
    message = str(parsed.get("message") or parsed.get("title") or "")
    err_msg = str(parsed.get("error") or "").strip()

    if event_name in ("UserPromptSubmit", "PreToolUse", "PreModelRequest"):
        state = "working"
        label = (tool_name[:16] if tool_name else display_name)
        ttl = 300
    elif event_name == "PostToolUse":
        if err_msg:
            state = "error"
            label = (tool_name[:16] if tool_name else "Tool error")
            ttl = 8
    elif event_name in ("Notification", "PermissionRequest"):
        state = "waiting"
        label = (message.strip()[:16] if message.strip() else "Need input")
        ttl = 300
    elif event_name == "Stop":
        state = "done"
        label = f"{display_name} done"[:16]
    elif event_name in ("Interrupt", "SessionEnd"):
        state = "idle"
    elif notify_type == "agent-turn-complete":
        state = "done"
        label = "Codex done"
    elif notify_type == "approval-requested":
        state = "waiting"
        label = "Codex input"
        ttl = 300
    elif fallback_arg in VALID_STATES:
        state = fallback_arg
        label = display_name if state != "idle" else None
        if state in ("working", "waiting"):
            ttl = 300
        elif state == "error":
            ttl = 10

if state and is_unix_socket(sock_path):
    try:
        payload_obj = {"state": state, "source": source}
        if label:
            payload_obj["label"] = label
        app_id = detect_app()
        if app_id and state != "idle":
            payload_obj["app"] = app_id
        if ttl is not None:
            payload_obj["ttl"] = ttl

        payload = json.dumps(payload_obj, ensure_ascii=False, separators=(",", ":"), allow_nan=False) + "\n"
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as client:
            client.settimeout(1.0)
            client.connect(sock_path)
            client.sendall(payload.encode("utf-8"))
    except Exception:
        pass

if is_antigravity:
    if agy_event_name in ("PreToolUse", "Stop"):
        print("{\"decision\":\"allow\"}")
    else:
        print("{}")
' "$SOCK_PATH" "$@" 2>/dev/null; then
    if (( is_explicit_agy == 1 )); then
        printf '{}\n'
    fi
fi

exit 0
