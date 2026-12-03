#!/bin/bash
#
# monitor.sh - automatic suspend monitor for Kayra OS.
#
# Runs as root under the kayra-power-monitor runit service. It reads the
# system-wide policy from /etc/default/kayra.conf and the administrator
# override /etc/kayra/kayra.conf through system_conf_get(). It follows the
# logind IdleHint property of the active graphical sessions and suspends the
# machine when the configured timeout has elapsed.
#
# The idle hint is published by the user-side kayra-power-daemon.sh with
# "swayidle idlehint 60". Fullscreen windows and the manual Waybar idle
# inhibitor suppress the compositor idle notification, so no idle hint is set
# and the monitor does not suspend during presentations or fullscreen video.
#
# Package and update operations are checked before every suspend:
#   - the native XBPS lock /var/db/xbps/lock
#   - /run/kayra-package-services/state.json
# A busy operation defers the suspend and gives the package job a grace period.
#
# Critical battery is handled independently of the idle hint. It uses the same
# package/update guard; a busy package operation defers it as well.
#
# The monitor writes /run/kayra-power-monitor/state.json for the user menu:
#   {"state":"active|idle|deferred|suspended|failed|disabled",
#    "reason":"none|package|critical|idle|suspend",
#    "threshold_minutes":30,"idle_since":0,"updated":"...",
#    "last_suspend":"..."}
#
# Used libraries: settings-conf.sh (system_conf_get), kayra-xbps-lock.sh
# Used commands: jq, loginctl, cat, date, awk, sed, sleep, logger, mktemp,
#                chmod, chown, mv, rm, id
#

set -uo pipefail
trap '' PIPE

export LC_ALL=C.UTF-8
PATH=/usr/bin:/usr/sbin:/bin:/sbin
umask 027

STATE_FILE=${STATE_FILE:-/run/kayra-power-monitor/state.json}
PACKAGE_STATE=${PACKAGE_STATE:-/run/kayra-package-services/state.json}
POWER_SUPPLY_DIR=${KAYRA_POWER_SUPPLY_DIR:-/sys/class/power_supply}
INTERVAL=${KAYRA_POWER_MONITOR_INTERVAL:-10}

. /usr/local/lib/kayra/settings-conf.sh
. /usr/local/lib/kayra/kayra-xbps-lock.sh

JQ=${SL_JQ:-$(command -v jq 2>/dev/null || true)}

if [[ -z $JQ ]]; then
    logger -t kayra-power-monitor -p user.err "jq is not installed" 2>/dev/null || true
    exit 1
fi

log_svc() {  # log_svc <level> <message>
    logger -t kayra-power-monitor -p "user.$1" -- "$2" 2>/dev/null || true
}

normalize_int() {  # normalize_int <value> <default> <min> <max>
    local value=${1:-} default=$2 min=$3 max=$4

    [[ $value =~ ^[0-9]+$ ]] || value=$default
    value=$((10#$value))
    (( value < min )) && value=$min
    (( value > max )) && value=$max
    printf '%s\n' "$value"
}

read_policy() {
    local value

    value=$(system_conf_get auto_suspend_battery_minutes 2>/dev/null) || value=
    SUSPEND_BATTERY_MIN=$(normalize_int "$value" 30 0 240)

    value=$(system_conf_get auto_suspend_ac_minutes 2>/dev/null) || value=
    SUSPEND_AC_MIN=$(normalize_int "$value" 0 0 240)

    value=$(system_conf_get battery_low_percent 2>/dev/null) || value=
    LOW_PERCENT=$(normalize_int "$value" 20 5 50)

    value=$(system_conf_get battery_critical_percent 2>/dev/null) || value=
    CRITICAL_PERCENT=$(normalize_int "$value" 10 1 49)
    if (( CRITICAL_PERCENT >= LOW_PERCENT )); then
        CRITICAL_PERCENT=$(( LOW_PERCENT > 1 ? LOW_PERCENT - 1 : 1 ))
    fi
}

has_battery() {
    local f

    for f in "$POWER_SUPPLY_DIR"/BAT*/capacity; do
        [ -r "$f" ] && return 0
    done
    return 1
}

battery_percent() {  # prints the lowest capacity, empty when unavailable
    local f value min=""

    for f in "$POWER_SUPPLY_DIR"/BAT*/capacity; do
        [ -r "$f" ] || continue
        read -r value <"$f" || continue
        [[ $value =~ ^[0-9]+$ ]] || continue
        (( value < 0 || value > 100 )) && continue
        if [[ -z $min ]] || (( value < min )); then
            min=$value
        fi
    done

    [ -n "$min" ] && printf '%s\n' "$min"
}

on_battery() {
    local f value

    for f in "$POWER_SUPPLY_DIR"/BAT*/status; do
        [ -r "$f" ] || continue
        read -r value <"$f" || continue
        [ "$value" = "Discharging" ] && return 0
    done

    for f in "$POWER_SUPPLY_DIR"/A*/online; do
        [ -r "$f" ] || continue
        read -r value <"$f" || continue
        [ "$value" = "1" ] && return 1
    done

    has_battery
}

package_state_busy() {
    local state

    [ -r "$PACKAGE_STATE" ] || return 1
    state=$(cat -- "$PACKAGE_STATE" 2>/dev/null) || return 1
    "$JQ" -e '(.state // "") == "running"' <<<"$state" >/dev/null 2>&1
}

package_busy() {
    xbps_busy || package_state_busy
}

graphical_sessions() {  # prints active graphical session ids
    local sid type active

    for sid in $(loginctl list-sessions --no-legend 2>/dev/null | awk '{print $1}'); do
        [[ -n $sid ]] || continue
        type=$(loginctl show-session "$sid" -p Type --value 2>/dev/null) || continue
        case "$type" in
            wayland|x11) ;;
            *) continue ;;
        esac
        active=$(loginctl show-session "$sid" -p Active --value 2>/dev/null) || continue
        [ "$active" = "yes" ] || continue
        printf '%s\n' "$sid"
    done
}

all_graphical_idle() {
    local sid idle count=0

    while IFS= read -r sid; do
        [[ -n $sid ]] || continue
        idle=$(loginctl show-session "$sid" -p IdleHint --value 2>/dev/null) || return 1
        [ "$idle" = "yes" ] || return 1
        count=$((count + 1))
    done < <(graphical_sessions)

    (( count > 0 ))
}

lock_sessions() {
    local sid

    while IFS= read -r sid; do
        [[ -n $sid ]] || continue
        loginctl lock-session "$sid" >/dev/null 2>&1 || true
    done < <(graphical_sessions)
}

write_state() {  # write_state <state> [reason]
    local state=$1 reason=${2:-none} line tmp

    line=$("$JQ" -cn --arg state "$state" --arg reason "$reason" \
        --argjson threshold "$THRESHOLD" \
        --argjson idle_since "$IDLE_SINCE" \
        --arg updated "$(date -u +%FT%TZ)" \
        --arg last_suspend "$LAST_SUSPEND" \
        '{state: $state, reason: $reason, threshold_minutes: $threshold,
          idle_since: $idle_since, updated: $updated,
          last_suspend: $last_suspend}') || return 1

    tmp=$(mktemp "${STATE_FILE}.XXXXXX") || return 1
    if ! printf '%s\n' "$line" >"$tmp"; then
        rm -f -- "$tmp"
        return 1
    fi
    chmod 0644 "$tmp" 2>/dev/null || true
    chown root:root "$tmp" 2>/dev/null || true
    mv -f -- "$tmp" "$STATE_FILE" || {
        rm -f -- "$tmp"
        return 1
    }
}

log_transition() {  # log_transition <state> <reason>
    local key="$1:$2"

    [[ $key == "$LAST_STATE_KEY" ]] && return 0
    LAST_STATE_KEY=$key
    log_svc info "state: $1 (reason: $2, threshold: ${THRESHOLD}min)"
}

attempt_suspend() {  # attempt_suspend <reason>
    local reason=$1

    lock_sessions
    log_svc info "Suspending the system (reason: $reason)"
    if loginctl suspend; then
        LAST_SUSPEND=$(date -u +%FT%TZ)
        IDLE_SINCE=0
        DEFER_UNTIL=0
        LAST_STATE_KEY=""
        log_svc info "Resumed after suspend"
        sleep 5
        return 0
    fi

    log_svc err "loginctl suspend failed"
    IDLE_SINCE=0
    CRITICAL_DONE=0
    DEFER_UNTIL=$(( $(date +%s) + 300 ))
    write_state failed suspend || true
    log_transition failed suspend || true
    sleep 30
    return 1
}

THRESHOLD=0
IDLE_SINCE=0
DEFER_UNTIL=0
LAST_SUSPEND=""
LAST_POLICY_SIG=""
LAST_STATE_KEY=""
CRITICAL_DONE=0

read_policy
log_svc info "Monitor started (battery=${SUSPEND_BATTERY_MIN}min ac=${SUSPEND_AC_MIN}min low=${LOW_PERCENT}% critical=${CRITICAL_PERCENT}%)"

while :; do
    read_policy
    policy_sig="battery=${SUSPEND_BATTERY_MIN} ac=${SUSPEND_AC_MIN} low=${LOW_PERCENT} critical=${CRITICAL_PERCENT}"
    if [[ $policy_sig != "$LAST_POLICY_SIG" ]]; then
        [[ -n $LAST_POLICY_SIG ]] && log_svc info "Policy changed; idle timer reset"
        LAST_POLICY_SIG=$policy_sig
        IDLE_SINCE=0
        DEFER_UNTIL=0
        CRITICAL_DONE=0
        LAST_STATE_KEY=""
    fi

    NOW=$(date +%s)

    if on_battery; then
        THRESHOLD=$SUSPEND_BATTERY_MIN
    else
        THRESHOLD=$SUSPEND_AC_MIN
    fi

    # Critical battery is a safety action and does not wait for the idle hint.
    if has_battery && on_battery; then
        percent=$(battery_percent) || percent=
        if [[ -n $percent ]]; then
            if (( percent > CRITICAL_PERCENT + 3 )); then
                CRITICAL_DONE=0
            fi
            if (( percent <= CRITICAL_PERCENT && CRITICAL_DONE == 0 )); then
                if package_busy; then
                    log_transition deferred package
                    DEFER_UNTIL=$((NOW + 300))
                    write_state deferred package || true
                    sleep "$INTERVAL"
                    continue
                fi
                CRITICAL_DONE=1
                write_state suspended critical || true
                log_transition suspended critical
                attempt_suspend critical
                continue
            fi
        fi
    else
        CRITICAL_DONE=0
    fi

    if (( THRESHOLD == 0 )); then
        IDLE_SINCE=0
        DEFER_UNTIL=0
        write_state disabled none || true
        log_transition disabled none
        sleep "$INTERVAL"
        continue
    fi

    if all_graphical_idle; then
        if (( IDLE_SINCE == 0 )); then
            IDLE_SINCE=$NOW
        fi

        if package_busy; then
            DEFER_UNTIL=$((NOW + 300))
            write_state deferred package || true
            log_transition deferred package
        elif (( NOW - IDLE_SINCE >= THRESHOLD * 60 && NOW >= DEFER_UNTIL )); then
            write_state suspended idle || true
            log_transition suspended idle
            attempt_suspend idle
            continue
        else
            write_state idle none || true
            log_transition idle none
        fi
    else
        IDLE_SINCE=0
        DEFER_UNTIL=0
        write_state active none || true
        log_transition active none
    fi

    sleep "$INTERVAL"
done
