#!/usr/bin/env bash
#
# Wi-Fi Menu - Click behavior for the "custom/wifi" Waybar module.
#
# The menu lists nearby networks and allows the user to:
#   - turn the Wi-Fi radio on/off (or unblock it when rfkill allows it)
#   - connect to an open, WPA/WPA2/WPA3, OWE or hidden network
#   - disconnect the active network
#   - manage saved networks (connect or forget)
#   - open NetworkManager's connection editor for enterprise and advanced
#     settings
#
# Usage:
#   kayra-wifi-menu.sh          # full Wi-Fi menu
#   kayra-wifi-menu.sh saved    # saved Wi-Fi networks only (network submenu)
#
# Commands used:
#   bash, nmcli, rfkill, fuzzel, date, mkdir, rm, pkill, swaymsg, timeout, setsid,
#   notify-send (through notify.sh)
#
# Dependencies:
#   NetworkManager (nmcli), util-linux (rfkill), fuzzel, libnotify optional.
#
# Design:
#   - Read-only state comes from /usr/local/lib/kayra/network.sh.
#   - The network and saved-network lists are variable length, so fuzzel keeps
#     its default height. Their prompt/search line is hidden; keyboard input
#     still filters the list. Short fixed submenus keep --minimal-lines.
#   - Passwords are never written to the log. nmcli receives the Wi-Fi secret
#     through its "password" argument; --ask is not used because it asks for
#     the polkit/system password in a desktop session and fails.
#   - While scanning, a timestamp flag in the wifi-monitor runtime directory
#     makes the Waybar icon show a busy state.

set -uo pipefail
export LC_ALL=C.UTF-8

source /usr/local/lib/kayra/i18n.sh
source /usr/local/lib/kayra/klog.sh
source /usr/local/lib/kayra/notify.sh
source /usr/local/lib/kayra/network.sh
declare -n MSG=i18n_WIFI_MENU

# Material Symbols codepoints used in the menu entries.
ICON_L1=$(printf '%b' '\U0000EBE4')
ICON_L2=$(printf '%b' '\U0000EBD6')
ICON_L3=$(printf '%b' '\U0000EBE1')
ICON_L4=$(printf '%b' '\U0000E1D8')
ICON_LOCK=$(printf '%b' '\U0000E73C')
ICON_CHECK=$(printf '%b' '\U0000E5CA')
ICON_WARN=$(printf '%b' '\U0000E1DA')
ICON_POWER=$(printf '%b' '\U0000E8AC')
ICON_REFRESH=$(printf '%b' '\U0000E5D5')
ICON_SETTINGS=$(printf '%b' '\U0000E8B8')
ICON_HIDDEN=$(printf '%b' '\U0000E8F5')
ICON_SAVED=$(printf '%b' '\U0000E161')
ICON_DELETE=$(printf '%b' '\U0000E872')
ICON_BACK=$(printf '%b' '\U0000E5C4')

# Every Material Symbols glyph used in a label. The width helper below counts
# each of them as three character cells, because they are rendered wider than
# ordinary text. This also covers labels with several icons (for example the
# active network row with signal, lock and check icons).
declare -a ICON_GLYPHS=(
    "$ICON_L1" "$ICON_L2" "$ICON_L3" "$ICON_L4"
    "$ICON_LOCK" "$ICON_CHECK" "$ICON_WARN" "$ICON_POWER"
    "$ICON_REFRESH" "$ICON_SETTINGS" "$ICON_HIDDEN"
    "$ICON_SAVED" "$ICON_DELETE" "$ICON_BACK"
)

# The monitor and the menu share this runtime directory. While the scan runs,
# the monitor shows a busy icon instead of the old connection state.
WIFI_RUN_DIR="${XDG_RUNTIME_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}}/wifi-monitor"
WATCH_FLAG="$WIFI_RUN_DIR/event"
MENU_BUSY_FLAG="$WIFI_RUN_DIR/menu-busy"

set_menu_busy() {
    mkdir -p "$WIFI_RUN_DIR" || return 1
    date +%s > "$MENU_BUSY_FLAG" 2>/dev/null || return 1
    printf 'x\n' > "$WATCH_FLAG" 2>/dev/null || true
}

clear_menu_busy() {
    rm -f "$MENU_BUSY_FLAG"
    printf 'x\n' > "$WATCH_FLAG" 2>/dev/null || true
}

# Remove a leftover busy flag if the menu exits during a scan.
trap 'rm -f "$MENU_BUSY_FLAG"' EXIT

declare -a MENU_LINES=()
declare -A MENU_ACTIONS=()
declare -A USED_LABELS=()
declare -a NET_SSID=()
declare -a NET_SECURITY=()

# label_width <label>
# Prints the fuzzel width estimate. Each known Material Symbols glyph is
# counted as three character cells; all other characters are counted once.
# The count is dynamic, so a row with signal + lock + check icons gets three
# icon widths instead of one.
label_width() {
    local text="$1" icon stripped count=0 len=${#1}

    for icon in "${ICON_GLYPHS[@]}"; do
        stripped=${text//"$icon"/}
        ((count += len - ${#stripped}))
        text=$stripped
        len=${#text}
    done

    printf '%d\n' $(( ${#1} + 2 * count ))
}

# Adds a menu line with a unique label. Fuzzel matches the selection by its
# text, so duplicate labels would make the chosen action ambiguous.
add_line() {
    local label="$1" action="$2" base="$1" n=2

    while [[ -n "${USED_LABELS[$label]:-}" ]]; do
        label="$base ($n)"
        ((n++))
    done

    USED_LABELS["$label"]=1
    MENU_LINES+=("$label")
    MENU_ACTIONS["$label"]="$action"
}

# Reads a single line from fuzzel. Used for SSID input.
prompt_text() {
    local prompt="$1" placeholder="$2"

    pkill -x fuzzel 2>/dev/null || true; [[ ${KAYRA_MOVE_POINTER:-0} == 1 ]] && swaymsg seat - cursor move 0 50 >/dev/null 2>&1 || true
    fuzzel --dmenu --anchor=top-right --log-no-syslog --minimal-lines \
        --prompt="$prompt" --placeholder="$placeholder" < /dev/null
}

# Reads a secret from fuzzel. Used for Wi-Fi passwords.
prompt_password() {
    local placeholder="$1"

    pkill -x fuzzel 2>/dev/null || true; [[ ${KAYRA_MOVE_POINTER:-0} == 1 ]] && swaymsg seat - cursor move 0 50 >/dev/null 2>&1 || true
    fuzzel --dmenu --password --anchor=top-right --log-no-syslog --minimal-lines \
        --prompt="${MSG[PROMPT_PASSWORD_LABEL]}" --placeholder="$placeholder" < /dev/null
}

# Shows the fixed security-type menu for a hidden network.
choose_security() {
    local selection

    pkill -x fuzzel 2>/dev/null || true; [[ ${KAYRA_MOVE_POINTER:-0} == 1 ]] && swaymsg seat - cursor move 0 50 >/dev/null 2>&1 || true
    selection=$(printf '%s\n' \
        "${MSG[SECURITY_OPEN]}" \
        "${MSG[SECURITY_PROTECTED]}" \
        "${MSG[SECURITY_ENTERPRISE]}" \
        | fuzzel --dmenu --anchor=top-right --log-no-syslog --minimal-lines --hide-prompt \
            --width=42)
    printf '%s\n' "$selection"
}

# Opens the NetworkManager connection editor. Enterprise networks and advanced
# settings (static IP, DNS, VPN, 802.1X) are intentionally left to that editor.
open_connection_editor() {
    if ! command -v nm-connection-editor >/dev/null 2>&1; then
        log ERROR "nm-connection-editor not found" >&2
        notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_EDITOR_MISSING]}"
        return 1
    fi

    setsid nm-connection-editor >/dev/null 2>&1 &
    log INFO "Network connection editor opened" >&2
}

# Prints the translated failure message for a connect error.
connect_failure_message() {
    local error="$1" ssid="$2" class
    class=$(net_error_classify "$error")

    case "$class" in
        secret)
            i18n_template "${MSG[MSG_CONNECT_FAILED]}" SSID="$ssid"
            ;;
        auth)
            i18n_template "${MSG[MSG_AUTH_FAILED]}" SSID="$ssid"
            ;;
        blocked)
            printf '%s\n' "${MSG[MSG_BLOCKED]}"
            ;;
        timeout)
            i18n_template "${MSG[MSG_TIMEOUT]}" SSID="$ssid"
            ;;
        nm-down)
            printf '%s\n' "${MSG[NM_NOT_RUNNING]}"
            ;;
        unavailable)
            i18n_template "${MSG[MSG_DEVICE_UNAVAILABLE]}" SSID="$ssid"
            ;;
        enterprise)
            printf '%s\n' "${MSG[MSG_ENTERPRISE_EDITOR]}"
            ;;
        *)
            i18n_template "${MSG[MSG_CONNECT_FAILED]}" SSID="$ssid"
            ;;
    esac
}

# Attempts a connection and shows a translated notification on failure.
try_connect() {
    local iface="$1" ssid="$2" password="${3:-}" hidden="${4:-no}" display="$5"
    local output class

    if output=$(net_wifi_connect "$iface" "$ssid" "$password" "$hidden"); then
        log INFO "Connected to Wi-Fi network: $display" >&2
        notify_ok "${MSG[NOTIFY_TITLE]}" "$(i18n_template "${MSG[MSG_CONNECTED]}" SSID="$display")"
        return 0
    fi

    class=$(net_error_classify "$output")
    log ERROR "Failed to connect to Wi-Fi network: $display (class: $class)" >&2
    notify_error "${MSG[NOTIFY_TITLE]}" "$(connect_failure_message "$output" "$display")"
    return 1
}

# Connects to a visible network. A saved profile is tried first, so a known
# network does not ask for the password again. If the profile has an outdated
# secret, the password prompt is used and nmcli updates the profile.
connect_visible() {
    local idx="$1" iface="$2"
    local ssid="${NET_SSID[$idx]:-}" security="${NET_SECURITY[$idx]:-}"
    local display profile password output attempt class kind

    if [[ -z "$iface" ]]; then
        notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[NOTIFY_DEVICE_NOT_FOUND]}"
        return 1
    fi

    [[ -n "$ssid" ]] && display="$ssid" || display="${MSG[MSG_HIDDEN]}"
    kind=$(net_wifi_security_kind "$security")

    if [[ "$kind" == "enterprise" ]]; then
        notify_info "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_ENTERPRISE_EDITOR]}"
        open_connection_editor
        return 0
    fi

    # A saved profile is activated with "connection up". The packaged polkit
    # rule authorises this for local active network/kayra-admin members, so it
    # does not ask for the administrator password. If the profile has no
    # secret, the password prompt below is used.
    if profile=$(net_wifi_profile_for_ssid "$ssid"); then
        if output=$(net_wifi_connection_up "$profile"); then
            log INFO "Connected to saved Wi-Fi network: $display" >&2
            notify_ok "${MSG[NOTIFY_TITLE]}" "$(i18n_template "${MSG[MSG_CONNECTED]}" SSID="$display")"
            return 0
        fi

        class=$(net_error_classify "$output")
        if [[ "$class" != "secret" ]]; then
            log ERROR "Failed to activate saved Wi-Fi profile: $display (class: $class)" >&2
            notify_error "${MSG[NOTIFY_TITLE]}" "$(connect_failure_message "$output" "$display")"
            return 1
        fi
    fi

    if [[ "$kind" == "psk" ]]; then
        for attempt in 1 2; do
            password=$(prompt_password "$(i18n_template "${MSG[PROMPT_PASSWORD]}" SSID="$display")")
            [[ -n "$password" ]] || {
                log INFO "Wi-Fi password entry cancelled" >&2
                return 0
            }

            if output=$(net_wifi_connect "$iface" "$ssid" "$password"); then
                log INFO "Connected to Wi-Fi network: $display" >&2
                notify_ok "${MSG[NOTIFY_TITLE]}" "$(i18n_template "${MSG[MSG_CONNECTED]}" SSID="$display")"
                return 0
            fi

            class=$(net_error_classify "$output")
            if [[ "$class" == "secret" && "$attempt" -eq 1 ]]; then
                log WARN "Wi-Fi authentication failed, asking for the password again: $display" >&2
                continue
            fi

            log ERROR "Failed to connect to Wi-Fi network: $display (class: $class)" >&2
            notify_error "${MSG[NOTIFY_TITLE]}" "$(connect_failure_message "$output" "$display")"
            return 1
        done
        return 1
    fi

    try_connect "$iface" "$ssid" "" "no" "$display"
}

# Connects to a hidden network. The SSID cannot come from the scan list, so it
# is typed by the user. Enterprise hidden networks are sent to the editor.
connect_hidden() {
    local iface="$1" ssid selection password

    if [[ -z "$iface" ]]; then
        notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[NOTIFY_DEVICE_NOT_FOUND]}"
        return 1
    fi

    if [[ "$(net_wifi_radio)" != "enabled" ]]; then
        notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[WIFI_OFF]}"
        return 1
    fi

    ssid=$(prompt_text "${MSG[PROMPT_HIDDEN_SSID]}" "${MSG[PLACEHOLDER_HIDDEN_SSID]}")
    if [[ -z "$ssid" ]]; then
        log INFO "Hidden network entry cancelled" >&2
        return 0
    fi

    if ((${#ssid} > 32)); then
        notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_INVALID_SSID]}"
        return 1
    fi

    selection=$(choose_security)
    if [[ -z "$selection" ]]; then
        log INFO "Hidden network security selection cancelled" >&2
        return 0
    fi

    case "$selection" in
        "${MSG[SECURITY_ENTERPRISE]}")
            notify_info "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_ENTERPRISE_EDITOR]}"
            open_connection_editor
            return 0
            ;;
        "${MSG[SECURITY_PROTECTED]}")
            password=$(prompt_password "$(i18n_template "${MSG[PROMPT_PASSWORD]}" SSID="$ssid")")
            [[ -n "$password" ]] || {
                log INFO "Hidden network password entry cancelled" >&2
                return 0
            }
            try_connect "$iface" "$ssid" "$password" "yes" "$ssid"
            return
            ;;
        *)
            try_connect "$iface" "$ssid" "" "yes" "$ssid"
            return
            ;;
    esac
}

# Saved-network submenu: connect, forget and go back.
manage_saved() {
    local iface="$1" active_profile selection action profile ssid display label forget_label width
    local output password failure_class menu_line line_width
    local -a lines=()
    local -A actions=() used=()

    active_profile=""
    if [[ -n "$iface" ]]; then
        active_profile=$(net_wifi_active_profile "$iface" 2>/dev/null || true)
    fi

    while IFS=$'\037' read -r profile ssid; do
        [[ -n "$profile" ]] || continue

        if [[ -n "$ssid" ]]; then
            display="$ssid"
        else
            display="${MSG[MSG_HIDDEN]}"
        fi

        label="$ICON_SAVED  $display"
        [[ "$profile" == "$active_profile" ]] && label="$ICON_L4  $ICON_CHECK $display"

        if [[ -n "${used[$label]:-}" ]]; then
            label="$ICON_SAVED  $display ($profile)"
        fi
        used["$label"]=1
        lines+=("$label")
        actions["$label"]="saved-up:$profile"

        forget_label="$ICON_DELETE  ${MSG[ACTION_FORGET]}: $display"
        if [[ -n "${used[$forget_label]:-}" ]]; then
            forget_label="$ICON_DELETE  ${MSG[ACTION_FORGET]}: $display ($profile)"
        fi
        used["$forget_label"]=1
        lines+=("$forget_label")
        actions["$forget_label"]="saved-forget:$profile"
    done < <(net_wifi_saved)

    if ((${#lines[@]} == 0)); then
        notify_info "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_NO_SAVED]}"
        return 0
    fi

    lines+=("$ICON_BACK  ${MSG[ACTION_BACK]}")
    actions["$ICON_BACK  ${MSG[ACTION_BACK]}"]="back"

    width=0
    for menu_line in "${lines[@]}"; do
        line_width=$(label_width "$menu_line")
        (( line_width > width )) && width=$line_width
    done

    pkill -x fuzzel 2>/dev/null || true; [[ ${KAYRA_MOVE_POINTER:-0} == 1 ]] && swaymsg seat - cursor move 0 50 >/dev/null 2>&1 || true
    selection=$(printf '%s\n' "${lines[@]}" \
        | fuzzel --dmenu --anchor=top-right --log-no-syslog \
            --hide-prompt --width="$width")
    unset KAYRA_MOVE_POINTER

    [[ -n "$selection" ]] || return 0
    action="${actions[$selection]:-}"

    case "$action" in
        saved-up:*)
            profile="${action#saved-up:}"
            ssid=$(net_wifi_profile_ssid "$profile" 2>/dev/null || true)

            if output=$(net_wifi_connection_up "$profile"); then
                log INFO "Connected to saved Wi-Fi profile: $profile" >&2
                notify_ok "${MSG[NOTIFY_TITLE]}" "$(i18n_template "${MSG[MSG_SAVED_CONNECTED]}" PROFILE="$profile")"
                return 0
            fi

            failure_class=$(net_error_classify "$output")
            if [[ "$failure_class" == "secret" && -n "$iface" && -n "$ssid" ]]; then
                password=$(prompt_password "$(i18n_template "${MSG[PROMPT_PASSWORD]}" SSID="$ssid")")
                if [[ -n "$password" ]]; then
                    if output=$(net_wifi_connect "$iface" "$ssid" "$password"); then
                        log INFO "Connected to saved Wi-Fi profile: $profile" >&2
                        notify_ok "${MSG[NOTIFY_TITLE]}" "$(i18n_template "${MSG[MSG_SAVED_CONNECTED]}" PROFILE="$profile")"
                        return 0
                    fi
                    failure_class=$(net_error_classify "$output")
                fi
            fi

            log ERROR "Failed to activate saved Wi-Fi profile: $profile (class: $failure_class)" >&2
            notify_error "${MSG[NOTIFY_TITLE]}" "$(i18n_template "${MSG[MSG_SAVED_CONNECT_FAILED]}" PROFILE="$profile")"
            ;;
        saved-forget:*)
            profile="${action#saved-forget:}"

            pkill -x fuzzel 2>/dev/null || true; [[ ${KAYRA_MOVE_POINTER:-0} == 1 ]] && swaymsg seat - cursor move 0 50 >/dev/null 2>&1 || true
            selection=$(printf '%s\n' "${MSG[ACTION_FORGET]}" "${MSG[ACTION_CANCEL]}" \
                | fuzzel --dmenu --anchor=top-right --log-no-syslog --minimal-lines --hide-prompt \
                    --mesg="${MSG[PROMPT_FORGET]}" --width=42)

            if [[ "$selection" == "${MSG[ACTION_FORGET]}" ]]; then
                if net_wifi_forget "$profile" >/dev/null 2>&1; then
                    log INFO "Forgot saved Wi-Fi profile: $profile" >&2
                    notify_ok "${MSG[NOTIFY_TITLE]}" "$(i18n_template "${MSG[MSG_FORGOTTEN]}" PROFILE="$profile")"
                else
                    log ERROR "Failed to forget saved Wi-Fi profile: $profile" >&2
                    notify_error "${MSG[NOTIFY_TITLE]}" "$(i18n_template "${MSG[MSG_FORGET_FAILED]}" PROFILE="$profile")"
                fi
            fi
            ;;
        back)
            exec "$0"
            ;;
    esac
}

main() {
    local iface radio block active_profile active_ssid row
    local ssid security signal active display label lock mark icon idx=0
    local selection action menu_line line_width

    if ! command -v nmcli >/dev/null 2>&1; then
        log ERROR "Required command not found: nmcli" >&2
        notify_error "${MSG[NOTIFY_TITLE]}" "$(i18n_template "${MSG[NOTIFY_COMMAND_NOT_FOUND]}" COMMAND="nmcli")"
        exit 1
    fi

    if ! net_nm_running; then
        log ERROR "NetworkManager is not running" >&2
        notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[NM_NOT_RUNNING]}"
        exit 1
    fi

    # The network submenu opens the saved-network view directly. It works even
    # when the Wi-Fi radio is off: profiles can be managed without a scan.
    case "${1:-}" in
        saved|--saved)
            iface=$(net_wifi_iface)
            manage_saved "$iface"
            exit 0
            ;;
    esac

    iface=$(net_wifi_iface)
    radio=$(net_wifi_radio)
    block=$(net_rfkill_state)
    active_profile=""
    active_ssid=""

    if [[ -n "$iface" ]]; then
        active_profile=$(net_wifi_active_profile "$iface" 2>/dev/null || true)
        if [[ -n "$active_profile" ]]; then
            active_ssid=$(net_wifi_profile_ssid "$active_profile" 2>/dev/null || true)
        fi
    fi

    if [[ "$block" == "hard" ]]; then
        add_line "$ICON_WARN  ${MSG[WIFI_BLOCKED_HARD]}" "info"
    elif [[ "$radio" != "enabled" ]]; then
        add_line "$ICON_WARN  ${MSG[WIFI_OFF]}" "info"
        if [[ "$block" == "soft" ]]; then
            add_line "$ICON_POWER  ${MSG[ACTION_UNBLOCK]}" "radio-on"
        else
            add_line "$ICON_POWER  ${MSG[ACTION_WIFI_ON]}" "radio-on"
        fi
    else
        add_line "$ICON_POWER  ${MSG[ACTION_WIFI_OFF]}" "radio-off"
        if [[ "$block" == "soft" ]]; then
            add_line "$ICON_WARN  ${MSG[WIFI_BLOCKED_SOFT]}" "info"
            add_line "$ICON_POWER  ${MSG[ACTION_UNBLOCK]}" "radio-on"
        fi
    fi

    # Scan only when the radio is usable. The longer --wait form avoids the
    # old "rescan; sleep 1" race.
    if [[ "$radio" == "enabled" && -n "$iface" && "$block" != "hard" ]]; then
        # Tell the Waybar monitor that the menu is scanning, so the old
        # connection state is not shown while the user waits for the list.
        set_menu_busy || true

        if ! timeout 15 nmcli --wait 10 device wifi list --rescan yes ifname "$iface" >/dev/null 2>&1; then
            log WARN "Wi-Fi scan failed; using the cached network list" >&2
        fi

        clear_menu_busy

        while IFS=$'\037' read -r ssid security signal active; do
            # A hidden AP without an active connection cannot be selected from
            # the scan list: its SSID is unknown. The hidden-network action is
            # used for that case.
            [[ -n "$ssid" || "$active" == "yes" ]] || continue

            display="$ssid"
            [[ -n "$display" ]] || display="${MSG[MSG_HIDDEN]}"
            [[ "$security" == "--" ]] && security=""

            icon="$ICON_L1"
            case $(net_signal_level "$signal") in
                4) icon="$ICON_L4" ;;
                3) icon="$ICON_L3" ;;
                2) icon="$ICON_L2" ;;
            esac

            lock=""
            [[ -n "$security" ]] && lock="$ICON_LOCK "

            mark=""
            if [[ "$active" == "yes" ]] || [[ -n "$ssid" && "$ssid" == "$active_ssid" ]]; then
                mark="$ICON_CHECK "
            fi

            label="$icon  $lock$mark$display"
            NET_SSID+=("$ssid")
            NET_SECURITY+=("$security")

            if [[ "$active" == "yes" ]] || [[ -n "$ssid" && "$ssid" == "$active_ssid" ]]; then
                add_line "$label" "disconnect"
            else
                add_line "$label" "connect:$idx"
            fi

            ((idx++))
        done < <(net_wifi_scan "$iface")

        if ((idx == 0)); then
            add_line "$ICON_WARN  ${MSG[NOTIFY_NO_NETWORKS]}" "info"
        fi
    elif [[ -z "$iface" && "$radio" == "enabled" && "$block" != "hard" ]]; then
        notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[NOTIFY_DEVICE_NOT_FOUND]}"
        exit 1
    fi

    add_line "$ICON_HIDDEN  ${MSG[ACTION_HIDDEN]}" "hidden"
    add_line "$ICON_SAVED  ${MSG[ACTION_SAVED]}" "saved"
    add_line "$ICON_REFRESH  ${MSG[ACTION_REFRESH]}" "refresh"
    add_line "$ICON_SETTINGS  ${MSG[ACTION_SETTINGS]}" "settings"

    pkill -x fuzzel 2>/dev/null || true; [[ ${KAYRA_MOVE_POINTER:-0} == 1 ]] && swaymsg seat - cursor move 0 50 >/dev/null 2>&1 || true
    MAX_WIDTH=0
    for menu_line in "${MENU_LINES[@]}"; do
        line_width=$(label_width "$menu_line")
        (( line_width > MAX_WIDTH )) && MAX_WIDTH=$line_width
    done

    selection=$(printf '%s\n' "${MENU_LINES[@]}" \
        | fuzzel --dmenu --anchor=top-right --log-no-syslog \
            --hide-prompt --width="$MAX_WIDTH")
    unset KAYRA_MOVE_POINTER

    if [[ -z "$selection" ]]; then
        log INFO "Wi-Fi menu selection cancelled" >&2
        exit 0
    fi

    action="${MENU_ACTIONS[$selection]:-}"
    if [[ -z "$action" ]]; then
        log WARN "Invalid Wi-Fi menu selection" >&2
        exit 0
    fi

    case "$action" in
        radio-on)
            if [[ "$block" == "hard" ]]; then
                notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[WIFI_BLOCKED_HARD]}"
                exit 1
            fi

            if [[ "$block" == "soft" ]]; then
                if ! rfkill unblock wifi >/dev/null 2>&1; then
                    log ERROR "Failed to unblock the Wi-Fi radio" >&2
                    notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[WIFI_BLOCKED_SOFT]}"
                    exit 1
                fi
            fi

            if net_wifi_radio_on >/dev/null 2>&1; then
                log INFO "Wi-Fi radio turned on" >&2
                notify_ok "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_WIFI_ON]}"
                exec "$0"
            fi

            log ERROR "Failed to turn the Wi-Fi radio on" >&2
            notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_RADIO_FAILED]}"
            exit 1
            ;;
        radio-off)
            if net_wifi_radio_off >/dev/null 2>&1; then
                log INFO "Wi-Fi radio turned off" >&2
                notify_ok "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_WIFI_OFF]}"
                exit 0
            fi

            log ERROR "Failed to turn the Wi-Fi radio off" >&2
            notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_RADIO_FAILED]}"
            exit 1
            ;;
        disconnect)
            if net_wifi_disconnect "$iface" >/dev/null 2>&1; then
                log INFO "Disconnected from Wi-Fi network: ${active_ssid:-unknown}" >&2
                notify_ok "${MSG[NOTIFY_TITLE]}" "$(i18n_template "${MSG[MSG_DISCONNECTED]}" SSID="${active_ssid:-unknown}")"
                exit 0
            fi

            log ERROR "Failed to disconnect from Wi-Fi network: ${active_ssid:-unknown}" >&2
            notify_error "${MSG[NOTIFY_TITLE]}" "$(i18n_template "${MSG[MSG_DISCONNECT_FAILED]}" SSID="${active_ssid:-unknown}")"
            exit 1
            ;;
        connect:*)
            idx="${action#connect:}"
            connect_visible "$idx" "$iface"
            ;;
        hidden)
            connect_hidden "$iface"
            ;;
        saved)
            manage_saved "$iface"
            ;;
        refresh)
            exec "$0"
            ;;
        settings)
            open_connection_editor
            ;;
        info)
            exit 0
            ;;
    esac
}

main "$@"