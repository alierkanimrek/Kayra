#!/usr/bin/env bash
#
# kayra-change-device-module.sh - Changes the kernel driver of a device.
#
# Called from kayra-show-device-mods.sh when an alternative driver is selected:
#   kayra-change-device-module.sh <device-key> <module>
#   e.g. kayra-change-device-module.sh pci:0000:00:02.0 vboxvideo
#
# The script is only a client. The privileged work (unbind, modprobe, bind,
# verify and rollback) is done by kayra-device-services through its job socket.
# The change is runtime-only and is lost on reboot.
#
# Usage: kayra-change-device-module.sh <device-key> <module>
#
# Used commands: jq, kayra-list-devices.sh, kayra-device-services (via
#                device-client.sh), notify.sh, i18n.sh, klog.sh, admin.sh
#
export LC_ALL=C.UTF-8
set -uo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "$(readlink -f "$0")")" && pwd)"
DATA_FILE="${XDG_CACHE_HOME:-$HOME/.cache}/kayra/devices.json"

# shellcheck source=/dev/null
source /usr/local/lib/kayra/i18n.sh
declare -n MSG=i18n_CHANGE_DEVICE_MODULE

# shellcheck source=/dev/null
source /usr/local/lib/kayra/admin.sh
# shellcheck source=/dev/null
source /usr/local/lib/kayra/klog.sh
# shellcheck source=/dev/null
source /usr/local/lib/kayra/notify.sh
# shellcheck source=/dev/null
source /usr/local/lib/kayra/device-client.sh

DEVICE_KEY="${1:-}"
MODULE="${2:-}"

if [ -z "$DEVICE_KEY" ] || [ -z "$MODULE" ]; then
    echo "Usage: kayra-change-device-module.sh <device-key> <module>" >&2
    exit 1
fi

if ! is_kayra_admin; then
    log WARN "Driver change requires kayra-admin"
    notify_error "${MSG[APP_NAME]:-Driver}" "${MSG[MSG_ADMIN_REQUIRED]:-Administrator permission is required to change the driver.}"
    exit 1
fi

# Read the human readable name and current driver from the user cache.
DEVICE_JSON=""
if [ -r "$DATA_FILE" ]; then
    case "$DEVICE_KEY" in
        pci:*)
            DEVICE_JSON=$(jq -c --arg slot "${DEVICE_KEY#pci:}" \
                '.pci[] | select(.slot == $slot)' "$DATA_FILE" 2>/dev/null || true)
            ;;
        usb:*)
            DEVICE_JSON=$(jq -c --arg port "${DEVICE_KEY#usb:}" \
                '.usb[] | select(.port_path == $port)' "$DATA_FILE" 2>/dev/null || true)
            ;;
    esac
fi

DEVICE_TITLE=""
CURRENT_DRIVER=""
if [ -n "$DEVICE_JSON" ]; then
    DEVICE_TITLE=$(printf '%s' "$DEVICE_JSON" | jq -r '
        def clean: gsub("^\\s+|\\s+$"; "");
        if .bus == "pci"
        then ((.vendor | clean) + " " + (.device | clean))
        else ((.vendor | clean) + " " + (.product | clean))
        end
    ' 2>/dev/null || true)
    CURRENT_DRIVER=$(printf '%s' "$DEVICE_JSON" | jq -r '.driver // ""' 2>/dev/null || true)
fi
[ -n "$DEVICE_TITLE" ] || DEVICE_TITLE="$DEVICE_KEY"
[ -n "$CURRENT_DRIVER" ] || CURRENT_DRIVER="${MSG[DRIVER_NONE]:-none}"

# Ask for confirmation before the privileged operation.
ICON_DRIVER=$(printf '%b' '\U000F0493')   # tune / driver settings
export NOTIFY_ICON="$ICON_DRIVER"

body="$(i18n_template "${MSG[CONFIRM_BODY]}" \
    DEVICE="$DEVICE_TITLE" OLD="$CURRENT_DRIVER" NEW="$MODULE")"

action="$(notify_action "${MSG[CONFIRM_TITLE]:-Change driver?}" "$body" \
    "apply=${MSG[ACTION_APPLY]:-Change}" \
    "cancel=${MSG[ACTION_CANCEL]:-Cancel}")" || true

[ "$action" = "apply" ] || exit 0

log INFO "Requesting driver change: device=$DEVICE_KEY module=$MODULE"

device_driver_change "$DEVICE_KEY" "$MODULE"
rc=$?

refresh_cache() {
    /usr/local/bin/kayra-list-devices.sh >/dev/null 2>&1 || true
}

if [ "$rc" -eq 2 ]; then
    log WARN "Device service is busy"
    notify_warn "${MSG[APP_NAME]:-Driver}" "${MSG[MSG_BUSY]:-Another device operation is running. Try again shortly.}"
    exit 0
fi

if [ "$rc" -ne 0 ]; then
    log ERROR "Device service transport error"
    notify_error "${MSG[APP_NAME]:-Driver}" "${MSG[MSG_SERVICE_DOWN]:-The device service is not running.}"
    exit 1
fi

if device_result_ok; then
    new_driver=$(device_result_data | jq -r '.new_driver // .module // ""' 2>/dev/null || true)
    [ -n "$new_driver" ] || new_driver="$MODULE"
    log INFO "Driver changed: $CURRENT_DRIVER -> $new_driver"
    notify_ok "${MSG[MSG_SUCCESS]:-Driver changed}" \
        "$(i18n_template "${MSG[MSG_SUCCESS_BODY]}" \
            DEVICE="$DEVICE_TITLE" OLD="$CURRENT_DRIVER" NEW="$new_driver")"
    refresh_cache
    exit 0
fi

reason=$(device_result_reason)
log ERROR "Driver change failed: device=$DEVICE_KEY module=$MODULE reason=$reason"

case "$reason" in
    not_supported)
        message="${MSG[MSG_NOT_SUPPORTED]:-This driver does not support the device.}"
        ;;
    module_missing)
        message="$(i18n_template "${MSG[MSG_MODULE_MISSING]}" MODULE="$MODULE")"
        ;;
    unbind_failed)
        message="${MSG[MSG_UNBIND_FAILED]:-Could not release the current driver.}"
        ;;
    load_failed)
        message="${MSG[MSG_LOAD_FAILED]:-Could not load the driver; the previous driver was restored.}"
        ;;
    bind_failed)
        message="${MSG[MSG_BIND_FAILED]:-Could not bind the driver; the previous driver was restored.}"
        ;;
    verify_failed|rollback_failed)
        message="${MSG[MSG_ROLLBACK_FAILED]:-Could not restore the previous driver. Please reboot the system.}"
        ;;
    invalid_device|invalid_module|device_not_found)
        message="${MSG[MSG_INVALID]:-Invalid request.}"
        ;;
    *)
        message="${MSG[MSG_FAILED]:-Could not change the driver.}"
        ;;
esac

notify_error "${MSG[APP_NAME]:-Driver}" \
    "$(printf '%s\n%s' "$DEVICE_TITLE" "$message")"
refresh_cache
exit 1
