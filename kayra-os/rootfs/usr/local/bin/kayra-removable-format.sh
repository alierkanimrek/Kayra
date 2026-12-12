#!/usr/bin/env bash
#
# kayra-removable-format.sh - format an existing removable partition.
#
# Called from kayra-removable-actions-menu.sh. Asks for the filesystem and an
# optional label, confirms the destructive operation, then runs the
# privileged format-helper through pkexec. The helper re-checks the target,
# unmounts it and creates the filesystem. No partition table is changed.
#
# Commands used: readlink, lsblk, head, awk, tr, cut, printf, pkill, swaymsg,
#   fuzzel, pkexec, notify-send (via notify.sh).
#
# Usage: kayra-removable-format.sh <device>

set -uo pipefail
export LC_ALL=C.UTF-8

source /usr/local/lib/kayra/klog.sh
source /usr/local/lib/kayra/i18n.sh
declare -n MSG=I18N_REMOVABLE_FORMAT
source /usr/local/lib/kayra/storage-guard.sh

# The notifications use the storage glyph (notify.sh renders it).
NOTIFY_ICON=$(printf '%b' '\U000F02CA')   # storage
source /usr/local/lib/kayra/notify.sh
source /usr/local/lib/kayra/kayra-lib.sh

HELPER=/usr/local/libexec/kayra-storage/format-helper

(( $# == 1 )) || exit 2

dev=$(readlink -f -- "$1" 2>/dev/null) || exit 3
if ! sg_check_format_target "$dev"; then
    log ERROR "Format target rejected: ${dev:-$1} (${SG_REASON:-unknown})" >&2
    case "$SG_REASON" in
        not_removable) notify_error "${MSG[TITLE]}" "${MSG[MSG_NOT_REMOVABLE]}" ;;
        system) notify_error "${MSG[TITLE]}" "${MSG[MSG_SYSTEM_DEVICE]}" ;;
        children) notify_error "${MSG[TITLE]}" "${MSG[MSG_CHILDREN]}" ;;
        layered) notify_error "${MSG[TITLE]}" "${MSG[MSG_LAYERED]}" ;;
        *) notify_error "${MSG[TITLE]}" "${MSG[MSG_INVALID_DEVICE]}" ;;
    esac
    exit 3
fi

# Filesystem menu. The labels are translated; the values are the stable
# udisks/mkfs names that the helper whitelists.
FS_LABELS=("${MSG[FS_EXFAT]}" "${MSG[FS_VFAT]}" "${MSG[FS_EXT4]}" "${MSG[FS_NTFS]}")
declare -A FS_TYPES=(
    ["${MSG[FS_EXFAT]}"]=exfat
    ["${MSG[FS_VFAT]}"]=vfat
    ["${MSG[FS_EXT4]}"]=ext4
    ["${MSG[FS_NTFS]}"]=ntfs
)

MAX_WIDTH=$(printf '%s\n' "${FS_LABELS[@]}" "${MSG[PROMPT_FS]}" |
    menu_width_stdin "${MSG[PROMPT_FS]}" 0)

pkill -x fuzzel 2>/dev/null || true; [[ ${KAYRA_MOVE_POINTER:-0} == 1 ]] && swaymsg seat - cursor move 0 50 >/dev/null 2>&1 || true
sel=$(printf '%s\n' "${FS_LABELS[@]}" |
    fuzzel --dmenu --anchor=top-right --log-no-syslog \
        --minimal-lines --lines="${#FS_LABELS[@]}" --width="$MAX_WIDTH" \
        --prompt="${MSG[PROMPT_FS]}") || exit 0
unset KAYRA_MOVE_POINTER
[ -n "$sel" ] || exit 0

fstype=${FS_TYPES[$sel]:-}
[ -n "$fstype" ] || exit 0

# Optional volume label. An empty answer is valid, so it is not treated as a
# cancellation.
LABEL_WIDTH=$(printf '%s\n' "${MSG[PROMPT_LABEL]}" |
    KAYRA_MENU_MIN_WIDTH=40 menu_width_stdin "${MSG[PROMPT_LABEL]}" 0)
pkill -x fuzzel 2>/dev/null || true
label=$(printf '\n' |
    fuzzel --dmenu --anchor=top-right --log-no-syslog --lines=0 \
        --width="$LABEL_WIDTH" --prompt="${MSG[PROMPT_LABEL]}") || exit 0
unset KAYRA_MOVE_POINTER

if [ -n "$label" ]; then
    case "$fstype" in
        exfat|vfat) max_label=11 ;;
        ext4) max_label=16 ;;
        ntfs) max_label=32 ;;
        *) max_label=11 ;;
    esac
    label_re='^[A-Za-z0-9 _.-]+$'
    if [[ "$label" == -* ]] ||
       [[ ! "$label" =~ $label_re ]] ||
       (( ${#label} > max_label )); then
        log ERROR "Invalid label for $fstype: $(printf '%s' "$label" | tr '\n\r\t' '   ' | cut -c1-100)" >&2
        notify_error "${MSG[TITLE]}" "${MSG[MSG_INVALID_LABEL]}"
        exit 9
    fi
fi

size=$(lsblk -dnro SIZE "$dev" 2>/dev/null | head -n1)
[ -n "$size" ] || size="-"

body=$(i18n_template "${MSG[CONFIRM_BODY]}" \
    DEVICE="$dev" SIZE="$size" FS="$sel")
action=$(notify_action "${MSG[CONFIRM_TITLE]}" "$body" \
    "format=${MSG[ACTION_FORMAT]}" "cancel=${MSG[ACTION_CANCEL]}") || true
[ "$action" = "format" ] || exit 0

notify_info "${MSG[TITLE]}" "$(i18n_template "${MSG[MSG_FORMATTING]}" DEVICE="$dev")"
log INFO "Formatting $dev as $fstype"

err=$(pkexec "$HELPER" "$dev" "$fstype" "$label" 2>&1)
rc=$?
err_one=$(printf '%s' "$err" | tr '\n\r\t' '   ' | cut -c1-300)

if (( rc == 0 )); then
    log INFO "Formatted $dev as $fstype"
    notify_ok "${MSG[TITLE]}" "$(i18n_template "${MSG[MSG_SUCCESS]}" DEVICE="$dev" FS="$sel")"
    exit 0
fi

case "$rc" in
    2|3) reason="${MSG[MSG_INVALID_DEVICE]}" ;;
    4) reason="${MSG[MSG_NOT_REMOVABLE]}" ;;
    5) reason="${MSG[MSG_SYSTEM_DEVICE]}" ;;
    6) reason="${MSG[MSG_BUSY]}" ;;
    7) reason="${MSG[MSG_UNSUPPORTED]}" ;;
    9) reason="${MSG[MSG_INVALID_LABEL]}" ;;
    10) reason="${MSG[MSG_BUSY_OTHER]}" ;;
    126) reason="${MSG[MSG_AUTH_FAILED]}" ;;
    127) reason="${MSG[MSG_HELPER_MISSING]}" ;;
    *) reason="${MSG[MSG_FAILED]}" ;;
esac

log ERROR "Format failed: $dev (exit $rc): $err_one" >&2
notify_error "${MSG[MSG_FAILED]}" "$(i18n_template "${MSG[MSG_FAILED_MSG]}" DEVICE="$dev" REASON="$reason")"
exit "$rc"
