#!/usr/bin/env bash
#
# kayra-removable-menu.sh - Left-click menu for the "custom/removable-monitor" module.
#
# Lists the removable (rm=true) partitions in a fuzzel menu. A filled marker
# means the partition is mounted, an empty marker means it is not. The chosen
# partition is mounted when needed and then opened in the file manager.
# The last row opens the right-click storage actions menu, which also offers
# formatting, so the feature is reachable from the keyboard.
#
# Commands used: lsblk, jq, awk, printf, pkill, swaymsg, fuzzel, udisksctl, xdg-open,
#   notify-send.
#
# Usage: kayra-removable-menu.sh   (Waybar "custom/removable-monitor" on-click)

set -uo pipefail
export LC_ALL=C.UTF-8

source /usr/local/lib/kayra/klog.sh
source /usr/local/lib/kayra/i18n.sh
declare -n MSG=I18N_REMOVABLE_MENU

# Symbols Nerd Font Mono (MDI) codepoints for the mount-state markers and the actions row.
ICON_MOUNTED=$(printf '%b' '\U000F043E')     # radio_button_checked
ICON_UNMOUNTED=$(printf '%b' '\U000F043D')   # radio_button_unchecked
ICON_ACTIONS=$(printf '%b' '\U000F0493')     # settings
ACTIONS_LABEL="$ICON_ACTIONS ${MSG[ACTION_STORAGE_ACTIONS]}"
ACTIONS_MENU=/usr/local/bin/kayra-removable-actions-menu.sh

# Notifications use the same Nerd Font glyph (notify.sh renders it).
NOTIFY_ICON=$(printf '%b' '\U000F02CA')      # storage
source /usr/local/lib/kayra/notify.sh

mapfile -t LINES < <(lsblk -J -o PATH,TYPE,LABEL,FSTYPE,SIZE,RM,MOUNTPOINTS |
    jq -r --arg on "$ICON_MOUNTED" --arg off "$ICON_UNMOUNTED" '
        .blockdevices[] | recurse(.children[]?)
        | select(.type == "part")
        | select(.rm == true or .rm == 1 or .rm == "1")
        | ([.mountpoints[]? | select(.)] | length > 0) as $m
        | "\(if $m then $on else $off end) \(.path)  \((.label // "-") | gsub("[\\t\\n\\r]"; " "))  \((.fstype // "-") | gsub("[\\t\\n\\r]"; " "))  \(.size)"')

# Keep the actions row available even when no partition is plugged in; the
# actions menu can still show ejectable disks.
if [ "${#LINES[@]}" -eq 0 ] || [ -z "${LINES[0]}" ]; then
    LINES=("$ACTIONS_LABEL")
else
    LINES+=("$ACTIONS_LABEL")
fi

MAX_WIDTH=$(printf '%s\n' "${LINES[@]}" | awk '{ n = length($0) + 2; if (n > m) m = n } END { print m+0 }')

pkill -x fuzzel 2>/dev/null || true; [[ ${KAYRA_MOVE_POINTER:-0} == 1 ]] && swaymsg seat - cursor move 0 50 >/dev/null 2>&1 || true
sel=$(printf '%s\n' "${LINES[@]}" | fuzzel --dmenu --anchor=top-right --log-no-syslog \
        --width="$MAX_WIDTH" --prompt="${MSG[PROMPT_PARTITION]}") || exit 0
unset KAYRA_MOVE_POINTER
[ -n "$sel" ] || exit 0

if [ "$sel" = "$ACTIONS_LABEL" ]; then
    exec "$ACTIONS_MENU"
fi

dev=$(awk '{print $2}' <<<"$sel")
[ -n "$dev" ] || exit 0

mp=$(lsblk -no MOUNTPOINTS "$dev" | grep -m1 .)

if [ -z "$mp" ]; then
    if ! udisksctl mount -b "$dev" >/dev/null 2>&1; then
        log ERROR "Mount failed: $dev" >&2
        notify_error "${MSG[MOUNT_FAILED]}" "$(i18n_template "${MSG[MOUNT_FAILED_MSG]}" DEVICE="$dev")"
        exit 1
    fi
    mp=$(lsblk -no MOUNTPOINTS "$dev" | grep -m1 .)
fi

[ -n "$mp" ] && xdg-open "$mp"
