#!/bin/bash
#
# network.sh - Kayra OS NetworkManager helper library (source it; do not execute).
#
# Purpose:
#   One place for the nmcli/rfkill parsing that the Wi-Fi menu, the Waybar
#   monitors and the connection checker share. The library keeps the scripts
#   small and makes a state fix apply everywhere at once.
#
# Usage:
#   source /usr/local/lib/kayra/network.sh
#
#   iface=$(net_wifi_iface)                 # active or first Wi-Fi interface
#   state=$(net_wifi_state "$iface")        # connected, disconnected, ...
#   ssid=$(net_wifi_active_ssid "$iface")
#   signal=$(net_wifi_active_signal "$iface")
#   level=$(net_signal_level "$signal")     # 1..4 for the menu icons
#   radio=$(net_wifi_radio)                 # enabled / disabled / unknown
#   block=$(net_rfkill_state)               # none / soft / hard / unknown
#   conn=$(net_connectivity_cached)         # full / limited / portal / none
#   net_wifi_scan "$iface"                  # SSID US SECURITY US SIGNAL US ACTIVE
#   net_wifi_saved                          # PROFILE US SSID
#
# Read-only helpers do not change the system. The net_wifi_connect(),
# net_wifi_disconnect(), net_wifi_forget(), net_wifi_connection_up(),
# net_wifi_radio_on() and net_wifi_radio_off() helpers do change NetworkManager
# state and are only meant to be called from explicit user actions.
#
# The packaged polkit rule 50-kayra-network.rules grants
# org.freedesktop.NetworkManager.settings.modify.system to the local active
# members of the network and kayra-admin groups. Without that rule,
# "connection up/delete/modify" and updates of an existing Wi-Fi profile ask
# for the administrator password.
#
# All nmcli output is parsed in the C.UTF-8 locale, so the English state names
# do not depend on the desktop language.
#
# Commands used: nmcli (NetworkManager), rfkill (util-linux), timeout
#                (coreutils), awk, sort, printf, head.
#
# Return codes:
#   Most "get" helpers return 0 and print a value, or return 1 when the value
#   is missing. net_wifi_scan and net_wifi_saved return 0 even when the list is
#   empty. net_error_classify always returns 0 and prints a class name.
#
# Dependencies:
#   NetworkManager (nmcli), util-linux (rfkill), coreutils (timeout), awk.
#   The caller scripts already provide the base image's jq/fuzzel/pkexec.
#

export LC_ALL=C.UTF-8

# Timeouts are short enough for an interactive menu, but long enough for a
# busy NetworkManager to answer. Override them in a test fixture if needed.
NET_NMCLI_TIMEOUT=${NET_NMCLI_TIMEOUT:-10}
NET_CONNECT_WAIT=${NET_CONNECT_WAIT:-30}
NET_CONNECT_TIMEOUT=${NET_CONNECT_TIMEOUT:-45}

# Prints "running" when NetworkManager is running. Returns 1 otherwise.
net_nm_running() {
    local value

    value=$(timeout "$NET_NMCLI_TIMEOUT" nmcli -t -f RUNNING general 2>/dev/null) || return 1
    [[ "$value" == "running" ]]
}

# Prints all Wi-Fi interface names, one per line.
net_wifi_devices() {
    timeout "$NET_NMCLI_TIMEOUT" nmcli -t --escape no -f DEVICE,TYPE device status 2>/dev/null \
        | awk -F: '$2 == "wifi" { print $1 }'
}

# Prints the interface for the active Wi-Fi connection, or the first Wi-Fi
# interface when none is connected.
net_wifi_iface() {
    local iface state first=""

    while IFS= read -r iface; do
        [[ -n "$iface" ]] || continue
        state=$(net_wifi_state "$iface")

        case "$state" in
            connected*|connecting*)
                printf '%s\n' "$iface"
                return 0
                ;;
        esac

        [[ -z "$first" ]] && first="$iface"
    done < <(net_wifi_devices)

    [[ -n "$first" ]] && printf '%s\n' "$first"
}

# net_wifi_state <iface>
# Prints the state text from "GENERAL.STATE", e.g. connected, connecting
# (getting IP configuration), disconnected, unavailable, unmanaged.
net_wifi_state() {
    local out

    out=$(timeout "$NET_NMCLI_TIMEOUT" nmcli -t -f GENERAL.STATE device show "$1" 2>/dev/null) || return 1
    out=${out#GENERAL.STATE:}

    if [[ "$out" =~ \(([^()]*)\)$ ]]; then
        printf '%s\n' "${BASH_REMATCH[1]}"
        return 0
    fi

    [[ -n "$out" ]] && printf '%s\n' "$out"
}

# net_wifi_active_profile <iface>
# Prints the active connection profile name. Returns 1 when not connected.
net_wifi_active_profile() {
    local out

    out=$(timeout "$NET_NMCLI_TIMEOUT" nmcli -t --escape no -f GENERAL.CONNECTION device show "$1" 2>/dev/null) || return 1
    out=${out#GENERAL.CONNECTION:}

    [[ -n "$out" && "$out" != "--" ]] || return 1
    printf '%s\n' "$out"
}

# net_wifi_profile_ssid <profile>
# Prints the SSID stored in a Wi-Fi connection profile.
net_wifi_profile_ssid() {
    local out

    out=$(timeout "$NET_NMCLI_TIMEOUT" nmcli -t --escape no -f 802-11-wireless.ssid connection show "$1" 2>/dev/null) || return 1
    out=${out#802-11-wireless.ssid:}

    [[ "$out" == "--" ]] && return 1
    printf '%s\n' "$out"
}

# net_wifi_active_ssid <iface>
# Prints the SSID of the active connection. The active profile is the source of
# truth; the scan list is only a fallback, because hidden or out-of-range APs
# may be missing from the scan cache.
net_wifi_active_ssid() {
    local iface="$1" profile ssid row

    if profile=$(net_wifi_active_profile "$iface"); then
        if ssid=$(net_wifi_profile_ssid "$profile"); then
            if [[ -n "$ssid" ]]; then
                printf '%s\n' "$ssid"
                return 0
            fi
        fi
    fi

    row=$(timeout "$NET_NMCLI_TIMEOUT" nmcli -t --escape no -f ACTIVE,SSID device wifi list ifname "$iface" 2>/dev/null) || return 1
    awk -F: '$1 == "yes" {
        ssid = $2;
        for (i = 3; i <= NF; i++) ssid = ssid ":" $i;
        if (ssid != "--") print ssid;
        exit
    }' <<<"$row"
}

# net_wifi_active_signal <iface>
# Prints the signal of the active BSS, 0 when it cannot be read.
net_wifi_active_signal() {
    local iface="$1" signal

    signal=$(timeout "$NET_NMCLI_TIMEOUT" nmcli -t --escape no -f ACTIVE,SIGNAL device wifi list ifname "$iface" 2>/dev/null \
        | awk -F: '$1 == "yes" { print $2; exit }')

    [[ "$signal" =~ ^[0-9]+$ ]] || signal=0
    printf '%s\n' "$signal"
}

# net_wifi_scan <iface>
# Prints one row per SSID, strongest signal first:
#   SSID US SECURITY US SIGNAL US ACTIVE
# US is the ASCII unit separator. Missing values are printed as empty fields;
# "--" from nmcli is normalised to an empty field.
net_wifi_scan() {
    timeout "$NET_NMCLI_TIMEOUT" nmcli -t --escape no -f ACTIVE,SSID,SECURITY,SIGNAL \
        device wifi list ifname "$1" 2>/dev/null \
        | awk -F: 'NF >= 4 {
            active = $1;
            signal = $NF;
            security = $(NF - 1);
            ssid = $2;
            for (i = 3; i < NF - 1; i++) ssid = ssid ":" $i;
            if (ssid == "--") ssid = "";
            if (security == "--") security = "";
            printf "%s\037%s\037%s\037%s\n", ssid, security, signal, active;
        }' \
        | sort -t $'\037' -k4,4r -k3,3nr \
        | awk -F $'\037' '!seen[$1]++'
}

# net_wifi_saved
# Prints saved Wi-Fi profiles as PROFILE US SSID, one per line.
net_wifi_saved() {
    local profile ssid

    while IFS= read -r profile; do
        [[ -n "$profile" ]] || continue
        ssid=$(net_wifi_profile_ssid "$profile" 2>/dev/null || true)
        printf '%s\037%s\n' "$profile" "$ssid"
    done < <(
        timeout "$NET_NMCLI_TIMEOUT" nmcli -t --escape no -f TYPE,NAME connection show 2>/dev/null \
            | awk -F: '$1 == "802-11-wireless" {
                name = $2;
                for (i = 3; i <= NF; i++) name = name ":" $i;
                print name;
            }'
    )
}

# net_wifi_profile_for_ssid <ssid>
# Prints the saved profile that belongs to the SSID, or returns 1.
net_wifi_profile_for_ssid() {
    local wanted="$1" profile ssid

    while IFS=$'\037' read -r profile ssid; do
        [[ -n "$profile" && "$ssid" == "$wanted" ]] || continue
        printf '%s\n' "$profile"
        return 0
    done < <(net_wifi_saved)

    return 1
}

# net_signal_level <signal>
# Prints 1..4 for the menu signal icons.
net_signal_level() {
    local signal="${1:-0}"

    [[ "$signal" =~ ^[0-9]+$ ]] || signal=0
    if   (( signal >= 75 )); then echo 4
    elif (( signal >= 50 )); then echo 3
    elif (( signal >= 25 )); then echo 2
    else                          echo 1
    fi
}

# net_wifi_security_kind <security>
# Prints open, owe, enterprise or psk.
net_wifi_security_kind() {
    local security="${1:-}"

    [[ "$security" == "--" ]] && security=""

    case "$security" in
        "")                         echo open ;;
        *OWE*)                      echo owe ;;
        *802.1X*|*EAP*)             echo enterprise ;;
        *)                          echo psk ;;
    esac
}

# net_wifi_radio
# Prints enabled, disabled or unknown.
net_wifi_radio() {
    local value

    value=$(timeout "$NET_NMCLI_TIMEOUT" nmcli radio wifi 2>/dev/null) || {
        echo unknown
        return 0
    }

    case "$value" in
        enabled|disabled) printf '%s\n' "$value" ;;
        *)                echo unknown ;;
    esac
}

# net_rfkill_state
# Prints none, soft, hard or unknown. Hard block wins over soft block.
net_rfkill_state() {
    local out

    out=$(timeout 5 rfkill --noheadings --output TYPE,SOFT,HARD list 2>/dev/null) || {
        echo unknown
        return 0
    }

    awk '
        $1 == "wlan" || $1 == "wifi" {
            if ($3 == "blocked") hard = 1;
            else if ($2 == "blocked") soft = 1;
        }
        END {
            if (hard) print "hard";
            else if (soft) print "soft";
            else print "none";
        }
    ' <<<"$out"
}

# net_connectivity_cached
# Prints the NetworkManager connectivity cache: full, limited, portal, none,
# unknown. This does not start an HTTP check, so it is safe for monitors.
net_connectivity_cached() {
    local value

    value=$(timeout "$NET_NMCLI_TIMEOUT" nmcli -t -f CONNECTIVITY general 2>/dev/null) || {
        echo unknown
        return 0
    }

    case "$value" in
        full|limited|portal|none) printf '%s\n' "$value" ;;
        *)                        echo unknown ;;
    esac
}

# net_connectivity_check
# Runs NetworkManager's connectivity check with a timeout and prints the same
# values as net_connectivity_cached. Use this from an explicit refresh only.
net_connectivity_check() {
    local value

    value=$(timeout 8 nmcli networking connectivity check 2>/dev/null) || {
        echo unknown
        return 0
    }

    case "$value" in
        full|limited|portal|none) printf '%s\n' "$value" ;;
        *)                        echo unknown ;;
    esac
}

# net_ip_address <iface> <field>
# field is IP4.ADDRESS or IP6.ADDRESS. Prints the first address without the
# CIDR suffix, or returns 1 when the interface has no address.
net_ip_address() {
    local iface="$1" field="$2" line address

    line=$(timeout "$NET_NMCLI_TIMEOUT" nmcli -t --escape no -f "$field" device show "$iface" 2>/dev/null \
        | head -n1) || return 1
    [[ -n "$line" ]] || return 1

    address=${line#*:}
    address=${address%%/*}
    [[ -n "$address" && "$address" != "--" ]] || return 1
    printf '%s\n' "$address"
}

# net_wifi_connect <iface> <ssid> [password] [hidden]
# Prints the nmcli output (including an error) and returns nmcli's status.
#
# The PSK is given to nmcli with its "password" argument. Do not replace this
# with "nmcli --ask": in a normal desktop session that path asks for the
# polkit/system password instead of the Wi-Fi secret and fails with
# "settings.modify.system / Insufficient privileges". The secret is never
# written to the log; its short-lived presence in argv is the cost of the
# nmcli interface.
net_wifi_connect() {
    local iface="$1" ssid="$2" password="${3:-}" hidden="${4:-no}"
    local -a args=(--wait "$NET_CONNECT_WAIT" device wifi connect "$ssid")

    [[ -n "$password" ]] && args+=(password "$password")
    args+=(ifname "$iface")
    [[ "$hidden" == "yes" ]] && args+=(hidden yes)

    timeout "$NET_CONNECT_TIMEOUT" nmcli "${args[@]}" 2>&1
}

# net_wifi_connection_up <profile>
# Brings up an existing saved profile. Prints nmcli output. The packaged
# polkit rule authorises this for local active network/kayra-admin members.
net_wifi_connection_up() {
    timeout "$NET_CONNECT_TIMEOUT" nmcli --wait "$NET_CONNECT_WAIT" connection up "$1" 2>&1
}

# net_wifi_disconnect <iface>
# Disconnects the interface. Prints nmcli output.
net_wifi_disconnect() {
    timeout "$NET_NMCLI_TIMEOUT" nmcli device disconnect "$1" 2>&1
}

# net_wifi_forget <profile>
# Deletes a saved profile. Prints nmcli output.
net_wifi_forget() {
    timeout "$NET_NMCLI_TIMEOUT" nmcli connection delete "$1" 2>&1
}

# net_wifi_radio_on / net_wifi_radio_off
# Switch the Wi-Fi radio. Prints nmcli output.
net_wifi_radio_on() {
    timeout "$NET_NMCLI_TIMEOUT" nmcli radio wifi on 2>&1
}

net_wifi_radio_off() {
    timeout "$NET_NMCLI_TIMEOUT" nmcli radio wifi off 2>&1
}

# net_error_classify <nmcli-output>
# Prints one of: secret, auth, blocked, timeout, nm-down, unavailable,
# enterprise, unknown. The caller decides which translated message to show.
net_error_classify() {
    local err="${1,,}"

    case "$err" in
        *"802.1x"*|*"eap"*|*"enterprise"*)
            echo enterprise ;;
        *"secrets were required"*|*"no secrets"*|*"802-11-wireless-security.psk"*|*"wrong password"*|*"invalid password"*|*"authentication"*)
            echo secret ;;
        *"not authorized"*|*"authorization"*|*"permission denied"*|*"access denied"*|*"insufficient privilege"*|*"insufficient privileges"*)
            echo auth ;;
        *"rfkill"*|*"blocked"*)
            echo blocked ;;
        *"timeout"*|*"timed out"*)
            echo timeout ;;
        *"networkmanager is not running"*|*"networkmanager is not available"*|*"not running"*)
            echo nm-down ;;
        *"is not available"*|*"not available"*|*"strictly unmanaged"*|*"unmanaged"*)
            echo unavailable ;;
        *)
            echo unknown ;;
    esac
}