#!/usr/bin/env bash
#
# kayra-action-menu.sh - Trigger and manage pending Kayra actions.
#
# Subcommands:
#   trigger   Run the only pending action, or show the action list.
#   list      Always show the pending action list.
#   control   Toggle automatic/manual tracking, manage actions, show/clear.
#   manage    List configured actions, edit enabled state/mode and timeout.
#
# The action list is the live list maintained by the action manager. Entries
# are grouped by request_id and shown newest request first. The list never
# shows the clipboard value or a remaining timeout.
#
# Usage:
#   kayra-action-menu.sh trigger   (Waybar left click, Mod4+Ctrl+v)
#   kayra-action-menu.sh list
#   kayra-action-menu.sh control   (Waybar right click)
#   kayra-action-menu.sh manage    (system menu -> Actions)
#
# Used commands: fuzzel, jq, pkill, swaymsg, date, cat, printf, awk
# Used libraries: action-lib.sh, klog.sh, i18n.sh, notify.sh

set -uo pipefail
export LC_ALL=C.UTF-8

KAYRA_LIB_DIR=${KAYRA_LIB_DIR:-/usr/local/lib/kayra}
# shellcheck source=/dev/null
. "$KAYRA_LIB_DIR/action-lib.sh"
export KAYRA_LIB_DIR ACTION_STATE_DIR ACTION_DB ACTION_SYSTEM_SETTINGS ACTION_USER_DB ACTION_OVERRIDES ACTION_USER_SETTINGS ACTION_SOCKET ACTION_SCRIPT_DIR ACTION_USER_SCRIPT_DIR
# shellcheck source=/dev/null
. "$KAYRA_LIB_DIR/klog.sh"
# shellcheck source=/dev/null
. "$KAYRA_LIB_DIR/i18n.sh"
# shellcheck source=/dev/null
. "$KAYRA_LIB_DIR/notify.sh"

declare -n MSG=i18n_ACTIONS

ICON_SHOW=$(printf '%b' '\U000F040A')     # md-play_circle
ICON_CLEAR=$(printf '%b' '\U000F01B4')    # md-delete
ICON_TRUE=$(printf '%b' '\U000F043E')     # radio_button_checked
ICON_FALSE=$(printf '%b' '\U000F043D')    # radio_button_unchecked
ICON_TIMEOUT=$(printf '%b' '\U000F0150')  # md-clock
ICON_BACK=$(printf '%b' '\U000F004D')     # md-arrow_left
ICON_TRACKING=$(printf '%b' '\U000F0493') # md-cog
ICON_AUTO=$(printf '%b' '\U000F06A9')     # md-robot
ICON_MANUAL=$(printf '%b' '\U000F0741')   # md-gesture_tap

action_state_init || {
    notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[NO_ACTIONS]}"
    exit 1
}

# Print the current list, pruning expired entries first.
current_list() {
    local list
    if ! action_state_lock; then
        return 1
    fi
    action_state_prune_locked || true
    list=$(action_state_read_list)
    action_state_unlock
    printf '%s\n' "$list"
}

list_count() {
    jq -r '.entries | length' <<<"$1" 2>/dev/null || printf '0\n'
}

# Execute one entry and remove it from the list. The value is read while the
# list lock is held so another trigger cannot consume the same entry.
run_entry() {
    local id=$1 list entry script source origin value_file value path now expires
    action_state_lock || {
        notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[ACTION_FAILED]}"
        return 1
    }

    list=$(action_state_read_list)
    entry=$(jq -c --arg id "$id" '[.entries[] | select(.id == $id)] | .[0] // empty' <<<"$list")
    if [ -z "$entry" ]; then
        action_state_unlock
        notify_warn "${MSG[NOTIFY_TITLE]}" "${MSG[ACTION_EXPIRED]}"
        return 1
    fi

    expires=$(jq -r '.expires // 0' <<<"$entry")
    now=$(date +%s)
    if [ "$expires" -ne 0 ] 2>/dev/null && [ "$expires" -le "$now" ]; then
        action_list_remove_entry_locked "$id" || true
        action_state_unlock
        notify_warn "${MSG[NOTIFY_TITLE]}" "${MSG[ACTION_EXPIRED]}"
        return 1
    fi

    script=$(jq -r '.script // empty' <<<"$entry")
    scope=$(jq -r '.scope // "system"' <<<"$entry")
    source=$(jq -r '.sources[0] // "unknown"' <<<"$entry")
    origin=$(jq -r '.origin // "manual"' <<<"$entry")
    value_file=$(jq -r '.value_file // empty' <<<"$entry")

    path=$(action_script_path "$script" "$scope") || {
        action_state_unlock
        notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[ACTION_FAILED]}"
        return 1
    }

    if ! action_value_path_valid "$value_file"; then
        action_list_remove_entry_locked "$id" || true
        action_state_unlock
        notify_warn "${MSG[NOTIFY_TITLE]}" "${MSG[ACTION_EXPIRED]}"
        return 1
    fi

    value=$(cat -- "$value_file") || {
        action_list_remove_entry_locked "$id" || true
        action_state_unlock
        notify_warn "${MSG[NOTIFY_TITLE]}" "${MSG[ACTION_EXPIRED]}"
        return 1
    }

    if ! action_list_remove_entry_locked "$id"; then
        action_state_unlock
        notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[ACTION_FAILED]}"
        return 1
    fi
    action_state_unlock

    (
        printf '%s' "$value" |
            ACTION_SOURCE="$source" CLIP_ACTION_TRIGGER=manual \
            ACTION_QUEUED_FROM="$origin" bash "$path" action
    ) </dev/null >/dev/null 2>&1 &

    log INFO "Action started: $script" >&2
    return 0
}

show_list() {
    local list count idx max_width glyph
    local -a ids=() lines=()

    list=$(current_list) || {
        notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[ACTION_FAILED]}"
        exit 1
    }
    count=$(list_count "$list")
    if [ "$count" -eq 0 ]; then
        notify_info "${MSG[NOTIFY_TITLE]}" "${MSG[NO_ACTIONS]}"
        exit 0
    fi

    while IFS=$'\t' read -r id icon label; do
        [ -n "$id" ] || continue
        glyph=$(action_icon_glyph "$icon") || glyph=$(action_icon_glyph F040A)
        [ -n "$label" ] || label=$id
        ids+=("$id")
        lines+=("$glyph $label")
    done < <(jq -r '
        .entries | sort_by([-.created, .request_id, .order])[]
        | [.id, (.icon // "F040A"), (.label // "")] | @tsv
    ' <<<"$list")

    if [ "${#lines[@]}" -eq 0 ]; then
        notify_info "${MSG[NOTIFY_TITLE]}" "${MSG[NO_ACTIONS]}"
        exit 0
    fi

    max_width=$(printf '%s\n' "${lines[@]}" |
        awk '{ n = length($0) + 2; if (n > m) m = n } END { print m + 0 }')

    pkill -x fuzzel 2>/dev/null || true
    [[ ${KAYRA_MOVE_POINTER:-0} == 1 ]] &&
        swaymsg seat - cursor move 0 50 >/dev/null 2>&1 || true

    idx=$(printf '%s\n' "${lines[@]}" |
        fuzzel --dmenu --anchor=top-right --log-no-syslog --index \
            --width="$max_width" --prompt="${MSG[PROMPT_LIST]}")
    unset KAYRA_MOVE_POINTER
    [[ $idx =~ ^[0-9]+$ ]] || exit 0
    idx=$((10#$idx))
    [ "$idx" -lt "${#ids[@]}" ] || exit 0
    run_entry "${ids[$idx]}"
}

clear_list() {
    if ! action_state_lock; then
        notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[CLEAR_FAILED]}"
        return 1
    fi
    action_list_clear_locked || {
        action_state_unlock
        notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[CLEAR_FAILED]}"
        return 1
    }
    action_state_unlock
    action_waybar_signal
    notify_ok "${MSG[NOTIFY_TITLE]}" "${MSG[CLEARED]}"
}

control_menu() {
    local list count auto_on manual_on auto_icon manual_icon global_timeout tlabel idx key
    local -a lines=() keys=()

    list=$(current_list) || list='{"version":1,"entries":[]}'
    count=$(list_count "$list")
    auto_on=$(action_setting_bool actions_auto_enabled false)
    manual_on=$(action_setting_bool actions_manual_enabled true)
    global_timeout=$(action_setting_value actions_timeout_seconds 300)
    [[ $global_timeout =~ ^[0-9]+$ ]] || global_timeout=300
    tlabel=$(format_timeout "$global_timeout")

    if [ "$auto_on" = "true" ]; then auto_icon=$ICON_TRUE; else auto_icon=$ICON_FALSE; fi
    if [ "$manual_on" = "true" ]; then manual_icon=$ICON_TRUE; else manual_icon=$ICON_FALSE; fi

    lines+=("$auto_icon ${MSG[ACTION_AUTO]}")
    keys+=(auto)
    lines+=("$manual_icon ${MSG[ACTION_MANUAL]}")
    keys+=(manual)
    lines+=("$ICON_TIMEOUT $(i18n_template "${MSG[MANAGE_TIMEOUT]}" VALUE="$tlabel")")
    keys+=(timeout)
    lines+=("$ICON_TRACKING ${MSG[MANAGE_ACTIONS]}")
    keys+=(manage)
    if [ "$count" -gt 0 ]; then
        lines+=("$ICON_SHOW ${MSG[ACTION_SHOW]} (${count})")
        keys+=(show)
        lines+=("$ICON_CLEAR ${MSG[ACTION_CLEAR]}")
        keys+=(clear)
    fi

    local max_width
    max_width=$(printf '%s\n' "${lines[@]}" |
        awk '{ n = length($0) + 2; if (n > m) m = n } END { print m + 0 }')

    pkill -x fuzzel 2>/dev/null || true
    [[ ${KAYRA_MOVE_POINTER:-0} == 1 ]] &&
        swaymsg seat - cursor move 0 50 >/dev/null 2>&1 || true

    idx=$(printf '%s\n' "${lines[@]}" |
        fuzzel --dmenu --anchor=top-right --log-no-syslog --index \
            --minimal-lines --hide-prompt --width="$max_width")
    unset KAYRA_MOVE_POINTER
    [[ $idx =~ ^[0-9]+$ ]] || exit 0
    idx=$((10#$idx))
    [ "$idx" -lt "${#keys[@]}" ] || exit 0
    key=${keys[$idx]}

    case "$key" in
        auto)
            if [ "$auto_on" = "true" ]; then
                action_setting_set_bool actions_auto_enabled false
                notify_info "${MSG[NOTIFY_TITLE]}" "${MSG[AUTO_DISABLED]}"
            else
                action_setting_set_bool actions_auto_enabled true
                notify_info "${MSG[NOTIFY_TITLE]}" "${MSG[AUTO_ENABLED]}"
            fi
            action_waybar_signal
            ;;
        manual)
            if [ "$manual_on" = "true" ]; then
                if [ "$count" -gt 0 ]; then
                    local choice body
                    body=$(i18n_template "${MSG[MANUAL_OFF_CONFIRM]}" COUNT="$count")
                    export NOTIFY_ICON='\U000F01B4'
                    choice=$(notify_action "${MSG[MANUAL_OFF_CONFIRM_TITLE]}" \
                        --body "$body" "off=${MSG[CLEAR_ACTION]}" "cancel=${MSG[CANCEL]}") || choice=""
                    [ "$choice" = "off" ] || exit 0
                fi
                if action_state_lock; then
                    action_list_clear_locked || true
                    action_state_unlock
                fi
                action_setting_set_bool actions_manual_enabled false
                action_waybar_signal
                notify_info "${MSG[NOTIFY_TITLE]}" "${MSG[MANUAL_DISABLED]}"
            else
                action_setting_set_bool actions_manual_enabled true
                action_waybar_signal
                notify_info "${MSG[NOTIFY_TITLE]}" "${MSG[MANUAL_ENABLED]}"
            fi
            ;;
        timeout)
            timeout_menu
            ;;
        manage)
            exec "$0" manage
            ;;
        show)
            exec "$0" list
            ;;
        clear)
            local body choice
            body=$(i18n_template "${MSG[CLEAR_CONFIRM]}" COUNT="$count")
            export NOTIFY_ICON='\U000F01B4'
            choice=$(notify_action "${MSG[CLEAR_CONFIRM_TITLE]}" \
                --body "$body" "clear=${MSG[CLEAR_ACTION]}" "cancel=${MSG[CANCEL]}") || choice=""
            [ "$choice" = "clear" ] || exit 0
            clear_list
            ;;
    esac
    exit 0
}

# Format a timeout in seconds for display.
format_timeout() {
    local secs=${1:-0}
    [[ $secs =~ ^[0-9]+$ ]] || secs=0
    local n
    if [ "$secs" -eq 0 ]; then
        printf '%s\n' "${MSG[TIMEOUT_NONE]}"
    elif [ $((secs % 3600)) -eq 0 ]; then
        n=$((secs / 3600))
        if [ "$n" -eq 1 ]; then
            i18n_template "${MSG[TIMEOUT_HOUR]}" COUNT="$n"
        else
            i18n_template "${MSG[TIMEOUT_HOURS]}" COUNT="$n"
        fi
    elif [ $((secs % 60)) -eq 0 ]; then
        n=$((secs / 60))
        if [ "$n" -eq 1 ]; then
            i18n_template "${MSG[TIMEOUT_MINUTE]}" COUNT="$n"
        else
            i18n_template "${MSG[TIMEOUT_MINUTES]}" COUNT="$n"
        fi
    elif [ "$secs" -eq 1 ]; then
        i18n_template "${MSG[TIMEOUT_SECOND]}" COUNT="$secs"
    else
        i18n_template "${MSG[TIMEOUT_SECONDS]}" COUNT="$secs"
    fi
}

# Human-readable name of a configured action.
action_display_name() {
    local entry=$1 id name_key name
    id=$(jq -r '.id // empty' <<<"$entry")
    name_key=$(jq -r '.name_key // empty' <<<"$entry")
    if [ -n "$name_key" ] && [ -n "${MSG[$name_key]:-}" ]; then
        name=${MSG[$name_key]}
    else
        case "$id" in
            api-key-env)  name=${MSG[MANAGE_NAME_API_KEY]} ;;
            github-clone) name=${MSG[MANAGE_NAME_GITHUB]} ;;
            url)          name=${MSG[MANAGE_NAME_URL]} ;;
            *)            name=$id ;;
        esac
    fi
    printf '%s\n' "$name"
}

# List all configured actions and open one for editing.
manage_menu() {
    local all entry id icon name modes mode_icons enabled state glyph idx max_width selected
    local -a ids=() lines=()

    # Tracking settings stay at the top of the action management menu.
    lines+=("$ICON_TRACKING ${MSG[MANAGE_TRACKING]}")
    ids+=("__tracking__")

    all=$(action_db_all_entries) || all=""
    while IFS= read -r entry; do
        [ -n "$entry" ] || continue
        id=$(jq -r '.id // empty' <<<"$entry")
        [ -n "$id" ] || continue
        icon=$(jq -r '.icon // "F040A"' <<<"$entry")
        name=$(action_display_name "$entry")
        modes=$(jq -r '(.modes // []) | join(" ")' <<<"$entry")
        mode_icons=""
        case " $modes " in *" auto "*) mode_icons+="$ICON_AUTO " ;; esac
        case " $modes " in *" manual "*) mode_icons+="$ICON_MANUAL " ;; esac
        [ -n "$mode_icons" ] || mode_icons="$ICON_AUTO "
        mode_icons=${mode_icons% }
        enabled=$(jq -r '.enabled // true' <<<"$entry")
        if [ "$enabled" = "true" ]; then
            state=""
        else
            state=" (${MSG[MANAGE_DISABLED]})"
        fi
        glyph=$(action_icon_glyph "$icon") || glyph=$(action_icon_glyph F040A)
        lines+=("$glyph $name $mode_icons$state")
        ids+=("$id")
    done <<<"$all"

    max_width=$(printf '%s\n' "${lines[@]}" |
        awk '{ n = length($0) + 2; if (n > m) m = n } END { print m + 0 }')

    pkill -x fuzzel 2>/dev/null || true
    [[ ${KAYRA_MOVE_POINTER:-0} == 1 ]] &&
        swaymsg seat - cursor move 0 50 >/dev/null 2>&1 || true

    idx=$(printf '%s\n' "${lines[@]}" |
        fuzzel --dmenu --anchor=top-right --log-no-syslog --index \
            --width="$max_width" --prompt="${MSG[MANAGE_PROMPT]}")
    unset KAYRA_MOVE_POINTER
    [[ $idx =~ ^[0-9]+$ ]] || exit 0
    idx=$((10#$idx))
    [ "$idx" -lt "${#ids[@]}" ] || exit 0
    selected=${ids[$idx]}

    if [ "$selected" = "__tracking__" ]; then
        exec "$0" control
    fi
    edit_action_menu "$selected"
}

# Edit one configured action: enable/disable and automatic/manual mode.
edit_action_menu() {
    local id=$1 entry name enabled mode mode_icon status_icon
    local idx max_width key new_mode new_modes
    local -a lines=() keys=()

    entry=$(action_db_entry "$id") || entry=""
    if [ -z "$entry" ]; then
        notify_warn "${MSG[MANAGE_TITLE]}" "${MSG[MANAGE_NO_ACTIONS]}"
        exec "$0" manage
    fi

    name=$(action_display_name "$entry")
    enabled=$(jq -r '.enabled // true' <<<"$entry")
    mode=$(jq -r '(.modes // []) | if index("auto") != null then "auto"
                  elif index("manual") != null then "manual" else "manual" end' <<<"$entry")
    confirm=$(jq -r '.confirm // false' <<<"$entry")

    if [ "$enabled" = "true" ]; then
        status_icon=$ICON_TRUE
    else
        status_icon=$ICON_FALSE
    fi
    if [ "$mode" = "auto" ]; then
        mode_icon=$ICON_TRUE
    else
        mode_icon=$ICON_FALSE
    fi
    if [ "$confirm" = "true" ]; then
        confirm_icon=$ICON_TRUE
    else
        confirm_icon=$ICON_FALSE
    fi

    lines+=("$status_icon ${MSG[MANAGE_ENABLED]}")
    keys+=(toggle)
    lines+=("$mode_icon ${MSG[AUTO_RUN]}")
    keys+=(mode)
    lines+=("$confirm_icon ${MSG[ASK_CONFIRM]}")
    keys+=(confirm)
    lines+=("$ICON_BACK ${MSG[MANAGE_BACK]}")
    keys+=(back)

    max_width=$(printf '%s\n' "${lines[@]}" |
        awk '{ n = length($0) + 2; if (n > m) m = n } END { print m + 0 }')

    pkill -x fuzzel 2>/dev/null || true
    [[ ${KAYRA_MOVE_POINTER:-0} == 1 ]] &&
        swaymsg seat - cursor move 0 50 >/dev/null 2>&1 || true

    idx=$(printf '%s\n' "${lines[@]}" |
        fuzzel --dmenu --anchor=top-right --log-no-syslog --index \
            --minimal-lines --width="$max_width" --prompt="${name}: ")
    unset KAYRA_MOVE_POINTER
    [[ $idx =~ ^[0-9]+$ ]] || exit 0
    idx=$((10#$idx))
    [ "$idx" -lt "${#keys[@]}" ] || exit 0
    key=${keys[$idx]}

    case "$key" in
        toggle)
            if [ "$enabled" = "true" ]; then
                new_value=false
            else
                new_value=true
            fi
            if action_override_set "$id" enabled "$new_value"; then
                notify_info "${MSG[MANAGE_TITLE]}" "${MSG[MANAGE_SAVED]}"
            else
                notify_error "${MSG[MANAGE_TITLE]}" "${MSG[MANAGE_SAVE_FAILED]}"
            fi
            exec "$0" manage
            ;;
        mode)
            if [ "$mode" = "auto" ]; then
                new_mode=manual
            else
                new_mode=auto
            fi
            new_modes=$(jq -cn --arg m "$new_mode" '[$m]')
            if action_override_set "$id" modes "$new_modes"; then
                notify_info "${MSG[MANAGE_TITLE]}" "${MSG[MANAGE_SAVED]}"
            else
                notify_error "${MSG[MANAGE_TITLE]}" "${MSG[MANAGE_SAVE_FAILED]}"
            fi
            exec "$0" manage
            ;;
        confirm)
            if [ "$confirm" = "true" ]; then
                new_value=false
            else
                new_value=true
            fi
            if action_override_set "$id" confirm "$new_value"; then
                notify_info "${MSG[MANAGE_TITLE]}" "${MSG[MANAGE_SAVED]}"
            else
                notify_error "${MSG[MANAGE_TITLE]}" "${MSG[MANAGE_SAVE_FAILED]}"
            fi
            exec "$0" manage
            ;;
        back)
            exec "$0" manage
            ;;
    esac
    exit 0
}

# Choose the single timeout used by the action manager.
timeout_menu() {
    local idx max_width secs
    local -a lines=() values=()

    lines+=("$ICON_TIMEOUT ${MSG[TIMEOUT_NONE]}"); values+=(0)
    lines+=("$ICON_TIMEOUT $(i18n_template "${MSG[TIMEOUT_SECONDS]}" COUNT=30)"); values+=(30)
    lines+=("$ICON_TIMEOUT $(i18n_template "${MSG[TIMEOUT_MINUTE]}" COUNT=1)"); values+=(60)
    lines+=("$ICON_TIMEOUT $(i18n_template "${MSG[TIMEOUT_MINUTES]}" COUNT=5)"); values+=(300)
    lines+=("$ICON_TIMEOUT $(i18n_template "${MSG[TIMEOUT_MINUTES]}" COUNT=10)"); values+=(600)
    lines+=("$ICON_TIMEOUT $(i18n_template "${MSG[TIMEOUT_MINUTES]}" COUNT=30)"); values+=(1800)
    lines+=("$ICON_TIMEOUT $(i18n_template "${MSG[TIMEOUT_HOUR]}" COUNT=1)"); values+=(3600)
    lines+=("$ICON_BACK ${MSG[MANAGE_BACK]}"); values+=(back)

    max_width=$(printf '%s\n' "${lines[@]}" |
        awk '{ n = length($0) + 2; if (n > m) m = n } END { print m + 0 }')

    pkill -x fuzzel 2>/dev/null || true
    [[ ${KAYRA_MOVE_POINTER:-0} == 1 ]] &&
        swaymsg seat - cursor move 0 50 >/dev/null 2>&1 || true

    idx=$(printf '%s\n' "${lines[@]}" |
        fuzzel --dmenu --anchor=top-right --log-no-syslog --index \
            --minimal-lines --width="$max_width" --prompt="${MSG[MANAGE_TIMEOUT_PROMPT]}")
    unset KAYRA_MOVE_POINTER
    [[ $idx =~ ^[0-9]+$ ]] || exit 0
    idx=$((10#$idx))
    [ "$idx" -lt "${#values[@]}" ] || exit 0
    secs=${values[$idx]}

    if [ "$secs" = "back" ]; then
        exec "$0" control
    fi
    if action_setting_set_value actions_timeout_seconds "$secs"; then
        if action_state_lock; then
            action_list_reapply_timeout_locked "$secs" || true
            action_state_unlock
        fi
        action_waybar_signal
        notify_info "${MSG[MANAGE_TITLE]}" "${MSG[MANAGE_SAVED]}"
    else
        notify_error "${MSG[MANAGE_TITLE]}" "${MSG[MANAGE_SAVE_FAILED]}"
    fi
    exec "$0" control
}

case "${1:-trigger}" in
    trigger)
        if [ "$(action_setting_bool actions_watch_enabled true)" != "true" ]; then
            notify_info "${MSG[NOTIFY_TITLE]}" "${MSG[WATCH_DISABLED]}"
            exit 0
        fi
        list=$(current_list) || exit 1
        count=$(list_count "$list")
        if [ "$count" -eq 0 ]; then
            notify_info "${MSG[NOTIFY_TITLE]}" "${MSG[NO_ACTIONS]}"
            exit 0
        elif [ "$count" -eq 1 ]; then
            id=$(jq -r '.entries[0].id // empty' <<<"$list")
            [ -n "$id" ] || exit 0
            run_entry "$id"
            exit 0
        else
            show_list
        fi
        ;;
    list)
        if [ "$(action_setting_bool actions_watch_enabled true)" != "true" ]; then
            notify_info "${MSG[NOTIFY_TITLE]}" "${MSG[WATCH_DISABLED]}"
            exit 0
        fi
        show_list
        ;;
    clear)
        clear_list
        ;;
    control)
        control_menu
        ;;
    manage)
        manage_menu
        ;;
    *)
        printf 'Usage: %s {trigger|list|control|manage|clear}\n' "${0##*/}" >&2
        exit 2
        ;;
esac
