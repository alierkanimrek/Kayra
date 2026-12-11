#!/usr/bin/env bash
#
# kayra-network-menu.sh - Network submenu for the Kayra system menu and Waybar.
#
# Purpose:
#   Put one small level between the system menu and the network tools:
#     - Wi-Fi networks: scan, connect, disconnect, radio on/off, hidden network
#     - Saved networks: connect or forget a stored Wi-Fi profile
#     - Network connections: NetworkManager's editor for Ethernet, VPN, proxy,
#       static IP/DNS and enterprise (802.1X) connections
#
# Usage:
#   kayra-network-menu.sh
#
# Commands used:
#   bash, fuzzel, awk, pkill, swaymsg, setsid, notify-send (through notify.sh)
#
# Dependencies:
#   fuzzel, network-manager-applet (nm-connection-editor), libnotify optional.
#
# Design:
#   This is a short fixed menu, so --minimal-lines and --hide-prompt are used.
#   The longer, variable lists (Wi-Fi scan and saved networks) stay in
#   kayra-wifi-menu.sh, which follows the variable-list fuzzel rules.

set -uo pipefail
export LC_ALL=C.UTF-8

source /usr/local/lib/kayra/i18n.sh
source /usr/local/lib/kayra/klog.sh
source /usr/local/lib/kayra/notify.sh
declare -n MSG=i18n_NETWORK_MENU

# Symbols Nerd Font Mono (MDI) codepoints used in the menu entries.
ICON_WIFI=$(printf '%b' '\U000F0928')
ICON_SAVED=$(printf '%b' '\U000F0193')
ICON_EDITOR=$(printf '%b' '\U000F1616')

declare -a LINES=(
    "$ICON_WIFI  ${MSG[ITEM_WIFI]}"
    "$ICON_SAVED  ${MSG[ITEM_SAVED]}"
    "$ICON_EDITOR  ${MSG[ITEM_EDITOR]}"
)

pkill -x fuzzel 2>/dev/null || true; [[ ${KAYRA_MOVE_POINTER:-0} == 1 ]] && swaymsg seat - cursor move 0 50 >/dev/null 2>&1 || true

MAX_WIDTH=$(printf '%s\n' "${LINES[@]}" | awk '{ n = length($0) + 2; if (n > m) m = n } END { print m+0 }')
SELECTION=$(printf '%s\n' "${LINES[@]}" \
    | fuzzel --dmenu --anchor=top-right --log-no-syslog --minimal-lines --hide-prompt \
        --width="$MAX_WIDTH")
unset KAYRA_MOVE_POINTER

[[ -n "$SELECTION" ]] || exit 0

case "$SELECTION" in
    "$ICON_WIFI  ${MSG[ITEM_WIFI]}")
        log INFO "Network menu: opening Wi-Fi menu" >&2
        "/usr/local/bin/kayra-wifi-menu.sh" &
        ;;
    "$ICON_SAVED  ${MSG[ITEM_SAVED]}")
        log INFO "Network menu: opening saved networks" >&2
        "/usr/local/bin/kayra-wifi-menu.sh" saved &
        ;;
    "$ICON_EDITOR  ${MSG[ITEM_EDITOR]}")
        if ! command -v nm-connection-editor >/dev/null 2>&1; then
            log ERROR "nm-connection-editor not found" >&2
            notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_EDITOR_MISSING]}"
            exit 1
        fi
        log INFO "Network menu: opening NetworkManager connections" >&2
        setsid nm-connection-editor >/dev/null 2>&1 &
        ;;
esac