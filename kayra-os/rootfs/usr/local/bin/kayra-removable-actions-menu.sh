#!/usr/bin/env bash
#
# kayra-removable-actions-menu.sh - Right-click storage actions for the
# "custom/removable-monitor" module.
#
# Lists two kinds of actions in one fuzzel menu:
#   * eject:  removable disks that have at least one mounted partition
#   * format: every removable partition
#
# Selecting an eject row unmounts all mounted partitions of the disk and
# powers it off with udisksctl. Selecting a format row hands the partition to
# kayra-removable-format.sh.
#
# Commands used: lsblk, jq, awk, grep, printf, mapfile, pkill, swaymsg,
#   fuzzel, udisksctl, sync, notify-send (via notify.sh).
#
# Usage: kayra-removable-actions-menu.sh
#        (Waybar "custom/removable-monitor" on-click-right)

set -uo pipefail
export LC_ALL=C.UTF-8

source /usr/local/lib/kayra/klog.sh
source /usr/local/lib/kayra/i18n.sh
declare -n MSG=I18N_REMOVABLE_ACTIONS_MENU
source /usr/local/lib/kayra/storage-guard.sh

# Symbols Nerd Font Mono (MDI) codepoints for the action rows.
ICON_EJECT=$(printf '%b' '\U000F01EA')    # eject
ICON_FORMAT=$(printf '%b' '\U000F027C')   # format_paint

# Notifications use the same Nerd Font glyph (notify.sh renders it).
NOTIFY_ICON=$(printf '%b' '\U000F02CA')   # storage
source /usr/local/lib/kayra/notify.sh

FORMAT_SCRIPT=/usr/local/bin/kayra-removable-format.sh

declare -a LINES=()
declare -A ACTIONS=()

# Eject rows: only disks with at least one mounted partition. The old menu
# kept this filter on purpose, so an idle disk is not offered for power-off.
while IFS=$'\t' read -r label action; do
    [ -n "$label" ] || continue
    disk=${action#eject:}
    [ -b "$disk" ] || continue
    # Never offer the disk that backs the running system, boot or swap.
    sg_is_protected "$disk" && continue
    LINES+=("$label")
    ACTIONS["$label"]=$action
done < <(lsblk -J -o PATH,TYPE,LABEL,SIZE,RM,MODEL,PKNAME,MOUNTPOINTS |
    jq -r --arg icon "$ICON_EJECT" --arg word "${MSG[ACTION_EJECT]}" '
        [.blockdevices[] | recurse(.children[]?)] as $all
        | $all[]
        | select(.type == "disk")
        | select(.rm == true or .rm == 1 or .rm == "1")
        | .path as $p
        | ($p | sub("^/dev/"; "")) as $name
        | [$all[] | select(.type == "part" and .pkname == $name)] as $parts
        | select([$parts[], .] | map(.mountpoints[]? | select(.)) | length > 0)
        | ([$parts[] | .label // empty] | join(",")) as $l
        | "\($icon) \($word): \($p)  \((.model // "-") | gsub("^\\s+|\\s+$";"") | gsub("[\\t\\n\\r]"; " "))  \(.size)  \(if $l == "" then "-" else ($l | gsub("[\\t\\n\\r]"; " ")) end)\teject:\($p)"')

# Format rows: every removable partition, mounted or not. The format helper
# performs the same checks again; this filter only keeps unsafe rows out of
# the menu.
while IFS=$'\t' read -r label action; do
    [ -n "$label" ] || continue
    dev=${action#format:}
    sg_check_format_target "$dev" || continue
    LINES+=("$label")
    ACTIONS["$label"]=$action
done < <(lsblk -J -o PATH,TYPE,LABEL,FSTYPE,SIZE,RM,MOUNTPOINTS |
    jq -r --arg icon "$ICON_FORMAT" --arg word "${MSG[ACTION_FORMAT]}" '
        .blockdevices[] | recurse(.children[]?)
        | select(.type == "part")
        | select(.rm == true or .rm == 1 or .rm == "1")
        | "\($icon) \($word): \(.path)  \((.label // "-") | gsub("[\\t\\n\\r]"; " "))  \((.fstype // "-") | gsub("[\\t\\n\\r]"; " "))  \(.size)\tformat:\(.path)"')

if [ "${#LINES[@]}" -eq 0 ]; then
    notify_info "${MSG[ACTIONS_TITLE]}" "${MSG[NO_DEVICES]}"
    exit 0
fi

MAX_WIDTH=$(printf '%s\n' "${LINES[@]}" | awk '{ n = length($0) + 2; if (n > m) m = n } END { print m+0 }')

pkill -x fuzzel 2>/dev/null || true; [[ ${KAYRA_MOVE_POINTER:-0} == 1 ]] && swaymsg seat - cursor move 0 50 >/dev/null 2>&1 || true
sel=$(printf '%s\n' "${LINES[@]}" | fuzzel --dmenu --anchor=top-right --log-no-syslog \
        --width="$MAX_WIDTH" --prompt="${MSG[PROMPT_ACTION]}") || exit 0
unset KAYRA_MOVE_POINTER

action=${ACTIONS[$sel]:-}
[ -n "$action" ] || exit 0

case "$action" in
    format:*)
        exec "$FORMAT_SCRIPT" "${action#format:}"
        ;;
    eject:*)
        disk=${action#eject:}
        ;;
    *)
        exit 0
        ;;
esac

# Unmount every mounted partition of the disk.
failed=()
mapfile -t PARTS < <(lsblk -lnpo PATH,TYPE "$disk" | awk '$2 == "part" { print $1 }')
for part in "${PARTS[@]}"; do
    [ -n "$part" ] || continue
    if grep -q . <<<"$(lsblk -no MOUNTPOINTS "$part")"; then
        udisksctl unmount -b "$part" >/dev/null 2>&1 || failed+=("$part")
    fi
done

# A partitionless disk that is mounted directly is unmounted too.
if grep -q . <<<"$(lsblk -dno MOUNTPOINTS "$disk")"; then
    udisksctl unmount -b "$disk" >/dev/null 2>&1 || failed+=("$disk")
fi

if [ "${#failed[@]}" -gt 0 ]; then
    log ERROR "Eject failed: ${failed[*]}" >&2
    notify_error "${MSG[EJECT_FAILED]}" "$(i18n_template "${MSG[EJECT_FAILED_MSG]}" DEVICES="${failed[*]}")"
    exit 1
fi

sync
if udisksctl power-off -b "$disk" >/dev/null 2>&1; then
    log INFO "Ejected $disk" >&2
    notify_ok "${MSG[EJECT_TITLE]}" "$(i18n_template "${MSG[EJECT_SUCCESS]}" DEVICE="$disk")"
else
    notify_warn "${MSG[EJECT_TITLE]}" "$(i18n_template "${MSG[EJECT_PARTIAL]}" DEVICE="$disk")"
fi
