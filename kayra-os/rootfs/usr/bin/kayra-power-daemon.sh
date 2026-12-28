#!/usr/bin/env bash
#
# kayra-power-daemon.sh - User-side idle manager for Kayra OS.
#
# Runs swayidle with the user's lock and display timeouts, publishes the
# logind idle hint for the automatic suspend service and reports low/critical
# battery levels. It never suspends the system: kayra-power-monitor owns
# automatic suspend under the system-wide administrator policy.
#
# The swayidle timeout commands are plain user commands:
#   lock           -> kayra-lock.sh
#   display off    -> swaymsg output * power off, resume powers on
#   before-sleep   -> kayra-lock.sh
#   idlehint 60    -> lets kayra-power-monitor see that the session is idle
#
# The daemon watches settings.conf and the system-wide battery thresholds and
# restarts swayidle only when the effective user timeout changes. Fullscreen
# windows and the manual Waybar idle inhibitor suppress swayidle's idle
# notifications, so they also suppress the idle hint used by the automatic
# suspend service. The daemon exits when the Wayland session ends.
#
# Started by the Sway configuration with:
#   exec /usr/bin/kayra-power-daemon.sh
#
# Usage: kayra-power-daemon.sh
#
# Dependencies:
#   - swayidle, swaylock, sway, jq (base packages)
#   - kayra-lock.sh wraps swaylock for the lock and sleep commands
#
# Used libraries: single-instance.sh, settings-conf.sh, i18n.sh, klog.sh,
#                notify.sh
# Used commands: swayidle, kayra-lock.sh, swaymsg, date, id, sleep, mkdir,
#                cat, awk, sed, printf
#

set -uo pipefail
export LC_ALL=C.UTF-8

source /usr/lib/kayra/single-instance.sh
single_instance

source /usr/lib/kayra/settings-conf.sh
source /usr/lib/kayra/i18n.sh
declare -n MSG=i18n_LOCK_SUSPEND
source /usr/lib/kayra/klog.sh
source /usr/lib/kayra/notify.sh
source /usr/lib/kayra/kayra-lib.sh

# Symbols Nerd Font Mono "battery_alert".
NOTIFY_ICON=$(printf '%b' '\U000F0083')

LOG_DIR="$HOME/.local/var/log"
DAEMON_LOG="$LOG_DIR/kayra-power-daemon.log"
POWER_SUPPLY_DIR=${KAYRA_POWER_SUPPLY_DIR:-/sys/class/power_supply}

mkdir -p "$LOG_DIR" 2>/dev/null || true
: >"$DAEMON_LOG" 2>/dev/null || true

if ! command -v swayidle >/dev/null 2>&1; then
    log ERROR "swayidle is not installed"
    notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_SWAYIDLE_MISSING]}"
    exit 1
fi

read_user_settings() {  # sets LOCK_MIN, DISPLAY_MIN
    local lock display

    lock=$(conf_get idle_lock_minutes 2>/dev/null) || lock=
    display=$(conf_get idle_display_minutes 2>/dev/null) || display=

    LOCK_MIN=$(normalize_int "$lock" 5 1 120)
    DISPLAY_MIN=$(normalize_int "$display" 10 0 120)

    # The display timeout must not fire before the lock timeout.
    if (( DISPLAY_MIN > 0 && DISPLAY_MIN < LOCK_MIN )); then
        log DEBUG "idle_display_minutes=$DISPLAY_MIN is below idle_lock_minutes=$LOCK_MIN; using $LOCK_MIN"
        DISPLAY_MIN=$LOCK_MIN
    fi
}

read_system_settings() {  # sets LOW_PERCENT, CRITICAL_PERCENT
    local low critical

    low=$(system_conf_get battery_low_percent 2>/dev/null) || low=
    critical=$(system_conf_get battery_critical_percent 2>/dev/null) || critical=

    LOW_PERCENT=$(normalize_int "$low" 20 5 50)
    CRITICAL_PERCENT=$(normalize_int "$critical" 10 1 49)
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

build_swayidle_args() {
    local lock_seconds display_seconds

    lock_seconds=$(( LOCK_MIN * 60 ))
    display_seconds=$(( DISPLAY_MIN * 60 ))

    SWAYIDLE_ARGS=(
        -w
        timeout "$lock_seconds" '/usr/bin/kayra-lock.sh'
    )
    if (( display_seconds > 0 )); then
        SWAYIDLE_ARGS+=(
            timeout "$display_seconds" 'swaymsg "output * power off"'
            resume 'swaymsg "output * power on"'
        )
    fi
    SWAYIDLE_ARGS+=(
        idlehint 60
        before-sleep '/usr/bin/kayra-lock.sh'
        lock '/usr/bin/kayra-lock.sh'
        after-resume 'swaymsg "output * power on"'
    )
}

SWAYIDLE_PID=""
SWAYIDLE_ARGS=()
LAST_SIGNATURE=""

start_swayidle() {
    swayidle "${SWAYIDLE_ARGS[@]}" >>"$DAEMON_LOG" 2>&1 &
    SWAYIDLE_PID=$!
    log INFO "swayidle started (lock=${LOCK_MIN}min display=${DISPLAY_MIN}min)"
}

stop_swayidle() {
    if [[ -n $SWAYIDLE_PID ]]; then
        kill "$SWAYIDLE_PID" 2>/dev/null || true
        wait "$SWAYIDLE_PID" 2>/dev/null || true
        SWAYIDLE_PID=""
    fi
}

refresh_swayidle() {
    local signature

    read_user_settings
    signature="lock=${LOCK_MIN} display=${DISPLAY_MIN}"

    if [[ $signature != "$LAST_SIGNATURE" ]]; then
        stop_swayidle
        build_swayidle_args
        start_swayidle
        LAST_SIGNATURE=$signature
    fi
}

low_notified=0
critical_notified=0
last_low=""
last_critical=""

check_battery() {
    local percent

    read_system_settings

    if [[ $LOW_PERCENT != "$last_low" || $CRITICAL_PERCENT != "$last_critical" ]]; then
        low_notified=0
        critical_notified=0
        last_low=$LOW_PERCENT
        last_critical=$CRITICAL_PERCENT
    fi

    if ! has_battery || ! on_battery; then
        low_notified=0
        critical_notified=0
        return 0
    fi

    percent=$(battery_percent) || return 0
    [[ -n $percent ]] || return 0

    if (( percent > LOW_PERCENT + 2 )); then
        low_notified=0
    fi
    if (( percent > CRITICAL_PERCENT + 3 )); then
        critical_notified=0
    fi

    if (( percent <= LOW_PERCENT && low_notified == 0 )); then
        notify_warn "${MSG[NOTIFY_TITLE]}" \
            "$(i18n_template "${MSG[NOTIFY_LOW_BATTERY]}" PERCENT="$percent")"
        log WARN "Low battery: ${percent}%"
        low_notified=1
    fi

    if (( percent <= CRITICAL_PERCENT && critical_notified == 0 )); then
        notify_error "${MSG[NOTIFY_TITLE]}" \
            "$(i18n_template "${MSG[NOTIFY_CRITICAL_BATTERY]}" PERCENT="$percent")"
        log ERROR "Critical battery: ${percent}%"
        critical_notified=1
    fi
}

read_user_settings
read_system_settings
last_low=$LOW_PERCENT
last_critical=$CRITICAL_PERCENT
low_notified=0
critical_notified=0
refresh_swayidle

log INFO "Power daemon started (low=${LOW_PERCENT}% critical=${CRITICAL_PERCENT}%)"

while :; do
    if ! wayland_available; then
        log INFO "Wayland session ended; stopping"
        stop_swayidle
        break
    fi

    refresh_swayidle

    if [[ -n $SWAYIDLE_PID ]] && ! kill -0 "$SWAYIDLE_PID" 2>/dev/null; then
        if ! wayland_available; then
            log INFO "Wayland session ended; stopping"
            SWAYIDLE_PID=""
            break
        fi
        log WARN "swayidle exited; restarting"
        SWAYIDLE_PID=""
        start_swayidle
    fi

    check_battery
    sleep 10
done
