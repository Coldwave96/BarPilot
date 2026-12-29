# BarPilot zsh integration hook
# Source from ~/.zshrc:
#   source "$HOME/Library/Application Support/BarPilot/hooks/barpilot-zsh.zsh"
#
# Optional environment variables:
#   BARPILOT_SOCK           Socket path (default: ~/Library/Application Support/BarPilot/barpilot.sock)
#   BARPILOT_ZSH_THRESHOLD  Seconds before reporting a running command (default: 5)
#   BARPILOT_ZSH_IGNORE     Extended regex of interactive commands to ignore
#   BARPILOT_APP            Override bundle ID opened when tapping the pet

[[ -n "${_BARPILOT_ZSH_LOADED:-}" ]] && return 0
_BARPILOT_ZSH_LOADED=1

autoload -Uz add-zsh-hook

: "${BARPILOT_SOCK:=$HOME/Library/Application Support/BarPilot/barpilot.sock}"
: "${BARPILOT_ZSH_THRESHOLD:=5}"
: "${BARPILOT_ZSH_IGNORE:=^(vim|nvim|vi|nano|less|more|man|top|htop|btop|ssh|tmux|screen|fg|bg|claude|codex|agy)$}"

typeset -g _bp_source="zsh-$$"
typeset -g _bp_timer_pid=""
typeset -g _bp_cmd_label=""
typeset -g _bp_cmd_app=""
typeset -g _bp_marker=""
typeset -gi _bp_cmd_seq=0

_bp_python_bin() {
    local py
    py="$(command -v python3 2>/dev/null || echo /usr/bin/python3)"
    [[ -x "$py" ]] && print -r -- "$py"
}

_bp_detect_app() {
    if [[ -n "${BARPILOT_APP:-}" ]]; then
        print -r -- "$BARPILOT_APP"
        return
    fi
    if [[ -n "${__CFBundleIdentifier:-}" ]]; then
        print -r -- "$__CFBundleIdentifier"
        return
    fi
    case "${TERM_PROGRAM:-}" in
        iTerm.app)      print -r -- "com.googlecode.iterm2" ;;
        Apple_Terminal) print -r -- "com.apple.Terminal" ;;
        vscode)         print -r -- "com.microsoft.VSCode" ;;
        WarpTerminal)   print -r -- "dev.warp.Warp-Stable" ;;
        WezTerm)        print -r -- "com.github.wez.wezterm" ;;
        ghostty)        print -r -- "com.mitchellh.ghostty" ;;
        *)              print -r -- "" ;;
    esac
}

_bp_extract_command() {
    emulate -L zsh
    local raw_cmd="$1"
    local -a words
    words=(${(z)raw_cmd})

    local word skip_next=0
    for word in "${words[@]}"; do
        if (( skip_next )); then
            skip_next=0
            continue
        fi
        # Skip leading environment assignments (e.g. FOO=1 bar).
        if [[ "$word" =~ '^[A-Za-z_][A-Za-z0-9_]*=' ]]; then
            continue
        fi
        case "$word" in
            env|command|noglob|builtin|exec|time|nocorrect)
                continue
                ;;
            sudo)
                continue
                ;;
            -u|-g|-C|-h|-p|-T)
                skip_next=1
                continue
                ;;
            -*)
                continue
                ;;
            *)
                print -r -- "${word##*/}"
                return 0
                ;;
        esac
    done
    return 1
}

_bp_send_status() {
    local sock="${BARPILOT_SOCK:-$HOME/Library/Application Support/BarPilot/barpilot.sock}"
    [[ -S "$sock" ]] || return 0
    local py
    py="$(_bp_python_bin)" || return 0
    [[ -n "$py" ]] || return 0

    local state="$1"
    local label="$2"
    local app="$3"
    local ttl="$4"
    local source_id="$5"

    "$py" - "$sock" "$state" "$label" "$app" "$ttl" "$source_id" <<'PY' 2>/dev/null || true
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

_bp_cancel_timer() {
    if [[ -n "$_bp_timer_pid" ]]; then
        kill "$_bp_timer_pid" 2>/dev/null || true
        _bp_timer_pid=""
    fi
}

_bp_preexec() {
    emulate -L zsh
    setopt nomonitor nonotify

    local raw_cmd="${3:-$1}"
    local first_word
    first_word="$(_bp_extract_command "$raw_cmd")" || return 0
    [[ -n "$first_word" ]] || return 0

    if [[ -n "${BARPILOT_ZSH_IGNORE:-}" && "$first_word" =~ ${BARPILOT_ZSH_IGNORE} ]]; then
        return 0
    fi

    local sock="${BARPILOT_SOCK:-$HOME/Library/Application Support/BarPilot/barpilot.sock}"
    [[ -S "$sock" ]] || return 0

    _bp_cancel_timer
    [[ -n "$_bp_marker" ]] && rm -f "$_bp_marker" 2>/dev/null

    local threshold="${BARPILOT_ZSH_THRESHOLD:-5}"
    if [[ ! "$threshold" =~ ^[0-9]+([.][0-9]+)?$ ]]; then
        threshold="5"
    fi

    _bp_cmd_seq=$(( _bp_cmd_seq + 1 ))
    local label="${first_word[1,18]}"
    local app="$(_bp_detect_app)"
    local marker="${TMPDIR:-/tmp}/barpilot-zsh-$$-${_bp_cmd_seq}.active"

    _bp_cmd_label="$label"
    _bp_cmd_app="$app"
    _bp_marker="$marker"

    {
        local sleep_pid=""
        trap '[[ -n "$sleep_pid" ]] && kill "$sleep_pid" 2>/dev/null; exit 0' TERM INT HUP
        if [[ "$threshold" =~ ^[0-9]+$ ]] && (( threshold > 0 )) && zmodload -F zsh/zselect b:zselect 2>/dev/null; then
            zselect -t $(( threshold * 100 )) || true
        elif [[ "$threshold" != "0" ]]; then
            sleep "$threshold" &
            sleep_pid=$!
            wait "$sleep_pid" || exit 0
        fi
        : > "$marker"
        _bp_send_status "working" "$label" "$app" "3600" "$_bp_source"
    } >/dev/null 2>&1 &!
    _bp_timer_pid="$!"
}

_bp_precmd() {
    local exit_code=$?
    emulate -L zsh
    setopt nomonitor nonotify

    _bp_cancel_timer

    if [[ -n "$_bp_marker" && -f "$_bp_marker" ]]; then
        rm -f "$_bp_marker" 2>/dev/null
        local label="$_bp_cmd_label"
        local app="$_bp_cmd_app"
        if (( exit_code == 0 )); then
            { _bp_send_status "done" "$label" "$app" "" "$_bp_source"; } >/dev/null 2>&1 &!
        elif (( exit_code == 130 || exit_code == 146 || exit_code == 148 )); then
            { _bp_send_status "idle" "" "" "" "$_bp_source"; } >/dev/null 2>&1 &!
        else
            { _bp_send_status "error" "${label} (${exit_code})" "$app" "10" "$_bp_source"; } >/dev/null 2>&1 &!
        fi
    fi

    _bp_cmd_label=""
    _bp_cmd_app=""
    _bp_marker=""
}

_bp_zshexit() {
    emulate -L zsh
    _bp_cancel_timer
    if [[ -n "$_bp_marker" && -f "$_bp_marker" ]]; then
        rm -f "$_bp_marker" 2>/dev/null
        _bp_send_status "idle" "" "" "" "$_bp_source"
    fi
}

add-zsh-hook preexec _bp_preexec
add-zsh-hook precmd _bp_precmd
add-zsh-hook zshexit _bp_zshexit
