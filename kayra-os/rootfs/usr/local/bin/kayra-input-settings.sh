#!/usr/bin/env bash
#
# kayra-input-settings.sh - Touch and mouse settings menu for Kayra OS.
#
# Opens the input settings menu: touchpad, mouse, touchscreen, per-device
# overrides and a reset action. The submenus write the sway fragments
# ~/.config/sway/input-*.conf and reload sway.
#
# The touchpad/mouse/touchscreen rows apply to every device of that type.
# Device-specific rows take precedence and are managed in the "Device-specific
# settings" submenu.
#
# Usage: kayra-input-settings.sh
#
# Used commands: fuzzel, pkill, awk, printf, swaymsg (via input-conf.sh)
# Used libraries: i18n.sh, klog.sh, notify.sh, input-conf.sh
#

set -uo pipefail
export LC_ALL=C.UTF-8

source /usr/local/lib/kayra/i18n.sh
declare -n MSG=i18n_INPUT_SETTINGS

source /usr/local/lib/kayra/klog.sh
source /usr/local/lib/kayra/notify.sh
source /usr/local/lib/kayra/input-conf.sh

input_conf_ensure

# Symbols Nerd Font Mono (MDI) icons per menu key.
declare -A ICONS=(
    [TOUCHPAD]="F07CB"
    [MOUSE]="F037D"
    [TOUCHSCREEN]="F0379"
    [DEVICES]="F0FB0"
    [RESET]="F099B"
)

declare -a ORDER=(
    TOUCHPAD
    MOUSE
    TOUCHSCREEN
    DEVICES
    RESET
)

declare -a LINES=()
for key in "${ORDER[@]}"; do
    label="${MSG[ITEM_$key]:-}"
    [ -n "$label" ] || continue
    LINES+=("$(printf '%b' "\U000${ICONS[$key]}") $label")
done

if [ "${#LINES[@]}" -eq 0 ]; then
    log ERROR "Input settings menu has no entries"
    notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_NO_ITEMS]:-No items found}"
    exit 1
fi

pkill -x fuzzel 2>/dev/null || true

MAX_WIDTH=$(printf '%s\n' "${LINES[@]}" |
    awk '{ n = length($0) + 2; if (n > m) m = n } END { print m+0 }')

SELECTED=$(printf '%s\n' "${LINES[@]}" |
    fuzzel --dmenu --anchor=top-right --log-no-syslog \
        --minimal-lines --lines="${#LINES[@]}" --width="$MAX_WIDTH" \
        --hide-prompt) || true

[ -z "$SELECTED" ] && exit 0

LABEL="${SELECTED#* }"

case "$LABEL" in
    "${MSG[ITEM_TOUCHPAD]}")
        "/usr/local/bin/kayra-touchpad-settings.sh" &
        ;;
    "${MSG[ITEM_MOUSE]}")
        "/usr/local/bin/kayra-mouse-settings.sh" &
        ;;
    "${MSG[ITEM_TOUCHSCREEN]}")
        "/usr/local/bin/kayra-touchscreen-settings.sh" &
        ;;
    "${MSG[ITEM_DEVICES]}")
        "/usr/local/bin/kayra-input-device-settings.sh" &
        ;;
    "${MSG[ITEM_RESET]}")
        ACTION=$(notify_action "${MSG[NOTIFY_TITLE]}" \
            "${MSG[MSG_CONFIRM_RESET]:-Reset all input settings?}" \
            "reset=${MSG[BUTTON_RESET]:-Reset}" \
            "cancel=${MSG[BUTTON_CANCEL]:-Cancel}")

        if [ "$ACTION" = "reset" ]; then
            input_conf_clear_all
            rc=$?
            if [ "$rc" -eq 0 ]; then
                log INFO "All input settings were reset"
                notify_ok "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_RESET_DONE]:-Input settings were reset}"
            elif [ "$rc" -eq 2 ]; then
                log WARN "Input settings were reset but sway reload failed"
                notify_warn "${MSG[NOTIFY_TITLE]}" \
                    "${MSG[MSG_RELOAD_FAILED]:-The setting was saved, but sway could not be reloaded}"
            else
                log ERROR "Could not reset input settings"
                notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_FAILED]:-Could not save the setting}"
            fi
        fi
        ;;
esac

exit 0
