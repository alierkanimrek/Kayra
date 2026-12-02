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
# Used commands: fuzzel, fc-list, grep, sort, pkill, printf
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
CURRENT_FONT=${CURRENT_FONT:-JetBrains Mono}

# Get list of monospace fonts (by name containing "Mono")
# Use ANSI-C quoting to properly interpret \n as newline
FONT_LIST=$(fc-list -f $'%{family}\n' 2>/dev/null | grep -i mono | sort -u || true)

if [[ -z "$FONT_LIST" ]]; then
    notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_NO_FONTS]}"
    exit 1
fi

# Close any existing fuzzel processes
pkill -x fuzzel 2>/dev/null || true

# Show fuzzel menu with current font marked with ✓
SELECTED=$(
  (if [ -n "$CURRENT_FONT" ]; then
     printf '* %s\n' "$CURRENT_FONT"
   fi
   printf '%s\n' "$FONT_LIST" | grep -v "^${CURRENT_FONT}$" 2>/dev/null || true) | \
  fuzzel --dmenu --log-no-syslog --prompt="${MSG[PROMPT_SELECT]}" --anchor=top-right
) || exit 0

# Exit if user cancelled
[[ -z "$SELECTED" ]] && exit 0

# Remove the marker if present
SELECTED_FONT="${SELECTED#\* }"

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
