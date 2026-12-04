#!/usr/bin/env bash
#
# keyboard-client.sh - client helpers for the Kayra keyboard service
#                      (source it; do not execute it).
#
# The library talks to the kayra-keyboard-services job socket with
# socat-link.sh. It is meant for user scripts in the desktop session:
#
#     source /usr/local/lib/kayra/keyboard-client.sh
#
#     if keyboard_apply_system tr f; then
#         keyboard_result_ok && echo "system layout applied"
#     fi
#
#   keyboard_call <cmd> [parm-json]
#       Sends one request. Returns 0 when a res line was received, 1 on a
#       transport error. Sets the globals below.
#   keyboard_apply_system <layout> <variant>
#       Asks the service to apply the layout to /etc/greetd/sway-config and
#       the matching console keymap to /etc/rc.conf. Returns 0 when a res line
#       was received, 1 on a transport error. Check keyboard_result_ok after.
#   keyboard_result_ok
#       Returns 0 when the last res has ok=true.
#
# GLOBALS
#   KEYBOARD_SOCK   job socket (default /run/kayra-keyboard-services/keyboard.sock)
#   KEYBOARD_LOCK   job lock   (default /run/kayra-keyboard-services/keyboard.lock)
#   KEYBOARD_RES    last res line, empty on a transport error
#   KEYBOARD_EVENTS array of evt lines received for the last request
#
# IMPORTANT
#   keyboard_call and keyboard_apply_system update globals in the caller
#   shell. Do not call them inside $(...) or a pipeline when the globals are
#   needed.
#
# Used commands: socat, flock (via socat-link.sh), jq, date
#

. /usr/local/lib/kayra/socat-link.sh

KEYBOARD_SOCK=${KEYBOARD_SOCK:-/run/kayra-keyboard-services/keyboard.sock}
KEYBOARD_LOCK=${KEYBOARD_LOCK:-/run/kayra-keyboard-services/keyboard.lock}

KEYBOARD_RES=""
KEYBOARD_EVENTS=()

KEYBOARD_JQ=${SL_JQ:-$(command -v jq 2>/dev/null || true)}

keyboard_call() {  # keyboard_call <cmd> [parm-json] -> 0 res received, 1 error
    local cmd=${1:?command required}
    local parm=${2:-[]}
    local line type id req deadline rc=1

    KEYBOARD_RES=""
    KEYBOARD_EVENTS=()

    [ -n "$KEYBOARD_JQ" ] || return 1
    [ -n "$SL_SOCAT" ] || return 1
    [ -S "$KEYBOARD_SOCK" ] || return 1

    sl_wait "$KEYBOARD_LOCK" 10 || return 1
    sl_connect "$KEYBOARD_SOCK" || return 1

    id="$(date +%s%N)-$$"
    if ! req=$(sl_msg req id="$id" owner="$(sl_owner)" cmd="$cmd" parm="$parm"); then
        sl_close
        return 1
    fi

    if ! printf '%s\n' "$req" >&"$SL_OUT" 2>/dev/null; then
        sl_close
        return 1
    fi

    # Writing two small system files is fast. The deadline bounds the whole
    # request in case the service is stuck.
    deadline=$(( SECONDS + 20 ))
    while (( SECONDS < deadline )); do
        IFS= read -r -t 10 line <&"$SL_IN" || break
        type=$("$KEYBOARD_JQ" -r '.type // empty' <<<"$line" 2>/dev/null)
        case "$type" in
            evt) KEYBOARD_EVENTS+=("$line") ;;
            res) KEYBOARD_RES=$line; rc=0; break ;;
        esac
    done

    sl_close
    return "$rc"
}

keyboard_apply_system() {  # keyboard_apply_system <layout> <variant>
    local layout=${1:?layout required}
    local variant=${2:-}
    local parm

    parm=$("$KEYBOARD_JQ" -cn --arg layout "$layout" --arg variant "$variant" \
        '[$layout, $variant]') || return 1
    keyboard_call apply "$parm"
}

keyboard_result_ok() {
    [ -n "$KEYBOARD_RES" ] || return 1
    "$KEYBOARD_JQ" -e '.ok == true' <<<"$KEYBOARD_RES" >/dev/null 2>&1
}
