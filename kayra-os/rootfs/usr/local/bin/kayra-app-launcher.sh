#!/usr/bin/env bash
#
# kayra-app-launcher.sh - Open the Kayra application menu with fuzzel.
#
# Shared by the Sway $menu binding and the Waybar app-menu module. The
# application list is long and variable, so the translated search prompt stays
# visible and the height is left to fuzzel (no --minimal-lines).
#
# Fuzzel reads localized .desktop names (Name[<locale>]) through the
# LC_MESSAGES locale, so LC_ALL must not be forced to C.UTF-8 for the exec:
# the session locale provided by kayra-session-env.sh selects the names.
#
# Usage: kayra-app-launcher.sh [fuzzel arguments...]
#
# Used commands: fuzzel, pkill, swaymsg
#

set -uo pipefail
export LC_ALL=C.UTF-8

source /usr/local/lib/kayra/i18n.sh
declare -n MSG=i18n_APP_LAUNCHER

# Close an already open fuzzel before opening the application menu.
pkill -x fuzzel 2>/dev/null || true; [[ ${KAYRA_MOVE_POINTER:-0} == 1 ]] && swaymsg seat - cursor move 0 50 >/dev/null 2>&1 || true

# The launch prompt comes from i18n; the application names come from the
# session locale. Drop the deterministic C locale so fuzzel matches
# Name[<language>] in the desktop entries.
unset LC_ALL
unset KAYRA_MOVE_POINTER

exec fuzzel --anchor=top-left --log-no-syslog \
    --prompt="${MSG[PROMPT_SEARCH]:-Search: }" "$@"
