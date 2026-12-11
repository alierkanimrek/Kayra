#!/usr/bin/env bash
#
# kayra-window-layout-settings.sh - Window layout settings menu for Kayra OS.
#
# Opens the "Window Layout" submenu of the appearance and theme menu. It edits
# the managed sway fragment ~/.config/sway/layout.conf and applies each change
# to the running session. The menu is shown again after each change; Esc closes
# it.
# The rows cover gaps, borders, focus and mouse behaviour, workspace layout
# and titlebar metrics.
#
# Usage: kayra-window-layout-settings.sh [fuzzel parameters...]
#
# Used commands: fuzzel, pkill, awk, swaymsg (via layout-conf.sh)
# Used libraries: i18n.sh, klog.sh, notify.sh, layout-conf.sh
#

set -uo pipefail
export LC_ALL=C.UTF-8

source /usr/local/lib/kayra/i18n.sh
declare -n MSG=i18n_WINDOW_SETTINGS

source /usr/local/lib/kayra/klog.sh
source /usr/local/lib/kayra/notify.sh
source /usr/local/lib/kayra/layout-conf.sh

# Notification icon (dashboard).
NOTIFY_ICON=$(printf '%b' '\U000F056E')

# Symbols Nerd Font Mono (MDI) codepoints used in the menu.
ICON_VALUE=$(printf '%b' '\U000F062E')   # tune
ICON_CHECK=$(printf '%b' '\U000F012C')   # check
ICON_RESET=$(printf '%b' '\U000F099B')   # restore

# Keep the dmenu window on screen.
MAX_MENU_WIDTH=80

# Display order of the menu entries.
declare -a ORDER=(
    GAPS_INNER
    GAPS_OUTER
    SMART_GAPS
    SMART_BORDERS
    DEFAULT_BORDER
    HIDE_EDGE_BORDERS
    FOCUS_WRAPPING
    FOCUS_FOLLOWS_MOUSE
    MOUSE_WARPING
    POPUP_DURING_FULLSCREEN
    WORKSPACE_LAYOUT
    DEFAULT_ORIENTATION
    TITLEBAR_BORDER_THICKNESS
    TITLEBAR_PADDING
    RESET
)

# layout_value_name <value>
# Prints the translated label of an enum value, or the value itself.
layout_value_name() {
    local value="$1"
    local key="VALUE_$value"
    printf '%s\n' "${MSG[$key]:-$value}"
}

# layout_value_label <key>
# Prints the current value of a key as shown in the main menu.
layout_value_label() {
    local key="$1"
    local value h v n

    value=$(layout_conf_get "$key" 2>/dev/null) ||
        value=$(layout_conf_default "$key")

    case "$key" in
        gaps_inner|gaps_outer|titlebar_border_thickness)
            i18n_template "${MSG[VALUE_PX]:-"{VALUE} px"}" VALUE="$value"
            ;;
        titlebar_padding)
            read -r h v <<<"$value"
            [ -n "$v" ] || v=$h
            i18n_template "${MSG[VALUE_PADDING]:-"{H} / {V} px"}" H="$h" V="$v"
            ;;
        default_border)
            case "$value" in
                "pixel "*)
                    n=${value#pixel }
                    i18n_template "${MSG[VALUE_PIXEL_PX]:-"Pixel ({VALUE} px)"}" \
                        VALUE="$n"
                    ;;
                pixel)
                    printf '%s\n' "${MSG[VALUE_pixel]:-Pixel}"
                    ;;
                *)
                    layout_value_name "$value"
                    ;;
            esac
            ;;
        *)
            layout_value_name "$value"
            ;;
    esac
}

# label_for_conf_key <key>
label_for_conf_key() {
    local key="$1"
    local upper="${key^^}"
    printf '%s\n' "${MSG[LABEL_$upper]:-$key}"
}

# ask_text <prompt>
# Reads one line of free text from the user.
ask_text() {
    local prompt="$1"
    pkill -x fuzzel 2>/dev/null || true
    fuzzel --dmenu --anchor=top-right --prompt-only="$prompt" \
        --log-no-syslog --minimal-lines 2>/dev/null || true
}

# pick_from_list <prompt> <current> <value...>
# Shows a fixed list, marks the current value and prints the selected raw value.
pick_from_list() {
    local prompt="$1" current="$2"
    shift 2
    local value label max_width selected idx i
    local -a all=("$current") values=() lines=()

    for value in "$@"; do
        [ "$value" = "$current" ] && continue
        all+=("$value")
    done

    for value in "${all[@]}"; do
        [ -n "$value" ] || continue
        case "$value" in
            __custom__) label="${MSG[VALUE_CUSTOM]:-Custom...}" ;;
            *) label="${MSG[VALUE_$value]:-$value}" ;;
        esac
        if [ "$value" = "$current" ]; then
            lines+=("$ICON_CHECK $label")
        else
            lines+=("$label")
        fi
        values+=("$value")
    done

    max_width=$(printf '%s\n' "${lines[@]}" |
        awk '{ n = length($0) + 2; if (n > m) m = n } END { print m+0 }')
    max_width=$(( ${#prompt} + 1 > max_width ? ${#prompt} + 1 : max_width ))
    (( max_width > MAX_MENU_WIDTH )) && max_width=$MAX_MENU_WIDTH

    pkill -x fuzzel 2>/dev/null || true
    selected=$(printf '%s\n' "${lines[@]}" |
        fuzzel --dmenu --anchor=top-right --log-no-syslog --minimal-lines \
            --width="$max_width" --hide-prompt) || return 1
    [ -z "$selected" ] && return 1

    idx=-1
    for i in "${!lines[@]}"; do
        if [ "${lines[$i]}" = "$selected" ]; then
            idx=$i
            break
        fi
    done
    [ "$idx" -lt 0 ] && return 1

    printf '%s\n' "${values[$idx]}"
}

# choose_layout_value <key>
# Shows the value menu of one key and prints the new raw value.
choose_layout_value() {
    local key="$1"
    local current value thickness input mode label

    current=$(layout_conf_get "$key" 2>/dev/null) ||
        current=$(layout_conf_default "$key")
    label=$(label_for_conf_key "$key")

    case "$key" in
        gaps_inner|gaps_outer)
            value=$(pick_from_list "$label: " "$current" \
                0 2 4 6 8 10 12 15 20 25 30 40 50 __custom__) || return 1
            if [ "$value" = "__custom__" ]; then
                value=$(ask_text "${MSG[PROMPT_CUSTOM]:-Custom value: }")
                [ -n "$value" ] || return 1
            fi
            ;;
        smart_gaps)
            value=$(pick_from_list "$label: " "$current" \
                off on inverse_outer) || return 1
            ;;
        smart_borders)
            value=$(pick_from_list "$label: " "$current" \
                off on no_gaps) || return 1
            ;;
        hide_edge_borders)
            value=$(pick_from_list "$label: " "$current" \
                none vertical horizontal both smart smart_no_gaps) || return 1
            ;;
        focus_wrapping)
            value=$(pick_from_list "$label: " "$current" \
                yes no force workspace) || return 1
            ;;
        focus_follows_mouse)
            value=$(pick_from_list "$label: " "$current" \
                yes no always) || return 1
            ;;
        mouse_warping)
            value=$(pick_from_list "$label: " "$current" \
                none output container) || return 1
            ;;
        popup_during_fullscreen)
            value=$(pick_from_list "$label: " "$current" \
                smart ignore leave_fullscreen) || return 1
            ;;
        workspace_layout)
            value=$(pick_from_list "$label: " "$current" \
                default stacking tabbed) || return 1
            ;;
        default_orientation)
            value=$(pick_from_list "$label: " "$current" \
                auto horizontal vertical) || return 1
            ;;
        default_border)
            case "$current" in
                pixel*) mode=pixel ;;
                *) mode=$current ;;
            esac
            value=$(pick_from_list "$label: " "$mode" \
                normal none pixel) || return 1
            if [ "$value" = "pixel" ]; then
                thickness=2
                case "$current" in
                    pixel\ *) thickness=${current#pixel } ;;
                esac
                input=$(ask_text "${MSG[PROMPT_BORDER_THICKNESS]:-Border thickness: }")
                [ -n "$input" ] || return 1
                value="pixel $input"
            fi
            ;;
        titlebar_border_thickness)
            local pad pad_v v
            local -a thickness_choices=(0)
            pad=$(layout_conf_get titlebar_padding 2>/dev/null) ||
                pad=$(layout_conf_default titlebar_padding)
            read -r _ pad_v <<<"$pad"
            [ -n "$pad_v" ] || pad_v=$pad
            [[ $pad_v =~ ^[0-9]+$ ]] || pad_v=4
            for v in 1 2 3 4 5 6 8 10; do
                (( v <= 10#${pad_v:-0} )) && thickness_choices+=("$v")
            done
            thickness_choices+=(__custom__)
            value=$(pick_from_list "$label: " "$current" \
                "${thickness_choices[@]}") || return 1
            if [ "$value" = "__custom__" ]; then
                value=$(ask_text "${MSG[PROMPT_CUSTOM]:-Custom value: }")
                [ -n "$value" ] || return 1
            fi
            ;;
        titlebar_padding)
            local thick h v pair
            local -a padding_choices=()
            thick=$(layout_conf_get titlebar_border_thickness 2>/dev/null) ||
                thick=$(layout_conf_default titlebar_border_thickness)
            [[ $thick =~ ^[0-9]+$ ]] || thick=1
            for pair in "5 4" "4 4" "5 5" "6 6" "8 8" "10 10"; do
                read -r h v <<<"$pair"
                (( 10#${h:-0} >= 10#${thick:-0} &&
                   10#${v:-0} >= 10#${thick:-0} )) && padding_choices+=("$pair")
            done
            padding_choices+=(__custom__)
            value=$(pick_from_list "$label: " "$current" \
                "${padding_choices[@]}") || return 1
            if [ "$value" = "__custom__" ]; then
                value=$(ask_text \
                    "${MSG[PROMPT_TITLEBAR_PADDING]:-Horizontal and vertical padding: }")
                [ -n "$value" ] || return 1
            fi
            ;;
        *)
            return 1
            ;;
    esac

    printf '%s\n' "$value"
}

if ! layout_conf_ensure; then
    log ERROR "Could not create the window layout configuration"
    notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_FAILED]}"
    exit 1
fi

if ! layout_conf_ensure_include; then
    log WARN "Could not add the layout.conf include to the sway config"
fi

while :; do
    # Build the main menu.
    declare -a MENU_LINES=()
    declare -a MENU_KEYS=()
    for key in "${ORDER[@]}"; do
        if [ "$key" = "RESET" ]; then
            MENU_LINES+=("$ICON_RESET ${MSG[ITEM_RESET]}")
            MENU_KEYS+=("RESET")
            continue
        fi
        conf_key="${key,,}"
        label="${MSG[LABEL_$key]:-$key}"
        value=$(layout_value_label "$conf_key")
        MENU_LINES+=("$ICON_VALUE $(i18n_template "${MSG[ITEM_FORMAT]:-"{LABEL}: {VALUE}"}" \
            LABEL="$label" VALUE="$value")")
        MENU_KEYS+=("$conf_key")
    done

    if [ "${#MENU_LINES[@]}" -eq 0 ]; then
        log ERROR "Window layout menu has no entries"
        notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_NO_ITEMS]:-No items found}"
        exit 1
    fi

    pkill -x fuzzel 2>/dev/null || true

    MAX_WIDTH=$(printf '%s\n' "${MENU_LINES[@]}" |
        awk '{ n = length($0) + 2; if (n > m) m = n } END { print m+0 }')
    (( MAX_WIDTH > MAX_MENU_WIDTH )) && MAX_WIDTH=$MAX_MENU_WIDTH

    SELECTED=$(printf '%s\n' "${MENU_LINES[@]}" |
        fuzzel --dmenu --anchor=top-right --log-no-syslog --minimal-lines \
            --lines="${#MENU_LINES[@]}" --width="$MAX_WIDTH" --hide-prompt "$@") || break
    [ -z "$SELECTED" ] && break

    SELECTED_INDEX=-1
    for i in "${!MENU_LINES[@]}"; do
        if [ "${MENU_LINES[$i]}" = "$SELECTED" ]; then
            SELECTED_INDEX=$i
            break
        fi
    done
    [ "$SELECTED_INDEX" -lt 0 ] && break

    KEY="${MENU_KEYS[$SELECTED_INDEX]}"
    [ -n "$KEY" ] || break

    # --- Reset -----------------------------------------------------------
    if [ "$KEY" = "RESET" ]; then
        ACTION=$(notify_action "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_CONFIRM_RESET]}" \
            "reset=${MSG[BUTTON_RESET]}" "cancel=${MSG[BUTTON_CANCEL]}")

        if [ "$ACTION" = "reset" ]; then
            layout_conf_reset
            rc=$?
            if [ "$rc" -eq 0 ]; then
                log INFO "Window layout settings reset"
                notify_ok "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_RESET_DONE]}"
            elif [ "$rc" -eq 2 ]; then
                log WARN "Window layout settings reset but sway reload failed"
                notify_warn "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_RELOAD_FAILED]}"
            else
                log ERROR "Could not reset window layout settings"
                notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_FAILED]}"
            fi
        fi
        continue
    fi

    # --- Change one setting ----------------------------------------------
    CURRENT=$(layout_conf_get "$KEY" 2>/dev/null) ||
        CURRENT=$(layout_conf_default "$KEY")

    NEW_VALUE=$(choose_layout_value "$KEY") || break
    [ -n "$NEW_VALUE" ] || break
    [ "$NEW_VALUE" = "$CURRENT" ] && continue

    if ! layout_conf_valid_value "$KEY" "$NEW_VALUE"; then
        log ERROR "Invalid window layout value: key=$KEY value=$NEW_VALUE"
        notify_error "${MSG[NOTIFY_TITLE]}" \
            "$(i18n_template "${MSG[MSG_INVALID_VALUE]}" VALUE="$NEW_VALUE")"
        continue
    fi

    if ! layout_conf_check_titlebar "$KEY" "$NEW_VALUE"; then
        log ERROR "Window layout value conflicts with the titlebar setting: key=$KEY value=$NEW_VALUE"
        notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_TITLEBAR_CONFLICT]}"
        continue
    fi

    layout_conf_write "$KEY" "$NEW_VALUE"
    rc=$?

    LABEL=$(label_for_conf_key "$KEY")
    VALUE_DISPLAY=$(layout_value_label "$KEY")

    if [ "$rc" -eq 0 ]; then
        log INFO "Window layout setting changed: key=$KEY value=$NEW_VALUE"
        notify_ok "${MSG[NOTIFY_TITLE]}" \
            "$(i18n_template "${MSG[MSG_SAVED]}" LABEL="$LABEL" VALUE="$VALUE_DISPLAY")"
    elif [ "$rc" -eq 2 ]; then
        log WARN "Window layout setting saved but not applied live: key=$KEY"
        notify_warn "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_RELOAD_FAILED]}"
    else
        log ERROR "Could not save window layout setting: key=$KEY value=$NEW_VALUE"
        notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_FAILED]}"
        exit 1
    fi
done

exit 0
