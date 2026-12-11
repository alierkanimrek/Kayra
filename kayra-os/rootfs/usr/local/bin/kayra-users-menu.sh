#!/usr/bin/env bash
#
# kayra-users-menu.sh - administrative user management menu.
#
# Opened from the system menu ("Users"). The menu is available to kayra-admin
# members only. It creates regular or administrator accounts and manages the
# groups and password of other users. The current user is never a target in
# this menu; self-service stays in the existing user menu.
#
# The menu labels come from the i18n_USERS array in the language file. The
# icons and commands are hard coded here and are matched to the labels by
# their key (MENU_ADD_USER, MENU_ADD_ADMIN_USER, ...).
#
# Usage: kayra-users-menu.sh [fuzzel parameters...]
#
# Used commands: fuzzel, pkill, awk, printf, notify-send (via notify.sh)
#

set -euo pipefail
export LC_ALL=C.UTF-8

source /usr/local/lib/kayra/admin.sh
require_kayra_admin

source /usr/local/lib/kayra/i18n.sh
declare -n MSG=i18n_USERS

source /usr/local/lib/kayra/klog.sh
source /usr/local/lib/kayra/notify.sh

# Display order of the menu entries.
declare -a ORDER=(
    MENU_ADD_USER
    MENU_ADD_ADMIN_USER
    MENU_MANAGE_GROUPS
    MENU_CHANGE_PASSWORD
)

# Symbols Nerd Font Mono (MDI) codepoints per menu key.
declare -A ICONS=(
    [MENU_ADD_USER]="E7FE"          # person_add
    [MENU_ADD_ADMIN_USER]="E7EF"    # group
    [MENU_MANAGE_GROUPS]="E7F0"     # group_add
    [MENU_CHANGE_PASSWORD]="E73C"   # key
)

# Build the icon lines.
declare -a LINES=()
for key in "${ORDER[@]}"; do
    LINES+=("$(printf '%b' "\U000${ICONS[$key]}") ${MSG[$key]}")
done

pkill -x fuzzel 2>/dev/null || true

# Short, fixed menu: no search input is needed.
MAX_WIDTH=$(printf '%s\n' "${LINES[@]}" | awk '{ n = length($0) + 2; if (n > m) m = n } END { print m+0 }')

SELECTED=$(printf '%s\n' "${LINES[@]}" | fuzzel --dmenu --anchor=top-right \
    --log-no-syslog --minimal-lines --lines="${#LINES[@]}" \
    --width="$MAX_WIDTH" --hide-prompt "$@") || true

[ -z "$SELECTED" ] && exit 0

SELECTED_LABEL="${SELECTED#* }"
TARGET_SCRIPT=""
declare -a TARGET_ARGS=()

case "$SELECTED_LABEL" in
    "${MSG[MENU_ADD_USER]}")
        TARGET_SCRIPT="/usr/local/bin/kayra-users-add.sh"
        TARGET_ARGS=(user)
        ;;
    "${MSG[MENU_ADD_ADMIN_USER]}")
        TARGET_SCRIPT="/usr/local/bin/kayra-users-add.sh"
        TARGET_ARGS=(admin)
        ;;
    "${MSG[MENU_MANAGE_GROUPS]}")
        TARGET_SCRIPT="/usr/local/bin/kayra-users-groups.sh"
        ;;
    "${MSG[MENU_CHANGE_PASSWORD]}")
        TARGET_SCRIPT="/usr/local/bin/kayra-users-passwd.sh"
        ;;
esac

[ -z "$TARGET_SCRIPT" ] && exit 0

if [ ! -x "$TARGET_SCRIPT" ]; then
    log ERROR "Menu command is missing: $TARGET_SCRIPT"
    notify_error "${MSG[TITLE]}" \
        "$(i18n_template "${MSG[MSG_SCRIPT_MISSING]}" SCRIPT="$TARGET_SCRIPT")"
    exit 1
fi

log INFO "Starting menu command: $TARGET_SCRIPT"
if (( ${#TARGET_ARGS[@]} > 0 )); then
    "$TARGET_SCRIPT" "${TARGET_ARGS[@]}" &
else
    "$TARGET_SCRIPT" &
fi
