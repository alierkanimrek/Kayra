#!/usr/bin/env bash
#
# kayra-lock-suspend-settings.sh - Lock and suspend settings for Kayra OS.
#
# Opens a fuzzel menu with the user and system power settings:
#   user   lock timeout, screen-off timeout
#   system automatic suspend (battery/AC), battery warning thresholds
#   status current automatic suspend state from kayra-power-monitor
#
# The menu is shown again after each change. Esc in the main menu or in a
# value submenu closes the script.
#
# User values are written to ~/.config/kayra/settings.conf. System values are
# written through the admin-only kayra-power-services job socket, which stores
# them in /etc/kayra/kayra.conf (the administrator override of the shipped
# defaults in /etc/default/kayra.conf). Regular users see the system values but
# cannot change them.
#
# The menu is opened from kayra-system-menu.sh. It is not part of
# kayra-power-menu.sh: manual power actions and automatic idle management stay
# separate.
#
# Usage: kayra-lock-suspend-settings.sh [fuzzel parameters...]
#
# Used commands: fuzzel, pkill, jq, awk, printf, sed, grep, date, loginctl
# Used libraries: admin.sh, i18n.sh, klog.sh, notify.sh, settings-conf.sh,
#                 power-client.sh
#

set -uo pipefail
export LC_ALL=C.UTF-8

source /usr/local/lib/kayra/admin.sh
source /usr/local/lib/kayra/i18n.sh
declare -n MSG=i18n_LOCK_SUSPEND
source /usr/local/lib/kayra/klog.sh
source /usr/local/lib/kayra/notify.sh
source /usr/local/lib/kayra/settings-conf.sh
source /usr/local/lib/kayra/power-client.sh

STATE_FILE=${STATE_FILE:-/run/kayra-power-monitor/state.json}

ICON_LOCK=$(printf '%b' '\U0000E897')
ICON_DISPLAY=$(printf '%b' '\U0000E30C')
ICON_SUSPEND=$(printf '%b' '\U0000F159')
ICON_AC=$(printf '%b' '\U0000F8C7')
ICON_BATTERY=$(printf '%b' '\U0000E19C')
ICON_STATUS=$(printf '%b' '\U0000E8B8')
ICON_RESET=$(printf '%b' '\U0000E042')
ICON_CHECK=$(printf '%b' '\U0000E5CA')

normalize_int() {  # normalize_int <value> <default> <min> <max>
    local value=${1:-} default=$2 min=$3 max=$4

    [[ $value =~ ^[0-9]+$ ]] || value=$default
    value=$((10#$value))
    (( value < min )) && value=$min
    (( value > max )) && value=$max
    printf '%s\n' "$value"
}

read_user_settings() {
    local value

    value=$(conf_get idle_lock_minutes 2>/dev/null) || value=
    LOCK_MIN=$(normalize_int "$value" 5 1 120)

    value=$(conf_get idle_display_minutes 2>/dev/null) || value=
    DISPLAY_MIN=$(normalize_int "$value" 10 0 120)
    if (( DISPLAY_MIN > 0 && DISPLAY_MIN < LOCK_MIN )); then
        DISPLAY_MIN=$LOCK_MIN
    fi
}

read_system_settings() {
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

read_monitor_state() {
    local state reason threshold

    MONITOR_STATE="unknown"
    MONITOR_REASON="none"
    MONITOR_THRESHOLD=0

    [ -r "$STATE_FILE" ] || return 0
    state=$(jq -r '.state // empty' "$STATE_FILE" 2>/dev/null) || state=
    reason=$(jq -r '.reason // "none"' "$STATE_FILE" 2>/dev/null) || reason=none
    threshold=$(jq -r '.threshold_minutes // 0' "$STATE_FILE" 2>/dev/null) || threshold=0

    [[ -n $state ]] && MONITOR_STATE=$state
    [[ -n $reason ]] && MONITOR_REASON=$reason
    [[ $threshold =~ ^[0-9]+$ ]] || threshold=0
    MONITOR_THRESHOLD=$threshold
}

format_minutes() {  # format_minutes <value>
    local value=$1

    if (( value == 0 )); then
        printf '%s\n' "${MSG[VALUE_NEVER]}"
    else
        i18n_template "${MSG[VALUE_MINUTES]}" MINUTES="$value"
    fi
}

format_percent() {
    i18n_template "${MSG[VALUE_PERCENT]}" PERCENT="$1"
}

state_label() {
    if (( SUSPEND_BATTERY_MIN == 0 && SUSPEND_AC_MIN == 0 )); then
        printf '%s\n' "${MSG[STATE_DISABLED]}"
        return 0
    fi

    case "$MONITOR_STATE" in
        deferred) printf '%s\n' "${MSG[STATE_DEFERRED]}" ;;
        disabled) printf '%s\n' "${MSG[STATE_DISABLED]}" ;;
        active|idle|suspended) printf '%s\n' "${MSG[STATE_ACTIVE]}" ;;
        failed) printf '%s\n' "${MSG[STATE_FAILED]}" ;;
        *) printf '%s\n' "${MSG[STATE_UNKNOWN]}" ;;
    esac
}

reason_label() {
    case "$1" in
        package) printf '%s\n' "${MSG[REASON_PACKAGE]}" ;;
        critical) printf '%s\n' "${MSG[REASON_CRITICAL]}" ;;
        idle) printf '%s\n' "${MSG[REASON_IDLE]}" ;;
        suspend) printf '%s\n' "${MSG[REASON_SUSPEND]}" ;;
        *) printf '%s\n' "${MSG[REASON_NONE]}" ;;
    esac
}

declare -a ORDER=(
    LOCK
    DISPLAY
    SUSPEND_BATTERY
    SUSPEND_AC
    BATTERY_LOW
    BATTERY_CRITICAL
    STATUS
    RESET_USER
)
if is_kayra_admin; then
    ORDER+=(RESET_SYSTEM)
fi

declare -A ICONS=(
    [LOCK]="$ICON_LOCK"
    [DISPLAY]="$ICON_DISPLAY"
    [SUSPEND_BATTERY]="$ICON_SUSPEND"
    [SUSPEND_AC]="$ICON_AC"
    [BATTERY_LOW]="$ICON_BATTERY"
    [BATTERY_CRITICAL]="$ICON_BATTERY"
    [STATUS]="$ICON_STATUS"
    [RESET_USER]="$ICON_RESET"
    [RESET_SYSTEM]="$ICON_RESET"
)

label_for() {  # label_for <id>
    case "$1" in
        LOCK)
            i18n_template "${MSG[ITEM_LOCK]}" VALUE="$(format_minutes "$LOCK_MIN")"
            ;;
        DISPLAY)
            i18n_template "${MSG[ITEM_DISPLAY]}" VALUE="$(format_minutes "$DISPLAY_MIN")"
            ;;
        SUSPEND_BATTERY)
            i18n_template "${MSG[ITEM_SUSPEND_BATTERY]}" VALUE="$(format_minutes "$SUSPEND_BATTERY_MIN")"
            ;;
        SUSPEND_AC)
            i18n_template "${MSG[ITEM_SUSPEND_AC]}" VALUE="$(format_minutes "$SUSPEND_AC_MIN")"
            ;;
        BATTERY_LOW)
            i18n_template "${MSG[ITEM_BATTERY_LOW]}" VALUE="$(format_percent "$LOW_PERCENT")"
            ;;
        BATTERY_CRITICAL)
            i18n_template "${MSG[ITEM_BATTERY_CRITICAL]}" VALUE="$(format_percent "$CRITICAL_PERCENT")"
            ;;
        STATUS)
            i18n_template "${MSG[ITEM_STATUS]}" STATE="$(state_label)"
            ;;
        RESET_USER)
            printf '%s\n' "${MSG[ITEM_RESET_USER]}"
            ;;
        RESET_SYSTEM)
            printf '%s\n' "${MSG[ITEM_RESET_SYSTEM]}"
            ;;
    esac
}

build_menu() {
    local id

    MENU_LINES=()
    MENU_IDS=()

    for id in "${ORDER[@]}"; do
        MENU_LINES+=("${ICONS[$id]} $(label_for "$id")")
        MENU_IDS+=("$id")
    done
}

choose_value() {  # choose_value <prompt> <current> <value...>
    local prompt=$1 current=$2 value
    shift 2

    local -a lines=() values=()
    local -a all=( "$current" )

    for value in "$@"; do
        [ "$value" = "$current" ] && continue
        all+=("$value")
    done

    for value in "${all[@]}"; do
        [[ -n $value ]] || continue
        if [ "$value" = "$current" ]; then
            lines+=("$ICON_CHECK $value")
        else
            lines+=("$value")
        fi
        values+=("$value")
    done

    local max_width
    max_width=$(printf '%s\n' "${lines[@]}" |
        awk '{ n = length($0) - 1 + 3; if (n > m) m = n } END { print m+0 }')
    local prompt_width=$(( ${#prompt} + 1 ))
    (( prompt_width > max_width )) && max_width=$prompt_width

    pkill -x fuzzel 2>/dev/null || true

    local selected
    selected=$(printf '%s\n' "${lines[@]}" |
        fuzzel --dmenu --anchor=top-right --log-no-syslog --minimal-lines \
            --width="$max_width" --hide-prompt) || return 1

    [ -z "$selected" ] && return 1
    selected="${selected#"$ICON_CHECK "}"
    printf '%s\n' "$selected"
}

save_user() {  # save_user <key> <name-key> <value> <value-key>
    local key=$1 name_key=$2 value=$3 value_key=$4 label display

    if [[ ! -f $CONFIG_FILE ]]; then
        notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_NO_SETTINGS]}"
        log ERROR "User settings file is missing: $CONFIG_FILE"
        return 1
    fi

    if ! conf_set "$key" "$value"; then
        notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_FAILED]}"
        log ERROR "Could not write $key to $CONFIG_FILE"
        return 1
    fi

    label="${MSG[$name_key]}"
    case "$value_key" in
        percent) display=$(format_percent "$value") ;;
        *)       display=$(format_minutes "$value") ;;
    esac

    notify_ok "${MSG[NOTIFY_TITLE]}" \
        "$(i18n_template "${MSG[MSG_SAVED]}" LABEL="$label" VALUE="$display")"
    log INFO "$key set to $value"
    return 0
}

save_system() {
    local parm

    if ! is_kayra_admin; then
        notify_warn "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_NOT_ADMIN]}"
        log WARN "System power setting change denied: not a kayra-admin member"
        return 1
    fi

    parm=$(jq -cn \
        --arg b "$SUSPEND_BATTERY_MIN" \
        --arg a "$SUSPEND_AC_MIN" \
        --arg l "$LOW_PERCENT" \
        --arg c "$CRITICAL_PERCENT" \
        '{auto_suspend_battery_minutes: $b,
          auto_suspend_ac_minutes: $a,
          battery_low_percent: $l,
          battery_critical_percent: $c}') || {
        notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_FAILED]}"
        return 1
    }

    if ! power_call policy-set "$parm"; then
        notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_SERVICE_DOWN]}"
        log ERROR "kayra-power-services is not reachable"
        return 1
    fi

    if power_result_ok; then
        notify_ok "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_SYSTEM_SAVED]}"
        log INFO "System power policy updated"
        return 0
    fi

    notify_error "${MSG[NOTIFY_TITLE]}" \
        "${MSG[MSG_FAILED]}: $(power_result_msg)"
    log ERROR "System power policy update failed: $(power_result_msg)"
    return 1
}

reset_system() {
    if ! is_kayra_admin; then
        notify_warn "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_NOT_ADMIN]}"
        log WARN "System power setting reset denied: not a kayra-admin member"
        return 1
    fi

    if ! power_call policy-reset; then
        notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_SERVICE_DOWN]}"
        log ERROR "kayra-power-services is not reachable"
        return 1
    fi

    if power_result_ok; then
        notify_ok "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_RESET_SYSTEM]}"
        log INFO "System power policy reset to defaults"
        return 0
    fi

    notify_error "${MSG[NOTIFY_TITLE]}" \
        "${MSG[MSG_FAILED]}: $(power_result_msg)"
    log ERROR "System power policy reset failed: $(power_result_msg)"
    return 1
}

while :; do
    read_user_settings
    read_system_settings
    read_monitor_state
    build_menu

    MAX_WIDTH=$(printf '%s\n' "${MENU_LINES[@]}" |
        awk '{ n = length($0) - 1 + 3; if (n > m) m = n } END { print m+0 }')

    pkill -x fuzzel 2>/dev/null || true

    SELECTED=$(printf '%s\n' "${MENU_LINES[@]}" |
        fuzzel --dmenu --anchor=top-right --log-no-syslog --minimal-lines \
            --width="$MAX_WIDTH" --hide-prompt "$@") || break

    [ -z "$SELECTED" ] && break

    SELECTED_INDEX=-1
    for i in "${!MENU_LINES[@]}"; do
        if [ "${MENU_LINES[$i]}" = "$SELECTED" ]; then
            SELECTED_INDEX=$i
            break
        fi
    done

    (( SELECTED_INDEX < 0 )) && break
    SELECTED_ID="${MENU_IDS[$SELECTED_INDEX]}"
    [ -n "$SELECTED_ID" ] || break

    case "$SELECTED_ID" in
        LOCK)
            value=$(choose_value "${MSG[PROMPT_LOCK]}" "$LOCK_MIN" \
                1 2 5 10 15 20 30 45 60 90 120) || break
            [[ -z $value ]] && break
            if (( DISPLAY_MIN > 0 && value > DISPLAY_MIN )); then
                notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_INVALID_ORDER]}"
                continue
            fi
            save_user idle_lock_minutes NAME_LOCK "$value" minutes || exit 1
            ;;
        DISPLAY)
            value=$(choose_value "${MSG[PROMPT_DISPLAY]}" "$DISPLAY_MIN" \
                0 1 2 5 10 15 20 30 45 60 90 120) || break
            [[ -z $value ]] && break
            if (( value > 0 && value < LOCK_MIN )); then
                notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_INVALID_ORDER]}"
                continue
            fi
            save_user idle_display_minutes NAME_DISPLAY "$value" minutes || exit 1
            ;;
        SUSPEND_BATTERY|SUSPEND_AC|BATTERY_LOW|BATTERY_CRITICAL)
            if ! is_kayra_admin; then
                notify_warn "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_NOT_ADMIN]}"
                continue
            fi

            case "$SELECTED_ID" in
                SUSPEND_BATTERY)
                    value=$(choose_value "${MSG[PROMPT_SUSPEND_BATTERY]}" "$SUSPEND_BATTERY_MIN" \
                        0 5 10 15 20 30 45 60 90 120 180 240) || break
                    [[ -z $value ]] && break
                    [[ $value == "$SUSPEND_BATTERY_MIN" ]] && continue
                    SUSPEND_BATTERY_MIN=$value
                    ;;
                SUSPEND_AC)
                    value=$(choose_value "${MSG[PROMPT_SUSPEND_AC]}" "$SUSPEND_AC_MIN" \
                        0 5 10 15 20 30 45 60 90 120 180 240) || break
                    [[ -z $value ]] && break
                    [[ $value == "$SUSPEND_AC_MIN" ]] && continue
                    SUSPEND_AC_MIN=$value
                    ;;
                BATTERY_LOW)
                    value=$(choose_value "${MSG[PROMPT_BATTERY_LOW]}" "$LOW_PERCENT" \
                        5 10 15 20 25 30 40 50) || break
                    [[ -z $value ]] && break
                    [[ $value == "$LOW_PERCENT" ]] && continue
                    if (( value <= CRITICAL_PERCENT )); then
                        notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_INVALID_CRITICAL]}"
                        continue
                    fi
                    LOW_PERCENT=$value
                    ;;
                BATTERY_CRITICAL)
                    value=$(choose_value "${MSG[PROMPT_BATTERY_CRITICAL]}" "$CRITICAL_PERCENT" \
                        5 10 15 20 25 30) || break
                    [[ -z $value ]] && break
                    [[ $value == "$CRITICAL_PERCENT" ]] && continue
                    if (( value >= LOW_PERCENT )); then
                        notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_INVALID_CRITICAL]}"
                        continue
                    fi
                    CRITICAL_PERCENT=$value
                    ;;
            esac
            save_system || exit 1
            ;;
        STATUS)
            detail=$(i18n_template "${MSG[MSG_STATUS_DETAIL]}" \
                STATE="$(state_label)" \
                THRESHOLD="$(format_minutes "$MONITOR_THRESHOLD")" \
                REASON="$(reason_label "$MONITOR_REASON")")
            notify_info "${MSG[NOTIFY_TITLE]}" "$detail"
            ;;
        RESET_USER)
            if [[ ! -f $CONFIG_FILE ]]; then
                notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_NO_SETTINGS]}"
                exit 1
            fi
            conf_set idle_lock_minutes 5
            conf_set idle_display_minutes 10
            notify_ok "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_RESET_USER]}"
            log INFO "User lock and screen settings reset"
            ;;
        RESET_SYSTEM)
            reset_system || exit 1
            ;;
    esac
done

exit 0
