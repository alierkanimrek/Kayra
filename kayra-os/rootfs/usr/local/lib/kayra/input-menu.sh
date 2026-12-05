#!/usr/bin/env bash
#
# input-menu.sh - shared fuzzel menu for the Kayra OS input settings
#                 (source it; do not execute).
#
# The calling script must source i18n.sh, klog.sh, notify.sh and input-conf.sh,
# and it must declare a nameref named MSG that points to i18n_INPUT_SETTINGS.
#
# Usage in a script:
#   declare -n MSG=i18n_INPUT_SETTINGS
#   input_menu_run <scope> <title-key> <key> [key ...]
#
# scope: touchpad, pointer, touch, device:<identifier>
#
# The menu is shown again after each change; Esc in the menu or in a value
# submenu closes the calling script. Boolean rows toggle immediately, choice
# rows open a second fuzzel menu. The values are always written as the English
# tokens sway expects, while the labels and the notification text come from
# i18n_INPUT_SETTINGS.
#
# Used commands: fuzzel, pkill, awk, printf, jq (through input-conf.sh)
#

INPUT_MENU_ICON_ON=$(printf '%b' '\U000E837')      # radio_button_checked
INPUT_MENU_ICON_OFF=$(printf '%b' '\U000E836')     # radio_button_unchecked
INPUT_MENU_ICON_VALUE=$(printf '%b' '\U000E429')   # tune
INPUT_MENU_ICON_CHECK=$(printf '%b' '\U000E5E0')   # check

# input_menu_label <key>
input_menu_label() {
    printf '%s\n' "${MSG[LABEL_$1]:-$1}"
}

# input_menu_value_label <key> <value>
input_menu_value_label() {
    local key="$1" value="$2" label
    case "$value" in
        '*')
            printf '%s\n' "${MSG[VALUE_DEFAULT]:-Default}"
            return 0
            ;;
        enabled|disabled|none|two_finger|edge|on_button_down|adaptive|flat)
            label="${MSG[VALUE_$value]:-}"
            [ -n "$label" ] && { printf '%s\n' "$label"; return 0; }
            ;;
        button_areas|clickfinger|lrm|lmr|enabled_sticky|disabled_on_external_mouse)
            label="${MSG[VALUE_$value]:-}"
            [ -n "$label" ] && { printf '%s\n' "$label"; return 0; }
            ;;
    esac
    printf '%s\n' "$value"
}

# input_menu_is_boolean <key>
input_menu_is_boolean() {
    case "$1" in
        tap|dwt|dwtp|natural_scroll|middle_emulation|left_handed|drag|scroll_button_lock)
            return 0 ;;
    esac
    return 1
}

# input_menu_values <scope> <key>
# Prints the selectable values, one per line. Returns 1 when the key has no
# usable values in this session.
input_menu_values() {
    local scope="$1" key="$2"

    case "$key" in
        pointer_accel)
            printf '%s\n' -1.0 -0.75 -0.5 -0.25 0.0 0.25 0.5 0.75 1.0
            return 0 ;;
        scroll_factor)
            printf '%s\n' 0.25 0.5 0.75 1.0 1.25 1.5 2.0 3.0
            return 0 ;;
        rotation_angle)
            printf '%s\n' 0 90 180 270
            return 0 ;;
        scroll_button)
            printf '%s\n' disable button2 button3 button8 button9
            return 0 ;;
        map_to_output)
            printf '%s\n' '*'
            input_conf_outputs
            return 0 ;;
        *)
            input_conf_available "$scope" "$key"
            return ;;
    esac
}

# input_menu_current <scope> <key>
input_menu_current() {
    local scope="$1" key="$2" value=""
    value=$(input_conf_effective "$scope" "$key" 2>/dev/null || true)
    if [ -z "$value" ]; then
        case "$key" in
            accel_profile) value=adaptive ;;
            scroll_factor) value=1.0 ;;
            pointer_accel) value=0.0 ;;
            rotation_angle) value=0 ;;
        esac
    fi
    printf '%s\n' "$value"
}

# input_menu_pick <scope> <key>
# Shows the value menu when needed, applies the selection and sets
# INPUT_MENU_NEW_VALUE. Returns 0, 1 (write error) or 2 (reload error).
input_menu_pick() {
    local scope="$1" key="$2"
    local current values new_value selected idx
    local -a choices=() lines=() values=()

    current=$(input_menu_current "$scope" "$key")
    mapfile -t values < <(input_menu_values "$scope" "$key")
    [ "${#values[@]}" -eq 0 ] && return 1

    if input_menu_is_boolean "$key" && [ "${#values[@]}" -eq 2 ]; then
        if [ "$current" = "enabled" ]; then
            new_value=disabled
        else
            new_value=enabled
        fi
        input_conf_write "$scope" "$key" "$new_value"
        local rc=$?
        INPUT_MENU_NEW_VALUE="$new_value"
        return "$rc"
    fi

    for new_value in "${values[@]}"; do
        local label
        label=$(input_menu_value_label "$key" "$new_value")
        if [ "$new_value" = "$current" ]; then
            lines+=("$INPUT_MENU_ICON_CHECK $label")
        else
            lines+=("$label")
        fi
        choices+=("$new_value")
    done

    pkill -x fuzzel 2>/dev/null || true
    local max_width
    max_width=$(printf '%s\n' "${lines[@]}" |
        awk '{ n = length($0) - 1 + 3; if (n > m) m = n } END { print m+0 }')

    selected=$(printf '%s\n' "${lines[@]}" |
        fuzzel --dmenu --anchor=top-right --log-no-syslog \
            --hide-prompt --width="$max_width") || true
    [ -z "$selected" ] && return 3

    idx=-1
    for i in "${!lines[@]}"; do
        if [ "${lines[$i]}" = "$selected" ]; then
            idx=$i
            break
        fi
    done
    [ "$idx" -lt 0 ] && return 3

    new_value="${choices[$idx]}"
    input_conf_write "$scope" "$key" "$new_value"
    local rc=$?
    INPUT_MENU_NEW_VALUE="$new_value"
    return "$rc"
}

# input_menu_run <scope> <title-key> <key> [key ...]
input_menu_run() {
    local scope="$1" title_key="$2"
    shift 2
    local -a keys=("$@")
    local key value label line_value selected idx max_width rc
    local -a lines=() menu_keys=() _values=()

    if ! input_conf_scope_exists "$scope"; then
        log WARN "No matching input device for scope: $scope"
        notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_NO_DEVICES]:-No devices found}"
        return 1
    fi

    while :; do
        lines=()
        menu_keys=()
        _values=()

        for key in "${keys[@]}"; do
            mapfile -t _values < <(input_menu_values "$scope" "$key" 2>/dev/null || true)
            [ "${#_values[@]}" -eq 0 ] && continue

            value=$(input_menu_current "$scope" "$key")
            label=$(input_menu_label "$key")
            line_value=$(input_menu_value_label "$key" "$value")
            [ -n "$line_value" ] || line_value="${MSG[VALUE_DEFAULT]:-Default}"

            if input_menu_is_boolean "$key"; then
                if [ "$value" = "enabled" ]; then
                    lines+=("$INPUT_MENU_ICON_ON $label: $line_value")
                else
                    lines+=("$INPUT_MENU_ICON_OFF $label: $line_value")
                fi
            else
                lines+=("$INPUT_MENU_ICON_VALUE $label: $line_value")
            fi
            menu_keys+=("$key")
        done

        if [ "${#lines[@]}" -eq 0 ]; then
            log WARN "No configurable input settings for scope: $scope"
            notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_NO_ITEMS]:-No items found}"
            return 1
        fi

        pkill -x fuzzel 2>/dev/null || true
        max_width=$(printf '%s\n' "${lines[@]}" |
            awk '{ n = length($0) - 1 + 3; if (n > m) m = n } END { print m+0 }')

        selected=$(printf '%s\n' "${lines[@]}" |
            fuzzel --dmenu --anchor=top-right --log-no-syslog \
                --prompt="${MSG[$title_key]:-} " \
                --width="$max_width") || true
        [ -z "$selected" ] && return 0

        idx=-1
        for i in "${!lines[@]}"; do
            if [ "${lines[$i]}" = "$selected" ]; then
                idx=$i
                break
            fi
        done
        [ "$idx" -lt 0 ] && return 0

        key="${menu_keys[$idx]}"
        label=$(input_menu_label "$key")

        INPUT_MENU_NEW_VALUE=""
        input_menu_pick "$scope" "$key"
        rc=$?

        if [ "$rc" -eq 3 ]; then
            return 0
        elif [ "$rc" -eq 0 ]; then
            line_value=$(input_menu_value_label "$key" "$INPUT_MENU_NEW_VALUE")
            log INFO "Input setting changed: scope=$scope key=$key value=$INPUT_MENU_NEW_VALUE"
            notify_ok "${MSG[NOTIFY_TITLE]}" \
                "$(i18n_template "${MSG[MSG_SAVED]:-{LABEL}: {VALUE}}" \
                    LABEL="$label" VALUE="$line_value")"
        elif [ "$rc" -eq 2 ]; then
            log WARN "Input setting saved but sway reload failed: scope=$scope key=$key"
            notify_warn "${MSG[NOTIFY_TITLE]}" \
                "${MSG[MSG_RELOAD_FAILED]:-The setting was saved, but sway could not be reloaded}"
        else
            log ERROR "Could not save input setting: scope=$scope key=$key"
            notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_FAILED]:-Could not save the setting}"
            return 1
        fi
    done
}
