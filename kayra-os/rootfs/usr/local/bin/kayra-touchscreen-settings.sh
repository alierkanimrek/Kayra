#!/usr/bin/env bash
#
# kayra-touchscreen-settings.sh - Touchscreen settings menu for Kayra OS.
#
# Opens a fuzzel menu with the touchscreen settings. Selecting a row applies
# one change, writes it to ~/.config/sway/input-touch.conf and reloads sway.
# The menu is shown again after each change; Esc closes it. The output list
# comes from the running sway session.
#
# Part of the "Touch & Mouse" menu (kayra-input-settings.sh).
#
# Used commands: fuzzel, pkill, awk, jq, swaymsg (via input-conf.sh)
# Used libraries: i18n.sh, klog.sh, notify.sh, input-conf.sh, input-menu.sh
#

set -uo pipefail
export LC_ALL=C.UTF-8

source /usr/local/lib/kayra/i18n.sh
declare -n MSG=i18n_INPUT_SETTINGS

source /usr/local/lib/kayra/klog.sh
source /usr/local/lib/kayra/notify.sh
source /usr/local/lib/kayra/input-conf.sh
source /usr/local/lib/kayra/input-menu.sh

input_conf_ensure

input_menu_run touch TITLE_TOUCHSCREEN \
    map_to_output \
    rotation_angle \
    events
