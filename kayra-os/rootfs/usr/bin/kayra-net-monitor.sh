#!/usr/bin/env bash
#
# Network Monitor Script - Waybar custom module for network device monitoring.
#
# Monitors Ethernet, VPN and other (virtual/docker/veth etc.) network
# interfaces. Wireless (wl*), cellular (ww*, usb* etc.) and loopback interfaces
# are not handled by this script; the custom/wifi module owns Wi-Fi.
#
# Usage:
#   kayra-net-monitor.sh --ethernet "en*,eth*" \
#       --vpn "tun*,tap*,wg*,ppp*" \
#       --other "docker*,veth*,br-*,virbr*"
#
# Patterns can contain multiple shell globs separated by commas.
#
# Commands used:
#   bash, ip, jq, awk, sed, sleep
#
# Dependencies:
#   iproute2 (ip), jq, awk, sed.
#
# The module is hidden with the "hidden" class when no matching interface has
# an address. A virtual interface alone does not make the physical network
# "connected"; it is reported with the muted "other" class.

set -uo pipefail
export LC_ALL=C.UTF-8

source /usr/lib/kayra/single-instance.sh
single_instance

source /usr/lib/kayra/klog.sh
source /usr/lib/kayra/i18n.sh
declare -n MSG=i18n_NET_MONITOR

# Keep the single-instance cleanup intact.
trap '_si_cleanup; exit 0' TERM INT PIPE

ETH_PATTERNS=""
OTHER_PATTERNS=""
VPN_PATTERNS=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --ethernet|-e)
            ETH_PATTERNS="${2:-}"
            shift 2
            ;;
        --other|-o)
            OTHER_PATTERNS="${2:-}"
            shift 2
            ;;
        --vpn|-v)
            VPN_PATTERNS="${2:-}"
            shift 2
            ;;
        *)
            echo "$(i18n_template "${MSG[UNKNOWN_PARAMETER]}" PARAM="$1")" >&2
            exit 1
            ;;
    esac
done

if [[ -z "$ETH_PATTERNS" && -z "$OTHER_PATTERNS" && -z "$VPN_PATTERNS" ]]; then
    echo "$(i18n_template "${MSG[USAGE_ERROR]}" SCRIPT="$0")" >&2
    exit 1
fi

# Symbols Nerd Font Mono (MDI) codepoints used by the Waybar module.
ETH_ICON=$(printf '%b' '\U000F0317')     # md-lan
OTHER_ICON=$(printf '%b' '\U000F062C')   # md-source_branch
VPN_ICON=$(printf '%b' '\U000F0582')     # md-vpn

# Convert comma-separated glob list (e.g. "docker*,veth*") to ERE alternation
# (e.g. "^docker.*$|^veth.*$"). jq's test() function (Oniguruma) supports this.
glob_list_to_ere() {
    local list="$1"
    local IFS=','
    local -a arr
    local ere="" pat rex

    read -r -a arr <<< "$list"
    for pat in "${arr[@]}"; do
        [[ -z "$pat" ]] && continue
        rex=$(printf '%s' "$pat" | sed -e 's/[.[\^$(){}|+]/\\&/g' -e 's/\*/.*/g' -e 's/\?/./g')
        [[ -n "$ere" ]] && ere+="|"
        ere+="^${rex}\$"
    done

    printf '%s' "$ere"
}

ETH_ERE=$(glob_list_to_ere "$ETH_PATTERNS")
OTHER_ERE=$(glob_list_to_ere "$OTHER_PATTERNS")
VPN_ERE=$(glob_list_to_ere "$VPN_PATTERNS")

# Build and print the Waybar JSON in one jq call.
emit_state() {
    local json output

    if ! json=$(ip -j addr show 2>/dev/null); then
        log ERROR "Could not read network interfaces with ip" >&2
        return
    fi

    if ! output=$(printf '%s' "$json" | jq -c \
        --arg eth_re "$ETH_ERE" \
        --arg other_re "$OTHER_ERE" \
        --arg vpn_re "$VPN_ERE" \
        --arg eth_icon "$ETH_ICON" \
        --arg other_icon "$OTHER_ICON" \
        --arg vpn_icon "$VPN_ICON" \
        --arg label_eth "$(i18n_template "${MSG[LABEL_ETHERNET]}")" \
        --arg label_other "$(i18n_template "${MSG[LABEL_OTHER]}")" \
        --arg label_vpn "$(i18n_template "${MSG[LABEL_VPN]}")" '
        def classify(name):
            if ($vpn_re != "" and (name | test($vpn_re))) then "vpn"
            elif ($eth_re != "" and (name | test($eth_re))) then "eth"
            elif ($other_re != "" and (name | test($other_re))) then "other"
            else null end;

        def addresses:
            (.addr_info // []) as $a
            | {
                ip4: ($a | map(select(.family == "inet")) | (.[0].local // "")),
                ip6: ($a | map(select(.family == "inet6")) | (.[0].local // ""))
              };

        [ .[] | {
            name: .ifname,
            ip4: addresses.ip4,
            ip6: addresses.ip6,
            cls: classify(.ifname)
          } ]
        | map(select(.cls != null))
        | (map(select(.cls == "eth")))   as $eth
        | (map(select(.cls == "other"))) as $other
        | (map(select(.cls == "vpn")))   as $vpn
        | ($eth   | any(.ip4 != "" or .ip6 != "")) as $has_eth
        | ($other | any(.ip4 != "" or .ip6 != "")) as $has_other
        | ($vpn   | any(.ip4 != "" or .ip6 != "")) as $has_vpn
        | ($eth   | map(if (.ip4 != "" or .ip6 != "") then .name + " : " + ([.ip4, .ip6] | map(select(. != "")) | join(", ")) else .name end)) as $eth_lines
        | ($other | map(if (.ip4 != "" or .ip6 != "") then .name + " : " + ([.ip4, .ip6] | map(select(. != "")) | join(", ")) else .name end)) as $other_lines
        | ($vpn   | map(if (.ip4 != "" or .ip6 != "") then .name + " : " + ([.ip4, .ip6] | map(select(. != "")) | join(", ")) else .name end)) as $vpn_lines
        | ([ (if $has_eth   then $eth_icon   else empty end),
             (if $has_vpn   then $vpn_icon   else empty end),
             (if $has_other then $other_icon else empty end) ] | join(" ")) as $text
        | ([ (if ($eth_lines   | length) > 0 then $label_eth + "\n" + ($eth_lines   | join("\n")) else empty end),
             (if ($vpn_lines   | length) > 0 then $label_vpn + "\n" + ($vpn_lines   | join("\n")) else empty end),
             (if ($other_lines | length) > 0 then $label_other + "\n" + ($other_lines | join("\n")) else empty end) ]
           | join("\n\n")) as $tooltip
        | if (($eth_lines | length) == 0 and
              ($vpn_lines | length) == 0 and
              ($other_lines | length) == 0)
          then { text: "", tooltip: "", class: "hidden", alt: "hidden" }
          else {
              text: $text,
              tooltip: $tooltip,
              class: (if ($has_eth or $has_vpn) then "connected"
                      elif $has_other then "other"
                      else "disconnected" end),
              alt:   (if ($has_eth or $has_vpn) then "connected"
                      elif $has_other then "other"
                      else "disconnected" end)
          } end
        ' 2>/dev/null); then
        log ERROR "Could not build the network module JSON" >&2
        return
    fi
    printf '%s\n' "$output" 2>/dev/null || true
}

# Report current state once at startup.
emit_state

# Persistent monitoring: use "ip monitor" only as a trigger, no content parsing.
# Each event triggers a fresh emit_state call.
ip monitor address link 2>/dev/null | while read -r _; do
    # Dampen bursts of consecutive events.
    sleep 0.3
    while read -r -t 0.1 _; do :; done
    emit_state
done