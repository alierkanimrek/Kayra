#!/usr/bin/env bash
#
# Waybar module script for custom/connection-warning (event-driven / "ip monitor")
#
# Commands used:
#   bash, nmcli, ip, awk, jq
# ---------------------------------------------------------------------------
# Logic:
#   - NetworkManager not running -> warning (TOOLTIP_NM_DOWN).
#   - Connectivity "full" -> no icon.
#   - Connectivity "portal" -> warning with a sign-in hint.
#   - No Wi-Fi device and connectivity not "full" -> warning.
#   - A Wi-Fi device exists -> no icon here; the custom/wifi module shows the
#     Wi-Fi link state, limited connectivity and captive portals. This avoids two
#     warning icons for the same condition.
#
# No fixed interval: the script reports the current state on startup, then
# listens to interface/link/address/route events through "ip monitor". A
# 60-second read timeout is a safety net for connectivity changes that do not
# produce a link event.
#
# Dependencies: NetworkManager (nmcli), iproute2 (ip), jq, awk.

set -uo pipefail
export LC_ALL=C.UTF-8

source /usr/local/lib/kayra/single-instance.sh
single_instance

source /usr/local/lib/kayra/klog.sh
source /usr/local/lib/kayra/i18n.sh
source /usr/local/lib/kayra/network.sh
declare -n MSG=i18n_CONNECTION_CHECK

# Symbols Nerd Font Mono (md-wifi_off) warning glyph.
ICON_WARNING=$(printf '%b' '\U000F05AA')

# Preserve the single-instance cleanup while still removing the PID file and
# child processes on termination.
trap '_si_cleanup; exit 0' TERM INT PIPE

check_and_report() {
    local connectivity iface

    if ! net_nm_running; then
        jq -nc --arg icon "$ICON_WARNING" \
            --arg tooltip "${MSG[TOOLTIP_NM_DOWN]}" \
            '{"text": $icon, "class": "warning", "tooltip": $tooltip}'
        return
    fi

    connectivity=$(net_connectivity_cached)

    if [[ "$connectivity" == "full" ]]; then
        jq -nc '{"text":"", "class":"hidden"}'
        return
    fi

    if [[ "$connectivity" == "portal" ]]; then
        jq -nc --arg icon "$ICON_WARNING" \
            --arg tooltip "${MSG[TOOLTIP_PORTAL]}" \
            '{"text": $icon, "class": "warning", "tooltip": $tooltip}'
        return
    fi

    iface=$(net_wifi_iface)
    if [[ -n "$iface" ]]; then
        # The Wi-Fi module owns the disconnected/limited Wi-Fi presentation.
        jq -nc '{"text":"", "class":"hidden"}'
        return
    fi

    jq -nc --arg icon "$ICON_WARNING" \
        --arg tooltip "$(i18n_template "${MSG[TOOLTIP_NO_INTERNET]}" CONNECTIVITY="$connectivity")" \
        '{"text": $icon, "class": "warning", "tooltip": $tooltip}'
}

# Report the current status once at startup.
log INFO "Connection checker started" >&2
check_and_report

# "ip monitor" produces no output unless the network changes. The read timeout
# lets the connectivity cache be refreshed even when no link event arrives.
ip monitor link address route 2>/dev/null | while true; do
    if IFS= read -r -t 60 _; then
        # Combine bursts of consecutive events into one check.
        while read -r -t 0.5 _; do :; done
    else
        rc=$?
        # A read timeout (>128) means "no event in 60 seconds": refresh anyway.
        # A closed stream (1) or an error means the monitor ended.
        (( rc <= 128 )) && break
    fi

    # Stop when Waybar has closed our stdout.
    printf '' 2>/dev/null || break
    check_and_report
done