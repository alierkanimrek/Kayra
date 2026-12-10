#!/usr/bin/env bash
#
# kayra-night-light.sh - Night light (screen color temperature) for Kayra OS.
#
# Uses gammastep for two modes:
#   manual    - keep one color temperature all day (gammastep -O)
#   schedule  - use day/night temperatures between dusk and dawn
#               (dawn-time/dusk-time in a generated gammastep config)
#
# The supervisor ("run") is started by the Sway configuration. It follows
# ~/.config/kayra/settings.conf and starts gammastep only while
# night_light_enabled is true. The menu and toggle commands only write the
# settings; the running supervisor picks the change up through
# conf_wait_change().
#
# The generated gammastep config lives under ~/.cache/kayra/ so the user's own
# ~/.config/gammastep/config.ini is never overwritten.
#
# Usage:
#   kayra-night-light.sh run       # supervisor (default; called by Sway)
#   kayra-night-light.sh menu      # fuzzel settings menu
#   kayra-night-light.sh toggle    # enable or disable the night light
#   kayra-night-light.sh help      # show this usage
#
# Dependencies:
#   - gammastep (kayra-os/packages.txt)
#   - fuzzel, awk, inotify-tools (fuzzel and awk are base packages;
#     inotify-tools is used by conf_wait_change)
#
# Used libraries: single-instance.sh, settings-conf.sh, i18n.sh, klog.sh,
#                 notify.sh
# Used commands: gammastep, fuzzel, pkill, awk, printf, mkdir, mktemp, mv,
#                chmod, kill, sleep, timeout, basename, head
#

set -uo pipefail
export LC_ALL=C.UTF-8

source /usr/local/lib/kayra/settings-conf.sh
source /usr/local/lib/kayra/i18n.sh
declare -n MSG=i18n_NIGHT_LIGHT
source /usr/local/lib/kayra/klog.sh
source /usr/local/lib/kayra/notify.sh
source /usr/local/lib/kayra/single-instance.sh

# Material Symbols "dark_mode".
NOTIFY_ICON=$(printf '%b' '\U0000E51C')

ICON_CHECK=$(printf '%b' '\U0000E5CA')     # check
ICON_ENABLED=$(printf '%b' '\U0000E837')   # radio_button_checked
ICON_DISABLED=$(printf '%b' '\U0000E836')  # radio_button_unchecked
ICON_MODE=$(printf '%b' '\U0000E8B8')      # tune
ICON_TEMP=$(printf '%b' '\U0000E51C')      # dark_mode
ICON_DAY=$(printf '%b' '\U0000E30D')       # wb_sunny
ICON_TIME=$(printf '%b' '\U0000E8B5')      # schedule
ICON_RESET=$(printf '%b' '\U0000E042')     # restore

GAMMASTEP_METHOD="wayland"
GENERATED_CONFIG="${XDG_CACHE_HOME:-$HOME/.cache}/kayra/gammastep.ini"
GAMMASTEP_LOG="$HOME/.local/var/log/kayra-night-light.log"

DEFAULT_ENABLED="false"
DEFAULT_MODE="schedule"
DEFAULT_NIGHT_TEMP=3500
DEFAULT_DAY_TEMP=6500
DEFAULT_DUSK="20:00"
DEFAULT_DAWN="07:00"
MIN_TEMP=1000
MAX_TEMP=10000

SCHEDULE_PID=""
APPLIED=0
LAST_SIGNATURE=""

# Prints an integer clamped to the given range; invalid input uses <default>.
normalize_int() {  # normalize_int <value> <default> <min> <max>
    local value=${1:-} default=$2 min=$3 max=$4

    [[ $value =~ ^[0-9]+$ ]] || value=$default
    value=$((10#$value))
    (( value < min )) && value=$min
    (( value > max )) && value=$max
    printf '%s\n' "$value"
}

# Prints true or false; anything else uses <default>.
normalize_bool() {  # normalize_bool <value> <default>
    case "${1:-}" in
        true|false) printf '%s\n' "$1" ;;
        *) printf '%s\n' "$2" ;;
    esac
}

# Prints manual or schedule; anything else uses schedule.
normalize_mode() {  # normalize_mode <value>
    case "${1:-}" in
        manual) printf 'manual\n' ;;
        *) printf 'schedule\n' ;;
    esac
}

# Prints HH:MM; invalid input uses <default>.
normalize_time() {  # normalize_time <value> <default>
    if [[ ${1:-} =~ ^([01][0-9]|2[0-3]):[0-5][0-9]$ ]]; then
        printf '%s\n' "$1"
    else
        printf '%s\n' "$2"
    fi
}

# Loads the night light settings into the global variables. Missing or invalid
# values fall back to the defaults so an older settings file keeps working.
read_settings() {
    local value

    value=$(conf_get night_light_enabled 2>/dev/null | head -n1) || value=
    ENABLED=$(normalize_bool "$value" "$DEFAULT_ENABLED")

    value=$(conf_get night_light_mode 2>/dev/null | head -n1) || value=
    MODE=$(normalize_mode "$value")

    value=$(conf_get night_light_temperature 2>/dev/null | head -n1) || value=
    NIGHT_TEMP=$(normalize_int "$value" "$DEFAULT_NIGHT_TEMP" "$MIN_TEMP" "$MAX_TEMP")

    value=$(conf_get night_light_day_temperature 2>/dev/null | head -n1) || value=
    DAY_TEMP=$(normalize_int "$value" "$DEFAULT_DAY_TEMP" "$MIN_TEMP" "$MAX_TEMP")

    value=$(conf_get night_light_dusk 2>/dev/null | head -n1) || value=
    DUSK=$(normalize_time "$value" "$DEFAULT_DUSK")

    value=$(conf_get night_light_dawn 2>/dev/null | head -n1) || value=
    DAWN=$(normalize_time "$value" "$DEFAULT_DAWN")
}

settings_signature() {
    printf '%s|%s|%s|%s|%s' "$MODE" "$NIGHT_TEMP" "$DAY_TEMP" "$DUSK" "$DAWN"
}

state_label() {  # state_label [true|false]
    if [ "${1:-$ENABLED}" = "true" ]; then
        printf '%s\n' "${MSG[STATE_ON]}"
    else
        printf '%s\n' "${MSG[STATE_OFF]}"
    fi
}

mode_label() {  # mode_label [manual|schedule]
    if [ "${1:-$MODE}" = "manual" ]; then
        printf '%s\n' "${MSG[MODE_MANUAL]}"
    else
        printf '%s\n' "${MSG[MODE_SCHEDULE]}"
    fi
}

# Writes the gammastep config used in the scheduled mode. The file is replaced
# atomically so a running gammastep never reads a partial config.
write_generated_config() {
    local dir tmp

    dir=$(dirname "$GENERATED_CONFIG")
    if ! mkdir -p "$dir"; then
        log ERROR "Cannot create the gammastep config directory: $dir"
        return 1
    fi

    tmp=$(mktemp "$dir/.gammastep.XXXXXX") || {
        log ERROR "Cannot create a temporary gammastep config in $dir"
        return 1
    }

    if ! printf '%s\n' \
        '[general]' \
        "temp-day=$DAY_TEMP" \
        "temp-night=$NIGHT_TEMP" \
        'fade=1' \
        "dawn-time=$DAWN" \
        "dusk-time=$DUSK" \
        'location-provider=manual' \
        '' \
        '[manual]' \
        'lat=0.0' \
        'lon=0.0' >"$tmp"; then
        rm -f "$tmp"
        log ERROR "Cannot write the gammastep config"
        return 1
    fi

    if ! chmod 0644 "$tmp" || ! mv -f "$tmp" "$GENERATED_CONFIG"; then
        rm -f "$tmp"
        log ERROR "Cannot install the gammastep config: $GENERATED_CONFIG"
        return 1
    fi
}

# Stops the scheduled gammastep process, if this script started one.
stop_schedule() {
    if [ -n "${SCHEDULE_PID:-}" ]; then
        kill "$SCHEDULE_PID" 2>/dev/null || true
        wait "$SCHEDULE_PID" 2>/dev/null || true
        SCHEDULE_PID=""
    fi
}

schedule_running() {
    [ -n "${SCHEDULE_PID:-}" ] && kill -0 "$SCHEDULE_PID" 2>/dev/null
}

# Removes an active gamma adjustment. Used when the night light is disabled or
# the supervisor exits. A missing gammastep is not fatal here.
reset_gamma() {
    mkdir -p "$(dirname "$GAMMASTEP_LOG")" 2>/dev/null || true
    timeout 5 gammastep -m "$GAMMASTEP_METHOD" -x >>"$GAMMASTEP_LOG" 2>&1 || true
}

# Applies one constant color temperature and exits. gammastep -P clears the
# previous ramp before the new temperature is applied.
apply_manual() {
    mkdir -p "$(dirname "$GAMMASTEP_LOG")" 2>/dev/null || true

    if timeout 10 gammastep -m "$GAMMASTEP_METHOD" -P -O "$NIGHT_TEMP" \
        >>"$GAMMASTEP_LOG" 2>&1; then
        log INFO "Night light manual mode applied (${NIGHT_TEMP}K)"
        return 0
    fi

    log ERROR "gammastep could not apply the manual temperature (${NIGHT_TEMP}K)"
    return 1
}

# Starts gammastep in scheduled mode. A short startup check catches a broken
# config instead of leaving a dead child behind.
start_schedule() {
    if ! write_generated_config; then
        return 1
    fi

    mkdir -p "$(dirname "$GAMMASTEP_LOG")" 2>/dev/null || true

    gammastep -m "$GAMMASTEP_METHOD" -c "$GENERATED_CONFIG" \
        >>"$GAMMASTEP_LOG" 2>&1 &
    SCHEDULE_PID=$!

    sleep 1
    if ! schedule_running; then
        log ERROR "gammastep exited during startup; check $GAMMASTEP_LOG"
        SCHEDULE_PID=""
        return 1
    fi

    log INFO "Night light schedule started (night=${NIGHT_TEMP}K day=${DAY_TEMP}K dusk=$DUSK dawn=$DAWN)"
    return 0
}

# Stops everything this script started and clears the gamma ramp.
stop_all() {
    stop_schedule
    if [ "${APPLIED:-0}" -eq 1 ]; then
        reset_gamma
    fi
    APPLIED=0
}

# Reconciles the running gammastep process with the current settings.
refresh() {
    local sig

    read_settings
    sig=$(settings_signature)

    if [ "$ENABLED" != "true" ]; then
        if [ "${APPLIED:-0}" -eq 1 ] || [ -n "$LAST_SIGNATURE" ]; then
            stop_all
            log INFO "Night light disabled"
        fi
        LAST_SIGNATURE=""
        return 0
    fi

    if [ "$MODE" = "manual" ]; then
        stop_schedule
        if [ "$sig" != "$LAST_SIGNATURE" ]; then
            if apply_manual; then
                APPLIED=1
            else
                reset_gamma
                APPLIED=0
            fi
            LAST_SIGNATURE=$sig
        fi
        return 0
    fi

    if [ "$sig" != "$LAST_SIGNATURE" ] || ! schedule_running; then
        stop_schedule
        if start_schedule; then
            APPLIED=1
        else
            reset_gamma
            APPLIED=0
        fi
        LAST_SIGNATURE=$sig
    fi
}

cleanup() {
    stop_all
    # single_instance installed its own EXIT cleanup; run it after ours.
    _si_cleanup
}

cmd_run() {
    single_instance kayra-night-light

    APPLIED=0
    SCHEDULE_PID=""
    LAST_SIGNATURE=""

    trap cleanup EXIT
    trap 'exit 143' TERM INT HUP

    if ! command -v gammastep >/dev/null 2>&1; then
        log ERROR "gammastep is not installed"
        notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_GAMMASTEP_MISSING]}"
        exit 1
    fi

    mkdir -p "$(dirname "$GAMMASTEP_LOG")" 2>/dev/null || true
    : >"$GAMMASTEP_LOG" 2>/dev/null || true

    read_settings
    log INFO "Night light supervisor started (enabled=$ENABLED mode=$MODE)"

    while :; do
        refresh
        conf_wait_change 5 || true
    done
}

# Fuzzel width calculation used by the menus (icon counted as 3 characters).
menu_width() {
    printf '%s\n' "$@" |
        awk '{ n = length($0) - 1 + 3; if (n > m) m = n } END { print m+0 }'
}

# Shows a short fixed menu. Prints the selected value; returns 1 when cancelled.
choose_value() {  # choose_value <prompt> <current> <value>...
    local prompt=$1 current=$2
    shift 2

    local -a lines=() values=()
    local -A seen=()
    local value max_width prompt_width selected
    local -a fuzzel_args=()

    for value in "$current" "$@"; do
        [ -n "$value" ] || continue
        [ -n "${seen[$value]:-}" ] && continue
        seen[$value]=1

        if [ "$value" = "$current" ]; then
            lines+=("$ICON_CHECK $value")
        else
            lines+=("$value")
        fi
        values+=("$value")
    done

    max_width=$(menu_width "${lines[@]}")
    prompt_width=$(( ${#prompt} + 1 ))
    (( prompt_width > max_width )) && max_width=$prompt_width

    fuzzel_args=(--dmenu --anchor=top-right --log-no-syslog --width="$max_width")
    if (( ${#values[@]} <= 16 )); then
        fuzzel_args+=(--minimal-lines --hide-prompt)
    else
        fuzzel_args+=(--prompt="$prompt: ")
    fi

    pkill -x fuzzel 2>/dev/null || true

    selected=$(printf '%s\n' "${lines[@]}" | fuzzel "${fuzzel_args[@]}") || return 1
    [ -n "$selected" ] || return 1

    selected="${selected#"$ICON_CHECK "}"
    printf '%s\n' "$selected"
}

# Shows the two translated mode labels and prints manual or schedule.
choose_mode() {
    local -a lines=()
    local max_width selected

    if [ "$MODE" = "manual" ]; then
        lines=("$ICON_CHECK ${MSG[MODE_MANUAL]}" "${MSG[MODE_SCHEDULE]}")
    else
        lines=("${MSG[MODE_MANUAL]}" "$ICON_CHECK ${MSG[MODE_SCHEDULE]}")
    fi

    max_width=$(menu_width "${lines[@]}")
    pkill -x fuzzel 2>/dev/null || true

    selected=$(printf '%s\n' "${lines[@]}" |
        fuzzel --dmenu --anchor=top-right --log-no-syslog --minimal-lines \
            --width="$max_width" --hide-prompt) || return 1

    [ -n "$selected" ] || return 1
    selected="${selected#"$ICON_CHECK "}"

    case "$selected" in
        "${MSG[MODE_MANUAL]}")   printf 'manual\n' ;;
        "${MSG[MODE_SCHEDULE]}") printf 'schedule\n' ;;
        *) return 1 ;;
    esac
}

# Saves one setting and reports the result. The settings file must already
# exist; the menu does not create a new settings file from scratch.
save_setting() {  # save_setting <key> <label> <value> <display-value>
    local key=$1 label=$2 value=$3 display=$4

    if [ ! -f "$CONFIG_FILE" ]; then
        notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_NO_SETTINGS]}"
        log ERROR "User settings file is missing: $CONFIG_FILE"
        return 1
    fi

    if ! conf_set "$key" "$value"; then
        notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_FAILED]}"
        log ERROR "Could not write $key to $CONFIG_FILE"
        return 1
    fi

    notify_ok "${MSG[NOTIFY_TITLE]}" \
        "$(i18n_template "${MSG[MSG_SAVED]}" LABEL="$label" VALUE="$display")"
    log INFO "$key set to $value"
    return 0
}

reset_settings() {
    if [ ! -f "$CONFIG_FILE" ]; then
        notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_NO_SETTINGS]}"
        log ERROR "User settings file is missing: $CONFIG_FILE"
        return 1
    fi

    conf_set night_light_enabled "$DEFAULT_ENABLED"
    conf_set night_light_mode "$DEFAULT_MODE"
    conf_set night_light_temperature "$DEFAULT_NIGHT_TEMP"
    conf_set night_light_day_temperature "$DEFAULT_DAY_TEMP"
    conf_set night_light_dusk "$DEFAULT_DUSK"
    conf_set night_light_dawn "$DEFAULT_DAWN"

    notify_ok "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_RESET]}"
    log INFO "Night light settings reset to defaults"
}

# Builds the main menu lines and their setting ids in parallel arrays.
build_menu() {
    local id

    MENU_LINES=()
    MENU_IDS=()

    for id in ENABLED MODE NIGHT_TEMP DAY_TEMP DUSK DAWN RESET; do
        case "$id" in
            ENABLED)
                if [ "$ENABLED" = "true" ]; then
                    MENU_LINES+=("$ICON_ENABLED $(i18n_template "${MSG[ITEM_ENABLED]}" STATE="$(state_label)")")
                else
                    MENU_LINES+=("$ICON_DISABLED $(i18n_template "${MSG[ITEM_ENABLED]}" STATE="$(state_label)")")
                fi
                ;;
            MODE)
                MENU_LINES+=("$ICON_MODE $(i18n_template "${MSG[ITEM_MODE]}" MODE="$(mode_label)")")
                ;;
            NIGHT_TEMP)
                MENU_LINES+=("$ICON_TEMP $(i18n_template "${MSG[ITEM_NIGHT_TEMP]}" VALUE="${NIGHT_TEMP}K")")
                ;;
            DAY_TEMP)
                MENU_LINES+=("$ICON_DAY $(i18n_template "${MSG[ITEM_DAY_TEMP]}" VALUE="${DAY_TEMP}K")")
                ;;
            DUSK)
                MENU_LINES+=("$ICON_TIME $(i18n_template "${MSG[ITEM_DUSK]}" VALUE="$DUSK")")
                ;;
            DAWN)
                MENU_LINES+=("$ICON_TIME $(i18n_template "${MSG[ITEM_DAWN]}" VALUE="$DAWN")")
                ;;
            RESET)
                MENU_LINES+=("$ICON_RESET ${MSG[ITEM_RESET]}")
                ;;
        esac
        MENU_IDS+=("$id")
    done
}

cmd_menu() {
    if [ ! -f "$CONFIG_FILE" ]; then
        notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_NO_SETTINGS]}"
        log ERROR "User settings file is missing: $CONFIG_FILE"
        exit 1
    fi

    local -a TIMES=()
    mapfile -t TIMES < <(awk 'BEGIN {
        for (h = 0; h < 24; h++)
            for (m = 0; m < 60; m += 30)
                printf "%02d:%02d\n", h, m
    }')

    local -a TEMPS=(2000 2500 3000 3500 4000 4500 5000 5500 6500)
    local -a DAY_TEMPS=(5000 5500 6000 6500 7000 7500 8000)

    local -a MENU_LINES=() MENU_IDS=()
    local MAX_WIDTH SELECTED SELECTED_INDEX SELECTED_ID value display new_value

    while :; do
        read_settings
        build_menu

        MAX_WIDTH=$(menu_width "${MENU_LINES[@]}")

        pkill -x fuzzel 2>/dev/null || true

        SELECTED=$(printf '%s\n' "${MENU_LINES[@]}" |
            fuzzel --dmenu --anchor=top-right --log-no-syslog \
                --minimal-lines --width="$MAX_WIDTH" --hide-prompt "$@") || break

        [ -n "$SELECTED" ] || break

        SELECTED_INDEX=-1
        for i in "${!MENU_LINES[@]}"; do
            if [ "${MENU_LINES[$i]}" = "$SELECTED" ]; then
                SELECTED_INDEX=$i
                break
            fi
        done
        (( SELECTED_INDEX < 0 )) && break
        SELECTED_ID="${MENU_IDS[$SELECTED_INDEX]}"

        case "$SELECTED_ID" in
            ENABLED)
                if [ "$ENABLED" = "true" ]; then
                    new_value="false"
                else
                    new_value="true"
                fi
                save_setting night_light_enabled "${MSG[NAME_ENABLED]}" \
                    "$new_value" "$(state_label "$new_value")" || exit 1
                ;;
            MODE)
                value=$(choose_mode) || break
                [ -n "$value" ] || break
                if [ "$value" = "manual" ]; then
                    display="${MSG[MODE_MANUAL]}"
                else
                    display="${MSG[MODE_SCHEDULE]}"
                fi
                save_setting night_light_mode "${MSG[NAME_MODE]}" "$value" "$display" || exit 1
                ;;
            NIGHT_TEMP)
                value=$(choose_value "${MSG[PROMPT_NIGHT_TEMP]}" "$NIGHT_TEMP" "${TEMPS[@]}") || break
                [ -n "$value" ] || break
                save_setting night_light_temperature "${MSG[NAME_NIGHT_TEMP]}" \
                    "$value" "${value}K" || exit 1
                ;;
            DAY_TEMP)
                value=$(choose_value "${MSG[PROMPT_DAY_TEMP]}" "$DAY_TEMP" "${DAY_TEMPS[@]}") || break
                [ -n "$value" ] || break
                save_setting night_light_day_temperature "${MSG[NAME_DAY_TEMP]}" \
                    "$value" "${value}K" || exit 1
                ;;
            DUSK)
                value=$(choose_value "${MSG[PROMPT_DUSK]}" "$DUSK" "${TIMES[@]}") || break
                [ -n "$value" ] || break
                save_setting night_light_dusk "${MSG[NAME_DUSK]}" "$value" "$value" || exit 1
                ;;
            DAWN)
                value=$(choose_value "${MSG[PROMPT_DAWN]}" "$DAWN" "${TIMES[@]}") || break
                [ -n "$value" ] || break
                save_setting night_light_dawn "${MSG[NAME_DAWN]}" "$value" "$value" || exit 1
                ;;
            RESET)
                reset_settings || exit 1
                ;;
        esac
    done
}

cmd_toggle() {
    local new_value display

    read_settings

    if [ "$ENABLED" = "true" ]; then
        new_value="false"
    else
        new_value="true"
    fi
    display=$(state_label "$new_value")

    save_setting night_light_enabled "${MSG[NAME_ENABLED]}" "$new_value" "$display" || exit 1
}

usage() {
    printf 'Usage: %s {run|menu|toggle}\n' "$(basename "$0")" >&2
}

case "${1:-run}" in
    run)
        cmd_run
        ;;
    menu)
        shift
        cmd_menu "$@"
        ;;
    toggle)
        cmd_toggle
        ;;
    help|-h|--help)
        usage
        exit 0
        ;;
    *)
        usage
        exit 2
        ;;
esac
