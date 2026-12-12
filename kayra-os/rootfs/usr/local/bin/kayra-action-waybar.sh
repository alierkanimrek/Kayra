#!/usr/bin/env bash
#
# kayra-action-waybar.sh - Waybar module for pending Kayra actions.
#
# Prints a warning-coloured action icon only while the live action list has at
# least one unexpired entry. The tooltip contains only the automatic/manual
# tracking state and the trigger shortcut. It never lists action labels or the
# number of pending actions.
#
# Usage: kayra-action-waybar.sh   (executed by Waybar)
#
# Used commands: jq, date, printf
# Used libraries: action-lib.sh, i18n.sh, keybindings.sh

set -uo pipefail
export LC_ALL=C.UTF-8

KAYRA_LIB_DIR=${KAYRA_LIB_DIR:-/usr/local/lib/kayra}
# shellcheck source=/dev/null
. "$KAYRA_LIB_DIR/action-lib.sh"
export KAYRA_LIB_DIR ACTION_STATE_DIR ACTION_DB ACTION_SYSTEM_SETTINGS ACTION_USER_DB ACTION_OVERRIDES ACTION_USER_SETTINGS ACTION_SOCKET ACTION_SCRIPT_DIR ACTION_USER_SCRIPT_DIR
# shellcheck source=/dev/null
. "$KAYRA_LIB_DIR/i18n.sh"
# shellcheck source=/dev/null
. "$KAYRA_LIB_DIR/keybindings.sh"

declare -n MSG=i18n_ACTIONS

ICON=$(printf '%b' '\U000F06A9')   # md-robot

action_state_init 2>/dev/null || true

watch_on=$(action_setting_bool actions_watch_enabled true)
if [ "$watch_on" != "true" ]; then
    jq -cn '{text:"", tooltip:"", class:"empty"}'
    exit 0
fi

manual_on=$(action_setting_bool actions_manual_enabled true)
if [ "$manual_on" != "true" ]; then
    jq -cn '{text:"", tooltip:"", class:"empty"}'
    exit 0
fi

if action_state_lock 2>/dev/null; then
    action_state_prune_locked || true
    list=$(action_state_read_list 2>/dev/null) || list='{"version":1,"entries":[]}'
    action_state_unlock
else
    list=$(action_state_read_list 2>/dev/null) || list='{"version":1,"entries":[]}'
fi
now=$(date +%s)
count=$(jq -r --argjson now "$now" '
    [.entries[] | select(.expires == 0 or .expires > $now)] | length
' <<<"$list" 2>/dev/null) || count=0

if [ "${count:-0}" -eq 0 ] 2>/dev/null; then
    jq -cn '{text:"", tooltip:"", class:"empty"}'
    exit 0
fi

auto_on=$(action_setting_bool actions_auto_enabled false)
if [ "$auto_on" = "true" ]; then
    auto_state=${MSG[STATUS_ON]}
else
    auto_state=${MSG[STATUS_OFF]}
fi
if [ "$manual_on" = "true" ]; then
    manual_state=${MSG[STATUS_ON]}
else
    manual_state=${MSG[STATUS_OFF]}
fi

combo=$(keybind_get ACTION_MENU 2>/dev/null) || combo=""
if [ -n "$combo" ]; then
    shortcut=$(keybind_display "$combo")
else
    shortcut=${MSG[SHORTCUT_UNASSIGNED]}
fi

tooltip=$(
    i18n_template "${MSG[TOOLTIP_AUTO]}" STATE="$auto_state"
    i18n_template "${MSG[TOOLTIP_MANUAL]}" STATE="$manual_state"
    i18n_template "${MSG[TOOLTIP_SHORTCUT]}" SHORTCUT="$shortcut"
)

jq -cn --arg text "$ICON" --arg tooltip "$tooltip" \
    '{text:$text, tooltip:$tooltip, class:"warning"}'
