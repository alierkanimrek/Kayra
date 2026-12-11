#!/bin/bash
#
# Appearance & Theme Settings menu helper script.
#
# The menu labels come from the appearance_menu array in the language file.
# The icons and the commands are hard coded here and are matched to the
# labels by their key (FONT, FONT_SIZE, ...).
#
# Usage: kayra-appearance-settings.sh [fuzzel parameters...]
#
# Used commands: fuzzel, pkill, awk, printf, notify-send (via notify.sh)

set -euo pipefail
export LC_ALL=C.UTF-8

source /usr/local/lib/kayra/i18n.sh
declare -n MSG=i18n_APPEARANCE_MENU

source /usr/local/lib/kayra/klog.sh
source /usr/local/lib/kayra/notify.sh

# Display order of the menu entries
declare -a ORDER=(
    FONT
    FONT_SIZE
    CHANGE_THEME
    WINDOW
    WALLPAPER
)

# Symbols Nerd Font Mono (MDI) icons per menu key
declare -A ICONS=(
    [FONT]="F06D6"
    [FONT_SIZE]="F027F"
    [CHANGE_THEME]="F03D8"
    [WINDOW]="F056E"
    [WALLPAPER]="F02E9"
)

# Check if appearance_menu array exists
if [ -z "${appearance_menu[*]:-}" ]; then
    echo "$(i18n_template "${MSG[MSG_NO_ITEMS]}")" >&2
    exit 1
fi

# Build the icon lines
declare -a LINES=()
for key in "${ORDER[@]}"; do
    if [ -z "${appearance_menu[$key]:-}" ]; then
        echo "$(i18n_template "${MSG[MSG_NO_ITEMS]}")" >&2
        exit 1
    fi
    LINES+=("$(printf '%b' "\U000${ICONS[$key]}") ${appearance_menu[$key]}")
done

# Close any existing fuzzel processes
pkill -x fuzzel 2>/dev/null || true

# Window width of the longest menu entry (Nerd Font glyphs are one cell)
MAX_WIDTH=$(printf '%s\n' "${LINES[@]}" | awk '{ n = length($0) + 2; if (n > m) m = n } END { print m+0 }')

# Get selection from fuzzel dmenu
SELECTED=$(printf '%s\n' "${LINES[@]}" | fuzzel --dmenu --anchor=top-right --log-no-syslog --minimal-lines --lines="${#LINES[@]}" --width="$MAX_WIDTH" --hide-prompt "$@") || true

[ -z "$SELECTED" ] && exit 0

# Run the command of the selected text
SELECTED_LABEL="${SELECTED#* }"
TARGET_COMMAND=""

case "$SELECTED_LABEL" in
    "${appearance_menu[FONT]}")
        TARGET_COMMAND="/usr/local/bin/kayra-font-settings.sh"
        ;;
    "${appearance_menu[FONT_SIZE]}")
        TARGET_COMMAND="/usr/local/bin/kayra-font-size-settings.sh"
        ;;
    "${appearance_menu[CHANGE_THEME]}")
        TARGET_COMMAND="/usr/bin/nwg-look"
        ;;
    "${appearance_menu[WINDOW]}")
        TARGET_COMMAND="/usr/local/bin/kayra-window-layout-settings.sh"
        ;;
    "${appearance_menu[WALLPAPER]}")
        TARGET_COMMAND="/usr/local/bin/kayra-change-wallpaper.sh"
        ;;
esac

[ -z "$TARGET_COMMAND" ] && exit 0

if [ ! -x "$TARGET_COMMAND" ]; then
    log ERROR "Menu command is missing: $TARGET_COMMAND"
    notify_error "${MSG[NOTIFY_TITLE]}" \
        "$(i18n_template "${MSG[MSG_SCRIPT_MISSING]}" SCRIPT="$TARGET_COMMAND")"
    exit 1
fi

log INFO "Starting menu command: $TARGET_COMMAND"

"$TARGET_COMMAND" &
