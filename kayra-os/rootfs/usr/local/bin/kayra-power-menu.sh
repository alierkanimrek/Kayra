#!/usr/bin/env bash
#
# kayra-power-menu.sh - Power and session menu for Kayra OS.
#
# Opens a fuzzel menu with the options: Shutdown, Reboot, Suspend, Logout, Lock.
#   Shutdown -> loginctl poweroff
#   Reboot   -> loginctl reboot
#   Suspend  -> kayra-lock.sh && loginctl suspend
#   Logout   -> loginctl terminate-user $USER
#   Lock     -> kayra-lock.sh
#
# Shutdown, Reboot, Suspend and Logout commands are executed through a control layer.
# The control layer runs the registered checks one by one; a check that does
# not approve the action blocks the command and its message is delivered with
# notify-send. Currently the only check is whether an XBPS operation is running
# (the shared lock from kayra-xbps-lock.sh is held).
#
# Used commands: flock, fuzzel, loginctl, notify-send, id, date, pkill, swaymsg, printf,
#                kayra-lock.sh

export LC_ALL=C.UTF-8

set -uo pipefail

source /usr/local/lib/kayra/i18n.sh
declare -n MSG=i18n_POWER_MENU

source /usr/local/lib/kayra/klog.sh
source /usr/local/lib/kayra/notify.sh
source /usr/local/lib/kayra/kayra-xbps-lock.sh
source /usr/local/lib/kayra/package-client.sh

# The current user is used for the logout action.
CURRENT_USER="${USER:-$(id -un)}"

# Nerd Font glyphs used in the menu labels.
ICON_SHUTDOWN=$(printf '%b' '\U000F0425')
ICON_REBOOT=$(printf '%b' '\U000F0709')
ICON_SUSPEND=$(printf '%b' '\U000F0904')   # bedtime
ICON_LOGOUT=$(printf '%b' '\U000F0343')
ICON_LOCK=$(printf '%b' '\U000F033E')

# Stable action ids in display order. The visible labels are read from
# i18n_POWER_MENU (ITEM_<ACTION_ID>) so the menu follows the active language.
declare -a MENU_ITEMS=(
    "Shutdown"
    "Reboot"
    "Suspend"
    "Logout"
    "Lock"
)

# Control layer checks. Each check function prints a deny message and returns
# non zero when the action must not run. More checks can be appended here.
declare -a CHECK_FUNCTIONS=(
    check_package_activity
)

# Control layer check: a running software operation blocks shutdown, reboot
# and suspend. Logout is allowed because the package service keeps running as
# root after the user session ends.
check_package_activity() {
    local action=$1

    if xbps_busy; then
        echo "${MSG[LOCK_MSG]}"
        return 1
    fi

    if package_state_busy; then
        if [[ "$action" == "Logout" ]]; then
            log INFO "Logout allowed; the package job continues in the service"
            return 0
        fi
        echo "${MSG[LOCK_MSG]}"
        return 1
    fi

    return 0
}

# Run the control layer checks. Returns 0 when the action is approved.
control_layer() {
    local action="$1"
    local check_fn
    local deny_message

    for check_fn in "${CHECK_FUNCTIONS[@]}"; do
        if ! deny_message="$("$check_fn" "$action")"; then
            [[ -n "$deny_message" ]] || deny_message="${MSG[MSG_BLOCKED]}"
            notify_error "${MSG[NOTIFY_TITLE]}" "$deny_message"
            log WARN "Power action '$action' blocked by $check_fn: $deny_message"
            return 1
        fi
    done

    log INFO "Power action '$action' approved by the control layer"
    return 0
}

# Execute the action selected in the menu.
run_action() {
    local action="$1"

    case "$action" in
        Shutdown)
            control_layer "$action" || return 0
            log INFO "Executing shutdown: loginctl poweroff"
            loginctl poweroff
            ;;
        Reboot)
            control_layer "$action" || return 0
            log INFO "Executing reboot: loginctl reboot"
            loginctl reboot
            ;;
        Suspend)
            control_layer "$action" || return 0
            # kayra-lock.sh returns only after the session is locked, so the
            # system never suspends while the screen is still visible.
            log INFO "Executing suspend: kayra-lock.sh && loginctl suspend"
            /usr/local/bin/kayra-lock.sh && loginctl suspend
            ;;
        Logout)
            control_layer "$action" || return 0
            log INFO "Executing logout: loginctl terminate-user $CURRENT_USER"
            loginctl terminate-user "$CURRENT_USER"
            ;;
        Lock)
            # Lock is not guarded by the control layer.
            log INFO "Executing lock: kayra-lock.sh"
            /usr/local/bin/kayra-lock.sh
            ;;
        *)
            log WARN "Unknown power action: $action"
            notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_UNKNOWN_ACTION]}"
            ;;
    esac
}

# Print the stable action id for a localized menu label. Fails when the label
# does not belong to any known menu entry.
resolve_action() {
    local label="$1"
    local item

    for item in "${MENU_ITEMS[@]}"; do
        if [[ "$label" == "${MSG[ITEM_${item^^}]}" ]]; then
            echo "$item"
            return 0
        fi
    done

    return 1
}

# Build the fuzzel input list with icons and localized labels. The result is
# stored in the global MENU_LINES array so the width can be calculated from it.
declare -a MENU_LINES=()

build_menu_lines() {
    local item
    local label

    MENU_LINES=()

    for item in "${MENU_ITEMS[@]}"; do
        label="${MSG[ITEM_${item^^}]}"
        case "$item" in
            Shutdown) MENU_LINES+=("$ICON_SHUTDOWN $label") ;;
            Reboot)   MENU_LINES+=("$ICON_REBOOT $label") ;;
            Suspend)  MENU_LINES+=("$ICON_SUSPEND $label") ;;
            Logout)   MENU_LINES+=("$ICON_LOGOUT $label") ;;
            Lock)     MENU_LINES+=("$ICON_LOCK $label") ;;
            *)        MENU_LINES+=("$label") ;;
        esac
    done
}

# Build the menu entries once, then calculate the window width.
build_menu_lines

# Window width of the longest menu entry (Nerd Font glyphs are one cell).
MAX_WIDTH=$(printf '%s\n' "${MENU_LINES[@]}" | awk '{ n = length($0) + 2; if (n > m) m = n } END { print m+0 }')

# Close any existing fuzzel process before opening the menu.
pkill -x fuzzel 2>/dev/null || true; [[ ${KAYRA_MOVE_POINTER:-0} == 1 ]] && swaymsg seat - cursor move 0 50 >/dev/null 2>&1 || true

SELECTED_LINE=$(printf '%s\n' "${MENU_LINES[@]}" | fuzzel --dmenu --log-no-syslog --minimal-lines --lines="${#MENU_LINES[@]}" --width="$MAX_WIDTH" --hide-prompt) || true
unset KAYRA_MOVE_POINTER

[[ -z "$SELECTED_LINE" ]] && exit 0

# Strip the icon and keep the localized label.
SELECTED_LABEL="${SELECTED_LINE#* }"

[[ -z "$SELECTED_LABEL" ]] && exit 0

# Translate the label back to the stable action id used by run_action.
# An unknown label reaches the fallback branch of run_action.
SELECTED_ACTION="$(resolve_action "$SELECTED_LABEL")" || true

run_action "$SELECTED_ACTION"
