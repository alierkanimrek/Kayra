#!/usr/bin/env bash
#
# kayra-font-size-settings.sh - Select the global font size.
#
# Shows the available sizes in fuzzel and applies the selection with
# kayra-change-font-size.sh. The current size is read from settings.conf.
#
# Usage: kayra-font-size-settings.sh
#
# Used libraries: i18n.sh, notify.sh, settings-conf.sh
# Used commands: fuzzel, pkill, seq, grep, printf

set -euo pipefail
export LC_ALL=C.UTF-8

source /usr/local/lib/kayra/i18n.sh
declare -n MSG=i18n_FONT_SETTINGS
source /usr/local/lib/kayra/notify.sh
source /usr/local/lib/kayra/settings-conf.sh

readonly FONT_MIN=8
readonly FONT_MAX=48

SETTINGS_FILE="$HOME/.config/kayra/settings.conf"

# Verify settings file exists
if [[ ! -f "$SETTINGS_FILE" ]]; then
    notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_NO_SETTINGS]}"
    exit 1
fi

# Get current font size from settings
CURRENT_SIZE=$(conf_get font_size)
CURRENT_SIZE=${CURRENT_SIZE%%$'\n'*}
if ! [[ "$CURRENT_SIZE" =~ ^[0-9]+$ ]] ||
   (( CURRENT_SIZE < FONT_MIN || CURRENT_SIZE > FONT_MAX )); then
    CURRENT_SIZE=14
fi

# Generate font size list
SIZE_LIST=$(seq "$FONT_MIN" "$FONT_MAX")

# Close any existing fuzzel processes
pkill -x fuzzel 2>/dev/null || true

# Show fuzzel menu with current size marked with *
SELECTED=$(
  (printf '* %s\n' "$CURRENT_SIZE"
   printf '%s\n' "$SIZE_LIST" | grep -v "^${CURRENT_SIZE}$" 2>/dev/null || true) | \
  fuzzel --dmenu --log-no-syslog --prompt="${MSG[PROMPT_FONT_SIZE]}" --anchor=top-right
) || exit 0

# Exit if user cancelled
[[ -z "$SELECTED" ]] && exit 0

# Remove the marker if present
SELECTED_SIZE="${SELECTED#\* }"

# Check if selected size is same as current
if [[ "$SELECTED_SIZE" == "$CURRENT_SIZE" ]]; then
    notify_info "${MSG[NOTIFY_TITLE]}" \
        "$(i18n_template "${MSG[MSG_SIZE_SAME]}" SIZE="$SELECTED_SIZE")"
    exit 0
fi

# Apply font size change using kayra-change-font-size.sh
if /usr/local/bin/kayra-change-font-size.sh "$SELECTED_SIZE" > /dev/null 2>&1; then
    notify_info "${MSG[NOTIFY_TITLE]}" \
        "$(i18n_template "${MSG[MSG_SIZE_CHANGED]}" SIZE="$SELECTED_SIZE")"
else
    notify_error "${MSG[NOTIFY_TITLE]}" \
        "$(i18n_template "${MSG[MSG_SIZE_FAILED]}" SIZE="$SELECTED_SIZE")"
    exit 1
fi
