#!/usr/bin/env bash
#
# kayra-app-launcher.sh - Open the Kayra application menu with fuzzel.
#
# Shared by the Sway $menu binding and the Waybar app-menu module. The
# application list is long and variable, so the translated search prompt stays
# visible and the height is left to fuzzel (no --minimal-lines).
#
# Usage: kayra-app-launcher.sh [fuzzel arguments...]
#
# Used commands: fuzzel, pkill
#

set -uo pipefail
export LC_ALL=C.UTF-8

source /usr/local/lib/kayra/i18n.sh
declare -n MSG=i18n_APP_LAUNCHER

# Close an already open fuzzel before opening the application menu.
pkill -x fuzzel 2>/dev/null || true

exec fuzzel --anchor=top-left --log-no-syslog \
    --prompt="${MSG[PROMPT_SEARCH]:-Search: }" "$@"
