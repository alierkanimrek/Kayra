#!/usr/bin/env bash
#
# kayra-input-device-settings.sh - Per-device input settings for Kayra OS.
#
# Lists the touchpads, mice/pointers and touchscreens reported by
# "swaymsg -t get_inputs", then lets the user edit that device's overrides or
# reset them. The overrides live in ~/.config/sway/input-devices.conf as
# "input \"<identifier>\" { ... }" blocks and take precedence over the
# type:touchpad / type:pointer / type:touch blocks.
#
# The script can also remove blocks for devices that are no longer connected.
#
# Part of the "Touch & Mouse" menu (kayra-input-settings.sh).
#
# Used commands: fuzzel, pkill, awk, jq, swaymsg (via input-conf.sh)
# Used libraries: i18n.sh, klog.sh, notify.sh, input-conf.sh, input-menu.sh
#

set -uo pipefail
export LC_ALL=C.UTF-8

source /usr/local/lib/kayra/i18n.sh
declare -n MSG=i18n_INPUT_SETTINGS

source /usr/local/lib/kayra/klog.sh
source /usr/local/lib/kayra/notify.sh
source /usr/local/lib/kayra/input-conf.sh
source /usr/local/lib/kayra/input-menu.sh

input_conf_ensure

device_type_label() {
    case "$1" in
        touchpad) printf '%s\n' "${MSG[TYPE_TOUCHPAD]:-touchpad}" ;;
        pointer)  printf '%s\n' "${MSG[TYPE_POINTER]:-pointer}" ;;
        touch)    printf '%s\n' "${MSG[TYPE_TOUCH]:-touch}" ;;
        *)        printf '%s\n' "$1" ;;
    esac
}

device_keys() {
    case "$1" in
        touchpad)
            printf '%s\n' \
                tap tap_button_map natural_scroll dwt dwtp middle_emulation \
                scroll_method scroll_factor scroll_button scroll_button_lock \
                pointer_accel accel_profile left_handed click_method \
                clickfinger_button_map drag drag_lock events ;;
        pointer)
            printf '%s\n' \
                natural_scroll left_handed middle_emulation pointer_accel \
                accel_profile scroll_factor scroll_method scroll_button \
                scroll_button_lock events ;;
        touch)
            printf '%s\n' map_to_output rotation_angle events ;;
        *) return 1 ;;
    esac
}

# clean_unused_devices
# Removes input-devices.conf blocks whose identifier is not in the current
# device list. The caller confirms before calling this function.
clean_unused_devices() {
    local -a configured=() stale=()
    local selector connected

    connected=$(input_conf_runtime_json |
        jq -r '.[].identifier' 2>/dev/null)

    mapfile -t configured < <(input_conf_list_device_selectors "$INPUT_CONF_DEVICES")

    for selector in "${configured[@]}"; do
        [ -n "$selector" ] || continue
        if ! grep -Fxq -- "$selector" <<<"$connected"; then
            stale+=("$selector")
        fi
    done

    if [ "${#stale[@]}" -eq 0 ]; then
        notify_ok "${MSG[NOTIFY_TITLE]}" \
            "${MSG[MSG_NO_UNUSED]:-No unused device settings found}"
        return 3
    fi

    ACTION=$(notify_action "${MSG[NOTIFY_TITLE]}" \
        "$(i18n_template "${MSG[MSG_CONFIRM_CLEAN]:-Remove settings for {COUNT} devices?}" \
            COUNT="${#stale[@]}")" \
        "clean=${MSG[BUTTON_CLEAN]:-Remove}" \
        "cancel=${MSG[BUTTON_CANCEL]:-Cancel}")
    [ "$ACTION" = "clean" ] || return 3

    for selector in "${stale[@]}"; do
        input_conf_remove_block "$INPUT_CONF_DEVICES" "$selector" || return 1
    done

    input_conf_reload || return 2
    return 0
}

devices_json=$(input_conf_runtime_json)
if [ -z "$devices_json" ]; then
    log ERROR "Could not read the input devices from sway"
    notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_NO_SWAY]:-Sway is not available}"
    exit 1
fi

declare -a LINES=() IDS=() TYPES=() NAMES=()

while IFS=$'\t' read -r identifier type name; do
    [ -n "$identifier" ] || continue
    LINES+=("$(device_type_label "$type") — $name")
    IDS+=("$identifier")
    TYPES+=("$type")
    NAMES+=("$name")
done < <(jq -r '
    .[]
    | select(.type == "touchpad" or .type == "pointer" or .type == "touch")
    | [.identifier, .type, .name] | @tsv
' <<<"$devices_json")

# The cleanup entry is always available: it is useful even when the device
# that owns an old block is currently disconnected.
CLEAN_INDEX=-1
if [ -n "$(input_conf_list_device_selectors "$INPUT_CONF_DEVICES")" ]; then
    CLEAN_INDEX=${#LINES[@]}
    LINES+=("$(printf '%b' '\U000E872') ${MSG[ITEM_CLEAN]:-Remove unused device settings}")
fi

if [ "${#LINES[@]}" -eq 0 ]; then
    log WARN "No touchpad, mouse or touchscreen found"
    notify_warn "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_NO_DEVICES]:-No devices found}"
    exit 0
fi

pkill -x fuzzel 2>/dev/null || true
MAX_WIDTH=$(printf '%s\n' "${LINES[@]}" |
    awk '{ n = length($0) - 1 + 3; if (n > m) m = n } END { print m+0 }')

SELECTED=$(printf '%s\n' "${LINES[@]}" |
    fuzzel --dmenu --anchor=top-right --log-no-syslog \
        --prompt="${MSG[PROMPT_DEVICE]:-Select a device: }" \
        --width="$MAX_WIDTH") || true
[ -z "$SELECTED" ] && exit 0

SELECTED_INDEX=-1
for i in "${!LINES[@]}"; do
    if [ "${LINES[$i]}" = "$SELECTED" ]; then
        SELECTED_INDEX=$i
        break
    fi
done
[ "$SELECTED_INDEX" -lt 0 ] && exit 0

if [ "$SELECTED_INDEX" -eq "$CLEAN_INDEX" ]; then
    clean_unused_devices
    rc=$?
    if [ "$rc" -eq 0 ]; then
        log INFO "Unused device settings cleaned"
    elif [ "$rc" -eq 2 ]; then
        log WARN "Unused device settings removed but sway reload failed"
        notify_warn "${MSG[NOTIFY_TITLE]}" \
            "${MSG[MSG_RELOAD_FAILED]:-The setting was saved, but sway could not be reloaded}"
    elif [ "$rc" -eq 3 ]; then
        :
    else
        log ERROR "Could not clean unused device settings"
        notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_FAILED]:-Could not save the setting}"
    fi
    exit 0
fi

DEVICE_ID="${IDS[$SELECTED_INDEX]}"
DEVICE_TYPE="${TYPES[$SELECTED_INDEX]}"
DEVICE_NAME="${NAMES[$SELECTED_INDEX]}"

# Action menu for the selected device.
declare -a ACTIONS=(
    "${MSG[ITEM_EDIT]:-Edit settings}"
    "${MSG[ITEM_RESET_DEVICE]:-Reset this device}"
)
pkill -x fuzzel 2>/dev/null || true
MAX_WIDTH=$(printf '%s\n' "${ACTIONS[@]}" |
    awk '{ n = length($0) - 1 + 3; if (n > m) m = n } END { print m+0 }')

ACTION=$(printf '%s\n' "${ACTIONS[@]}" |
    fuzzel --dmenu --anchor=top-right --log-no-syslog \
        --minimal-lines --lines="${#ACTIONS[@]}" --width="$MAX_WIDTH" \
        --prompt="${MSG[PROMPT_ACTION]:-Select an action: }") || true
[ -z "$ACTION" ] && exit 0

case "$ACTION" in
    "${MSG[ITEM_EDIT]:-Edit settings}")
        mapfile -t KEYS < <(device_keys "$DEVICE_TYPE")
        input_menu_run "device:$DEVICE_ID" TITLE_DEVICE "${KEYS[@]}"
        ;;
    "${MSG[ITEM_RESET_DEVICE]:-Reset this device}")
        CONFIRM=$(notify_action "${MSG[NOTIFY_TITLE]}" \
            "$(i18n_template "${MSG[MSG_CONFIRM_RESET_DEVICE]:-Reset the settings of {DEVICE}?}" \
                DEVICE="$DEVICE_NAME")" \
            "reset=${MSG[BUTTON_RESET]:-Reset}" \
            "cancel=${MSG[BUTTON_CANCEL]:-Cancel}")
        [ "$CONFIRM" = "reset" ] || exit 0

        input_conf_reset "device:$DEVICE_ID"
        rc=$?
        if [ "$rc" -eq 0 ]; then
            log INFO "Device input settings reset: $DEVICE_ID"
            notify_ok "${MSG[NOTIFY_TITLE]}" \
                "$(i18n_template "${MSG[MSG_RESET_DEVICE_DONE]:-{DEVICE} settings were reset}" \
                    DEVICE="$DEVICE_NAME")"
        elif [ "$rc" -eq 2 ]; then
            log WARN "Device settings reset but sway reload failed: $DEVICE_ID"
            notify_warn "${MSG[NOTIFY_TITLE]}" \
                "${MSG[MSG_RELOAD_FAILED]:-The setting was saved, but sway could not be reloaded}"
        else
            log ERROR "Could not reset device input settings: $DEVICE_ID"
            notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_FAILED]:-Could not save the setting}"
        fi
        ;;
esac

exit 0
