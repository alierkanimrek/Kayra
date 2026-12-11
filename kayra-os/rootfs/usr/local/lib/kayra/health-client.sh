#!/usr/bin/env bash
#
# health-client.sh - client helpers for the Kayra system health service
#                    (source it; do not execute it).
#
# The library talks to the kayra-health-services job socket with socat-link.sh.
# It is meant for user scripts in the desktop session:
#
#     source /usr/local/lib/kayra/health-client.sh
#
#     if ! health_thresholds; then
#         echo "health service is not running"
#     fi
#
#     health_set_thresholds '{"health_cpu_warn_percent": 88}'
#     if health_result_ok; then
#         echo "saved"
#     fi
#
#     health_open_menu cpu
#
# API
#   health_call <cmd> [data-json]
#       Sends one request. Returns 0 when a res line was received, 1 on a
#       transport error. Sets the globals below. The health handler reads its
#       parameters from the "data" field, so the optional argument is a JSON
#       object (default: {}).
#   health_thresholds
#       Requests the effective values, shipped defaults, allowed ranges and
#       text keys. Returns 0 when a res line was received, 1 on a transport
#       error. The caller checks health_result_ok.
#   health_set_thresholds <json-object>
#       Requests a threshold update. The service validates every key and value
#       before writing /etc/kayra/kayra.conf and signalling the sampler.
#   health_open_menu [filter]
#       Opens the health settings front-end with a filter (cpu, gpu, memory,
#       disk, general or all; default: all). It execs
#       /usr/local/bin/kayra-health-settings.sh, so the calling script is
#       replaced by the menu.
#   health_result_ok
#       Returns 0 when the last res has ok=true.
#   health_result_code
#       Prints the application code of the last res (empty when unavailable).
#   health_result_msg
#       Prints the message of the last res (English service text, for logs).
#
# GLOBALS
#   HEALTH_SOCK    job socket (default /run/kayra-health/health.sock)
#   HEALTH_LOCK    job lock   (default /run/kayra-health/health.lock)
#   HEALTH_RES     last res line, empty on a transport error
#   HEALTH_EVENTS  array of evt lines received for the last request
#
# IMPORTANT
#   health_call updates globals in the caller shell. Do not call it inside
#   $(...) or a pipeline when the globals are needed; the subshell would keep
#   the changes. health_result_ok is safe in $(...) because it only reads.
#
# Used commands: socat, flock (via socat-link.sh), jq, date
#

. /usr/local/lib/kayra/socat-link.sh

HEALTH_SOCK=${HEALTH_SOCK:-/run/kayra-health/health.sock}
HEALTH_LOCK=${HEALTH_LOCK:-/run/kayra-health/health.lock}
HEALTH_MENU=${HEALTH_MENU:-/usr/local/bin/kayra-health-settings.sh}

HEALTH_RES=""
HEALTH_EVENTS=()

HEALTH_JQ=${SL_JQ:-$(command -v jq 2>/dev/null || true)}

health_call() {  # health_call <cmd> [data-json] -> 0 res received, 1 error
    local cmd=${1:?command required}
    local data=${2:-'{}'}
    local line type id req deadline rc=1

    HEALTH_RES=""
    HEALTH_EVENTS=()

    [ -n "$HEALTH_JQ" ] || return 1
    [ -n "$SL_SOCAT" ] || return 1
    [ -S "$HEALTH_SOCK" ] || return 1

    sl_wait "$HEALTH_LOCK" 10 || return 1
    sl_connect "$HEALTH_SOCK" || return 1

    id="$(date +%s%N)-$$"
    if ! req=$(sl_msg req id="$id" owner="$(sl_owner)" cmd="$cmd" data="$data"); then
        sl_close
        return 1
    fi

    if ! printf '%s\n' "$req" >&"$SL_OUT" 2>/dev/null; then
        sl_close
        return 1
    fi

    # The handler only reads the state or writes a small settings file, so a
    # short deadline is enough. The per-read timeout covers a busy job lock.
    deadline=$(( SECONDS + 20 ))
    while (( SECONDS < deadline )); do
        IFS= read -r -t 10 line <&"$SL_IN" || break
        type=$("$HEALTH_JQ" -r '.type // empty' <<<"$line" 2>/dev/null)
        case "$type" in
            evt) HEALTH_EVENTS+=("$line") ;;
            res) HEALTH_RES=$line; rc=0; break ;;
        esac
    done

    sl_close
    return "$rc"
}

health_thresholds() {
    health_call thresholds '{}'
}

health_set_thresholds() {  # health_set_thresholds <json-object>
    local data=${1:?threshold object required}

    health_call set-thresholds "$data"
}

health_open_menu() {  # health_open_menu [filter]
    local filter=${1:-all}

    exec "$HEALTH_MENU" --filter "$filter"
}

health_result_ok() {
    [ -n "$HEALTH_RES" ] || return 1
    [ -n "$HEALTH_JQ" ] || return 1
    "$HEALTH_JQ" -e '.ok == true' <<<"$HEALTH_RES" >/dev/null 2>&1
}

health_result_code() {
    [ -n "$HEALTH_RES" ] || return 1
    [ -n "$HEALTH_JQ" ] || return 1
    "$HEALTH_JQ" -r '.code // empty' <<<"$HEALTH_RES" 2>/dev/null
}

health_result_msg() {
    [ -n "$HEALTH_RES" ] || return 1
    [ -n "$HEALTH_JQ" ] || return 1
    "$HEALTH_JQ" -r '.msg // empty' <<<"$HEALTH_RES" 2>/dev/null
}
