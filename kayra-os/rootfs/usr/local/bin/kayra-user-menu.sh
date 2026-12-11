#!/bin/bash
#
# Fuzzel menu helper script for launching user menu commands.
#
# The menu labels come from the user_menu array in the language file.
# The icons and the commands are hard coded here and are matched to the
# labels by their key (ADD_TO_GROUP, REMOVE_FROM_GROUP, ...).
#
# Usage: kayra-user-menu.sh [fuzzel parameters...]
#
# Used commands: fuzzel, pkill, swaymsg, awk, printf, notify-send (via notify.sh)

set -euo pipefail
export LC_ALL=C.UTF-8

source /usr/local/lib/kayra/admin.sh

source /usr/local/lib/kayra/i18n.sh
declare -n MSG=i18n_USER_MENU

source /usr/local/lib/kayra/klog.sh
source /usr/local/lib/kayra/notify.sh

# Display order of the menu entries. Group management is admin-only and is
# appended after the user entries; there is no separator line.
declare -a ORDER=(
    CHANGE_PASSWORD
    ENV_VARS
    HOME_USAGE
)
if is_kayra_admin; then
    ORDER+=(ADD_TO_GROUP REMOVE_FROM_GROUP)
fi

# Symbols Nerd Font Mono (MDI) icons per menu key
declare -A ICONS=(
    [ADD_TO_GROUP]="F0014"
    [REMOVE_FROM_GROUP]="F000D"
    [CHANGE_PASSWORD]="F0306"
    [ENV_VARS]="F0AE7"
    [HOME_USAGE]="F02DC"
)

# Build the icon lines
declare -a LINES=()
for key in "${ORDER[@]}"; do
    LINES+=("$(printf '%b' "\U000${ICONS[$key]}") ${user_menu[$key]}")
done

# Close any existing fuzzel processes
pkill -x fuzzel 2>/dev/null || true; [[ ${KAYRA_MOVE_POINTER:-0} == 1 ]] && swaymsg seat - cursor move 0 50 >/dev/null 2>&1 || true

# Window width of the longest menu entry (Nerd Font glyphs are one cell)
MAX_WIDTH=$(printf '%s\n' "${LINES[@]}" | awk '{ n = length($0) + 2; if (n > m) m = n } END { print m+0 }')

# Get selection from fuzzel dmenu
SELECTED=$(printf '%s\n' "${LINES[@]}" | fuzzel --dmenu --anchor=top-right --log-no-syslog --minimal-lines --width="$MAX_WIDTH" --hide-prompt "$@") || true
unset KAYRA_MOVE_POINTER

[ -z "$SELECTED" ] && exit 0

# Run the command of the selected text
SELECTED_LABEL="${SELECTED#* }"
TARGET_SCRIPT=""

case "$SELECTED_LABEL" in
    "${user_menu[ADD_TO_GROUP]}")
        TARGET_SCRIPT="/usr/local/bin/kayra-group-add.sh"
        ;;
    "${user_menu[REMOVE_FROM_GROUP]}")
        TARGET_SCRIPT="/usr/local/bin/kayra-group-remove.sh"
        ;;
    "${user_menu[CHANGE_PASSWORD]}")
        TARGET_SCRIPT="/usr/local/bin/kayra-change-passwd.sh"
        ;;
    "${user_menu[ENV_VARS]}")
        TARGET_SCRIPT="/usr/local/bin/kayra-env-settings.sh"
        ;;
    "${user_menu[HOME_USAGE]}")
        TARGET_SCRIPT="/usr/local/bin/kayra-home-usage.sh"
        ;;
esac

[ -z "$TARGET_SCRIPT" ] && exit 0

if [ ! -x "$TARGET_SCRIPT" ]; then
    log ERROR "Menu command is missing: $TARGET_SCRIPT"
    notify_error "${MSG[NOTIFY_TITLE]}" \
        "$(i18n_template "${MSG[MSG_SCRIPT_MISSING]}" SCRIPT="$TARGET_SCRIPT")"
    exit 1
fi

log INFO "Starting menu command: $TARGET_SCRIPT"

"$TARGET_SCRIPT" &
