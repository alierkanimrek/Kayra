#!/usr/bin/env bash
#
# Wi-Fi Monitor - Waybar status producer for the "custom/wifi" module.
#
# Commands used:
#   bash, nmcli, ip, awk, jq, date, sleep, mkdir, rm
#
# Behavior:
#   - NetworkManager not running: warning icon and "blocked" class.
#   - No Wi-Fi device: empty output with the "hidden" class.
#   - Wi-Fi radio off: warning icon and "off" class.
#   - Wi-Fi blocked by rfkill: warning icon and "blocked" class.
#   - Device present but not connected: warning icon and "disconnected" class.
#   - Connected: signal-strength icon, "connected" class. A limited or captive
#     portal connection uses "limited" or "portal" so the user can see that the
#     link is up but the internet is not usable.
#   - While the Wi-Fi menu is scanning, a sync icon and the "busy" class show
#     that the menu is working; the flag expires after 30 seconds.
#
# Monitoring:
#   - "ip monitor link address" refreshes after link or address changes.
#   - "nmcli monitor" refreshes after NetworkManager connection changes.
#   - A periodic refresh runs every 15 seconds because signal-strength changes
#     do not always produce a link, address or connection event.
#
# Dependencies: NetworkManager (nmcli), jq, iproute2 (ip monitor), awk.

set -uo pipefail
export LC_ALL=C.UTF-8

source /usr/local/lib/kayra/single-instance.sh
single_instance

source /usr/local/lib/kayra/klog.sh
source /usr/local/lib/kayra/i18n.sh
source /usr/local/lib/kayra/network.sh
declare -n MSG=i18n_WIFI_MONITOR

# Symbols Nerd Font Mono (MDI) codepoints used by the Waybar module.
ICON_WARN=$(printf '%b' '\U000F05AA')   # md-wifi_off
ICON_L1=$(printf '%b' '\U000F091F')     # md-wifi_strength_1
ICON_L2=$(printf '%b' '\U000F0922')     # md-wifi_strength_2
ICON_L3=$(printf '%b' '\U000F0925')     # md-wifi_strength_3
ICON_L4=$(printf '%b' '\U000F0928')     # md-wifi_strength_4
ICON_ALERT=$(printf '%b' '\U000F092B')  # md-wifi_strength_alert_outline
ICON_BUSY=$(printf '%b' '\U000F04E6')   # md-sync

RUN_DIR="${XDG_RUNTIME_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}}/wifi-monitor"
WATCH_FLAG="$RUN_DIR/event"
MENU_BUSY_FLAG="$RUN_DIR/menu-busy"
MENU_BUSY_MAX_AGE=30
LAST_STATUS=""
LAST_REFRESH=0

for required_command in nmcli ip awk; do
    if ! command -v "$required_command" >/dev/null 2>&1; then
        log ERROR "Required command not found: $required_command" >&2
        exit 1
    fi
done

mkdir -p "$RUN_DIR"
rm -f "$WATCH_FLAG"

# Keep the single-instance cleanup and remove the event flag on exit.
trap '_si_cleanup; rm -f "$WATCH_FLAG"' EXIT

# Prints the localized description of a non-connected device state.
state_label() {
    case "$1" in
        connecting*)  printf '%s\n' "${MSG[STATE_CONNECTING]}" ;;
        unavailable)  printf '%s\n' "${MSG[STATE_UNAVAILABLE]}" ;;
        unmanaged)    printf '%s\n' "${MSG[STATE_UNMANAGED]}" ;;
        *)            printf '%s\n' "${MSG[STATE_DISCONNECTED]}" ;;
    esac
}

# Returns 0 while the Wi-Fi menu is scanning. The menu writes the start time;
# a stale flag is removed so a crashed menu cannot leave the icon spinning
# forever.
menu_busy() {
    local started now

    [[ -f "$MENU_BUSY_FLAG" ]] || return 1
    started=$(<"$MENU_BUSY_FLAG")
    now=$(date +%s)

    if [[ "$started" =~ ^[0-9]+$ ]] && (( now - started <= MENU_BUSY_MAX_AGE )); then
        return 0
    fi

    rm -f "$MENU_BUSY_FLAG"
    return 1
}

# Prints the localized internet state for the tooltip.
internet_label() {
    case "$1" in
        full)    printf '%s\n' "${MSG[INTERNET_FULL]}" ;;
        limited) printf '%s\n' "${MSG[INTERNET_LIMITED]}" ;;
        portal)  printf '%s\n' "${MSG[INTERNET_PORTAL]}" ;;
        none)    printf '%s\n' "${MSG[INTERNET_NONE]}" ;;
        *)       printf '%s\n' "${MSG[INTERNET_UNKNOWN]}" ;;
    esac
}

emit_state() {
    local iface state radio block profile ssid signal ip4 ip6 connectivity
    local icon status tooltip class internet state_text level weak

    if menu_busy; then
        status="menu-scan"
        if [[ "$LAST_STATUS" != "$status" ]]; then
            log INFO "Wi-Fi status changed: menu is scanning" >&2
            LAST_STATUS="$status"
        fi
        jq -nc --arg icon "$ICON_BUSY" --arg tooltip "${MSG[MENU_SCANNING]}" \
            '{"text": $icon, "tooltip": $tooltip, "class": "busy"}'
        return
    fi

    if ! net_nm_running; then
        status="nm-down"
        if [[ "$LAST_STATUS" != "$status" ]]; then
            log INFO "Wi-Fi status changed: NetworkManager is not running" >&2
            LAST_STATUS="$status"
        fi
        jq -nc --arg icon "$ICON_WARN" --arg tooltip "${MSG[NM_NOT_RUNNING]}" \
            '{"text": $icon, "tooltip": $tooltip, "class": "blocked"}'
        return
    fi

    iface=$(net_wifi_iface)
    if [[ -z "$iface" ]]; then
        status="no-device"
        if [[ "$LAST_STATUS" != "$status" ]]; then
            log INFO "Wi-Fi status changed: no Wi-Fi device" >&2
            LAST_STATUS="$status"
        fi
        jq -nc '{"text":"", "tooltip":"", "class":"hidden"}'
        return
    fi

    block=$(net_rfkill_state)
    if [[ "$block" == "hard" ]]; then
        status="$iface:hard-blocked"
        if [[ "$LAST_STATUS" != "$status" ]]; then
            log INFO "Wi-Fi status changed: $iface is hard blocked" >&2
            LAST_STATUS="$status"
        fi
        jq -nc --arg icon "$ICON_WARN" --arg tooltip "${MSG[WIFI_BLOCKED_HARD]}" \
            '{"text": $icon, "tooltip": $tooltip, "class": "blocked"}'
        return
    fi

    radio=$(net_wifi_radio)
    if [[ "$radio" != "enabled" ]]; then
        status="$iface:off"
        if [[ "$LAST_STATUS" != "$status" ]]; then
            log INFO "Wi-Fi status changed: $iface radio is $radio" >&2
            LAST_STATUS="$status"
        fi
        jq -nc --arg icon "$ICON_WARN" --arg tooltip "${MSG[WIFI_OFF]}" \
            '{"text": $icon, "tooltip": $tooltip, "class": "off"}'
        return
    fi

    if [[ "$block" == "soft" ]]; then
        status="$iface:soft-blocked"
        if [[ "$LAST_STATUS" != "$status" ]]; then
            log INFO "Wi-Fi status changed: $iface is soft blocked" >&2
            LAST_STATUS="$status"
        fi
        jq -nc --arg icon "$ICON_WARN" --arg tooltip "${MSG[WIFI_BLOCKED_SOFT]}" \
            '{"text": $icon, "tooltip": $tooltip, "class": "blocked"}'
        return
    fi

    state=$(net_wifi_state "$iface")
    if [[ "$state" != connected* ]]; then
        status="$iface:$state"
        if [[ "$LAST_STATUS" != "$status" ]]; then
            log INFO "Wi-Fi status changed: $iface is ${state:-unknown}" >&2
            LAST_STATUS="$status"
        fi

        state_text=$(state_label "$state")
        jq -nc --arg icon "$ICON_WARN" \
            --arg tooltip "$(i18n_template "${MSG[DEVICE_DISCONNECTED]}" DEVICE="$iface" STATE="$state_text")" \
            '{"text": $icon, "tooltip": $tooltip, "class": "disconnected"}'
        return
    fi

    profile=$(net_wifi_active_profile "$iface" 2>/dev/null || true)
    ssid=$(net_wifi_active_ssid "$iface" 2>/dev/null || true)
    signal=$(net_wifi_active_signal "$iface")
    ip4=$(net_ip_address "$iface" IP4.ADDRESS 2>/dev/null || true)
    ip6=$(net_ip_address "$iface" IP6.ADDRESS 2>/dev/null || true)
    connectivity=$(net_connectivity_cached)

    [[ -n "$ssid" ]] || ssid="-"
    [[ -n "$ip4" ]] || ip4="-"
    [[ -n "$ip6" ]] || ip6="-"

    level=$(net_signal_level "$signal")
    case "$level" in
        4) icon="$ICON_L4" ;;
        3) icon="$ICON_L3" ;;
        2) icon="$ICON_L2" ;;
        *) icon="$ICON_L1" ;;
    esac

    weak=""
    case "$connectivity" in
        portal)          class="portal"; icon="$ICON_ALERT" ;;
        limited|none)    class="limited"; icon="$ICON_ALERT" ;;
        *)               class="connected"; (( level == 1 )) && weak="weak" ;;
    esac

    internet=$(internet_label "$connectivity")
    status="$iface:connected:$connectivity"
    if [[ "$LAST_STATUS" != "$status" ]]; then
        log INFO "Wi-Fi status changed: $iface is connected (internet: $connectivity)" >&2
        LAST_STATUS="$status"
    fi

    tooltip=$(i18n_template "${MSG[DEVICE_CONNECTED]}" \
        DEVICE="$iface" PROFILE="${profile:--}" SSID="$ssid" \
        IP="$ip4" IP6="$ip6" SIGNAL="$signal" INTERNET="$internet")

    jq -nc --arg icon "$icon" --arg tooltip "$tooltip" --arg class "$class" \
        --arg weak "$weak" \
        '{text: $icon, tooltip: $tooltip,
          class: (if $weak == "" then $class else [$class, $weak] end)}'
}

# The monitor output is consumed by awk and used only as an event flag.
ip monitor link address 2>/dev/null \
    | awk -v flag="$WATCH_FLAG" '{ print > flag; close(flag) }' &

# NetworkManager emits a line for every connection state change. It closes the
# gap between link/address events and Wi-Fi association or roaming changes.
nmcli monitor 2>/dev/null \
    | while IFS= read -r _; do printf 'x\n' > "$WATCH_FLAG"; done &

log INFO "Wi-Fi monitor started" >&2
emit_state
LAST_REFRESH=$SECONDS

while true; do
    sleep 1

    if [[ -s "$WATCH_FLAG" ]]; then
        rm -f "$WATCH_FLAG"
        emit_state
        LAST_REFRESH=$SECONDS
    elif (( SECONDS - LAST_REFRESH >= 15 )); then
        emit_state
        LAST_REFRESH=$SECONDS
    fi
done