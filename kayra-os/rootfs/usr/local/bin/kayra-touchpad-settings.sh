#!/usr/bin/env bash
#
# kayra-touchpad-settings.sh - Touchpad settings menu for Kayra OS.
#
# Opens a fuzzel menu with the touchpad settings. Selecting a row applies one
# change, writes it to ~/.config/sway/input-touchpad.conf and reloads sway.
# The menu is shown again after each change; Esc closes it. Supported values
# are read from the running sway session, so settings that the device does not
# offer are not shown.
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

input_menu_run touchpad TITLE_TOUCHPAD \
    tap \
    tap_button_map \
    natural_scroll \
    dwt \
    dwtp \
    middle_emulation \
    scroll_method \
    scroll_factor \
    scroll_button \
    scroll_button_lock \
    pointer_accel \
    accel_profile \
    left_handed \
    click_method \
    clickfinger_button_map \
    drag \
    drag_lock \
    events
