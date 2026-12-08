#!/usr/bin/env bash
#
# kayra-clipboard-menu.sh - Clipboard history menu for Sway and Waybar.
#
# Shows the cliphist entries in a fuzzel menu and copies the selected entry
# back to the clipboard. Cancelling the menu or an empty history leaves the
# clipboard untouched: cliphist decode and wl-copy only run after a non-empty
# selection.
#
# The list is long and variable, so the search prompt stays visible and the
# menu height is left to fuzzel.
#
# Commands used: cliphist, fuzzel, wl-copy, pkill, swaymsg, awk, printf.
#
# Usage: kayra-clipboard-menu.sh
#   (Sway "bindsym $mod+Shift+v" and Waybar "custom/clipboard" on-click)

set -uo pipefail
export LC_ALL=C.UTF-8

source /usr/local/lib/kayra/klog.sh
source /usr/local/lib/kayra/i18n.sh
declare -n MSG=i18n_CLIPBOARD_MENU

mapfile -t LINES < <(cliphist list)

# An empty history is not an error: keep the clipboard and close silently.
if [ "${#LINES[@]}" -eq 0 ] || [ -z "${LINES[0]}" ]; then
    exit 0
fi

MAX_WIDTH=$(printf '%s\n' "${LINES[@]}" | awk '{ n = length($0) - 1 + 3; if (n > m) m = n } END { print m+0 }')

pkill -x fuzzel 2>/dev/null || true; [[ ${KAYRA_MOVE_POINTER:-0} == 1 ]] && swaymsg seat - cursor move 0 50 >/dev/null 2>&1 || true
sel=$(printf '%s\n' "${LINES[@]}" | fuzzel --dmenu --anchor=top-right --log-no-syslog \
        --width="$MAX_WIDTH" --prompt="${MSG[PROMPT_SEARCH]}") || exit 0
unset KAYRA_MOVE_POINTER

# Cancelling fuzzel must not reach decode/wl-copy: an empty selection would
# otherwise clear the clipboard.
[ -n "$sel" ] || exit 0

if ! printf '%s\n' "$sel" | cliphist decode | wl-copy; then
    log ERROR "Failed to copy the selected clipboard entry" >&2
    exit 1
fi
