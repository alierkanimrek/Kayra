#!/usr/bin/env bash
#
# device-client.sh - client helpers for the Kayra device service
#                    (source it; do not execute it).
#
# The library is a transport layer for
# /run/kayra-device-services/devices.sock. It is meant for user scripts in the
# desktop session and does not depend on $HOME, i18n or notifications.
#
# API
#   device_service_available
#       Return 0 when the job socket exists.
#   device_call <cmd> [parm-json]
#       Send one request and read events until the terminal res line.
#       Returns 0 when a res line was received, 1 on a transport error and
#       2 when another job is running.
#   device_driver_change <device-key> <module>
#   device_inventory_get [device-key]
#   device_inventory_refresh
#   device_result_ok
#   device_result_code
#   device_result_msg
#   device_result_data
#   device_result_reason
#
# GLOBALS
#   DEVICE_SOCK    job socket (default /run/kayra-device-services/devices.sock)
#   DEVICE_LOCK    job lock   (default /run/kayra-device-services/devices.lock)
#   DEVICE_RES     last res line, empty on a transport error
#   DEVICE_EVENTS  array of evt lines received for the last request
#
# IMPORTANT
#   device_call and the convenience functions update globals in the caller
#   shell. Do not call them inside $(...) or a pipeline when the globals are
#   needed; the subshell would keep the changes.
#
# Used commands: socat, flock (via socat-link.sh), jq, date
#

DEVICE_SOCAT_LINK=${DEVICE_SOCAT_LINK:-/usr/local/lib/kayra/socat-link.sh}
# shellcheck source=/dev/null
. "$DEVICE_SOCAT_LINK"

DEVICE_SOCK=${DEVICE_SOCK:-/run/kayra-device-services/devices.sock}
DEVICE_LOCK=${DEVICE_LOCK:-/run/kayra-device-services/devices.lock}

DEVICE_RES=""
DEVICE_EVENTS=()

DEVICE_JQ=${SL_JQ:-$(command -v jq 2>/dev/null || true)}

device_service_available() {
    [ -S "$DEVICE_SOCK" ]
}

device_call() {  # device_call <cmd> [parm-json] -> 0 res, 1 error, 2 busy
    local cmd=${1:?command required}
    local parm=${2:-[]}
    local line type id req deadline rc=1 wait_rc

    DEVICE_RES=""
    DEVICE_EVENTS=()

    [ -n "$DEVICE_JQ" ] || return 1
    [ -n "$SL_SOCAT" ] || return 1
    device_service_available || return 1

    sl_wait "$DEVICE_LOCK" 10
    wait_rc=$?
    if [ "$wait_rc" -eq 2 ]; then
        return 2
    elif [ "$wait_rc" -ne 0 ]; then
        return 1
    fi

    sl_connect "$DEVICE_SOCK" || return 1

    id="$(date +%s%N)-$$"
    if ! req=$(sl_msg req id="$id" owner="$(sl_owner)" cmd="$cmd" parm="$parm"); then
        sl_close
        return 1
    fi

    if ! printf '%s\n' "$req" >&"$SL_OUT" 2>/dev/null; then
        sl_close
        return 1
    fi

    # A driver change may run modprobe and rollback; bound the whole request.
    deadline=$(( SECONDS + 90 ))
    while (( SECONDS < deadline )); do
        IFS= read -r -t 30 line <&"$SL_IN" || break
        type=$("$DEVICE_JQ" -r '.type // empty' <<<"$line" 2>/dev/null)
        case "$type" in
            evt) DEVICE_EVENTS+=("$line") ;;
            res) DEVICE_RES=$line; rc=0; break ;;
        esac
    done

    sl_close
    return "$rc"
}

device_driver_change() {  # device_driver_change <device-key> <module>
    local key=${1:?device key required}
    local module=${2:?module required}
    local parm

    parm=$("$DEVICE_JQ" -cn --arg key "$key" --arg module "$module" \
        '[$key, $module]') || return 1
    device_call driver.change "$parm"
}

device_inventory_get() {  # device_inventory_get [device-key]
    local key=${1:-}
    local parm='[]'

    if [ -n "$key" ]; then
        parm=$("$DEVICE_JQ" -cn --arg key "$key" '[$key]') || return 1
    fi
    device_call inventory.get "$parm"
}

device_inventory_refresh() {
    device_call inventory.refresh '[]'
}

device_result_ok() {
    [ -n "$DEVICE_RES" ] || return 1
    "$DEVICE_JQ" -e '.ok == true' <<<"$DEVICE_RES" >/dev/null 2>&1
}

device_result_code() {
    [ -n "$DEVICE_RES" ] || return 1
    "$DEVICE_JQ" -r '.code // empty' <<<"$DEVICE_RES" 2>/dev/null
}

device_result_msg() {
    [ -n "$DEVICE_RES" ] || return 1
    "$DEVICE_JQ" -r '.msg // empty' <<<"$DEVICE_RES" 2>/dev/null
}

device_result_data() {
    [ -n "$DEVICE_RES" ] || return 1
    "$DEVICE_JQ" -c '.data // {}' <<<"$DEVICE_RES" 2>/dev/null
}

device_result_reason() {
    [ -n "$DEVICE_RES" ] || return 1
    "$DEVICE_JQ" -r '.data.reason // empty' <<<"$DEVICE_RES" 2>/dev/null
}
