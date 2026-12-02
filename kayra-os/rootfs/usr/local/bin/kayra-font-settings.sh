#!/usr/bin/env bash
#
# kayra-font-settings.sh - Select the default monospace font.
#
# Shows the installed monospace fonts in fuzzel and applies the selection with
# kayra-change-font.sh. The current font is read from settings.conf.
#
# Usage: kayra-font-settings.sh
#
# Used libraries: i18n.sh, notify.sh, settings-conf.sh
# Used commands: fuzzel, fc-list, grep, sort, pkill, printf, awk
#
set -euo pipefail
export LC_ALL=C.UTF-8

source /usr/local/lib/kayra/i18n.sh
declare -n MSG=i18n_FONT_SETTINGS
source /usr/local/lib/kayra/notify.sh
source /usr/local/lib/kayra/settings-conf.sh

if [[ ! -f "$CONFIG_FILE" ]]; then
    notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_NO_SETTINGS]}"
    exit 1
fi

CURRENT_FONT=$(conf_get font)
CURRENT_FONT=${CURRENT_FONT:-Adwaita Mono}

# Material Icons "check" glyph, same as the power mode menu.
ICON_CHECK=$(printf '%b' '\U0000E5CA')

# Get list of monospace fonts (by name containing "Mono")
# Use ANSI-C quoting to properly interpret \n as newline
FONT_LIST=$(fc-list -f $'%{family}\n' 2>/dev/null | grep -i mono | sort -u || true)

if [[ -z "$FONT_LIST" ]]; then
    notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_NO_FONTS]}"
    exit 1
fi

# Build the menu lines: the current font first (marked with the check glyph),
# then the other fonts.
declare -a LINES=()
CURRENT_LINE=""
if [[ -n "$CURRENT_FONT" ]]; then
    CURRENT_LINE="$ICON_CHECK $CURRENT_FONT"
    LINES+=("$CURRENT_LINE")
fi
mapfile -t FONT_LINES < <(
    printf '%s\n' "$FONT_LIST" | grep -Fvx -- "$CURRENT_FONT" || true
)
LINES+=("${FONT_LINES[@]}")

# Window width of the longest plain entry. Only the current-font line carries
# an icon, and Material icons are counted as 3 columns (1 character + 2), so
# that line is measured separately instead of applying the icon formula to
# every line.
MAX_WIDTH=$(printf '%s\n' "${FONT_LINES[@]}" \
    | awk '{ n = length($0); if (n > m) m = n } END { print m+0 }')
if [[ -n "$CURRENT_LINE" ]]; then
    MARKED_WIDTH=$(( ${#CURRENT_LINE} + 2 ))
    if (( MARKED_WIDTH > MAX_WIDTH )); then
        MAX_WIDTH=$MARKED_WIDTH
    fi
fi

# Keep the prompt and its cursor visible when the list is short.
PROMPT_WIDTH=$(( ${#MSG[PROMPT_SELECT]} + 1 ))
if (( PROMPT_WIDTH > MAX_WIDTH )); then
    MAX_WIDTH=$PROMPT_WIDTH
fi

# Close any existing fuzzel processes
pkill -x fuzzel 2>/dev/null || true

# Show fuzzel menu with the current font marked with the check glyph.
SELECTED=$(printf '%s\n' "${LINES[@]}" | \
    fuzzel --dmenu --log-no-syslog --prompt="${MSG[PROMPT_SELECT]}" \
        --anchor=top-right --width="$MAX_WIDTH") || exit 0

# Exit if user cancelled
[[ -z "$SELECTED" ]] && exit 0

# Remove the check marker if present
SELECTED_FONT="${SELECTED#"$ICON_CHECK "}"

# Check if selected font is same as current
if [[ "$SELECTED_FONT" == "$CURRENT_FONT" ]]; then
    /usr/local/bin/kayra-change-font.sh "$SELECTED_FONT" > /dev/null 2>&1 || exit 1
    exit 0
fi

# Apply font change using kayra-change-font.sh. The helper writes its own
# translated notification and English log messages.
if ! /usr/local/bin/kayra-change-font.sh "$SELECTED_FONT" > /dev/null 2>&1; then
    exit 1
fi
