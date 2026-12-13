#!/usr/bin/env bash
#
# kayra-print-scan-menu.sh - Printing and scanning submenu for the system menu.
#
# Purpose:
#   Put one small level between the system menu and the print/scan tools:
#     - Manage Printers: CUPS printer management (system-config-printer)
#     - Scan: document scanning with simple-scan
#
#   Network scanning uses the SANE backends, including sane-airscan for
#   eSCL/AirScan and WSD devices. IPP-over-USB devices are provided by the
#   ipp-usb service.
#
# Usage:
#   kayra-print-scan-menu.sh   (kayra-system-menu.sh "PRINTING" entry)
#
# Commands used: fuzzel, pkill, swaymsg, system-config-printer, simple-scan,
#                xdg-open, mkdir, log (via klog.sh), fuzzel labels (via i18n.sh)
#
# Dependencies: fuzzel, system-config-printer, simple-scan, sane,
#               sane-airscan, ipp-usb, xdg-utils, xdg-dirs.sh (all in
#               kayra-os/packages.txt or shipped by the Kayra overlay).
#
# Design:
#   This is a short fixed menu, so --minimal-lines and --hide-prompt are used.

set -uo pipefail
export LC_ALL=C.UTF-8

source /usr/local/lib/kayra/i18n.sh
source /usr/local/lib/kayra/klog.sh
source /usr/local/lib/kayra/kayra-lib.sh
source /usr/local/lib/kayra/xdg-dirs.sh
declare -n MSG=i18n_PRINT_SCAN_MENU

# Symbols Nerd Font Mono (MDI) codepoints used in the menu entries.
ICON_PRINT=$(printf '%b' '\U000F042A')   # print
ICON_SCAN=$(printf '%b' '\U000F06AB')    # scanner
ICON_FOLDER=$(printf '%b' '\U000F024B')  # folder

declare -a LINES=(
    "$ICON_PRINT  ${MSG[ITEM_PRINTERS]}"
    "$ICON_SCAN  ${MSG[ITEM_SCAN]}"
    "$ICON_FOLDER  ${MSG[ITEM_OPEN_FOLDER]}"
)

pkill -x fuzzel 2>/dev/null || true; [[ ${KAYRA_MOVE_POINTER:-0} == 1 ]] && swaymsg seat - cursor move 0 50 >/dev/null 2>&1 || true

MAX_WIDTH=$(printf '%s\n' "${LINES[@]}" | menu_width_stdin "" 1)
SELECTION=$(printf '%s\n' "${LINES[@]}" \
    | fuzzel --dmenu --anchor=top-right --log-no-syslog --minimal-lines --hide-prompt \
        --width="$MAX_WIDTH")
unset KAYRA_MOVE_POINTER

[[ -n "$SELECTION" ]] || exit 0

case "$SELECTION" in
    "$ICON_PRINT  ${MSG[ITEM_PRINTERS]}")
        log INFO "Print/scan menu: opening printer management" >&2
        "/usr/bin/system-config-printer" &
        ;;
    "$ICON_SCAN  ${MSG[ITEM_SCAN]}")
        log INFO "Print/scan menu: opening simple-scan" >&2
        "/usr/bin/simple-scan" &
        ;;
    "$ICON_FOLDER  ${MSG[ITEM_OPEN_FOLDER]}")
        dir=$(xdg_dir DOCUMENTS)
        log INFO "Print/scan menu: opening the PDF folder" >&2
        mkdir -p -- "$dir" 2>/dev/null || true
        xdg-open "$dir" >/dev/null 2>&1 &
        ;;
esac
