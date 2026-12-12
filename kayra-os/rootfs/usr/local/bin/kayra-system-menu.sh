#!/bin/bash
#
# kayra-system-menu.sh - Kayra OS system menu.
#
# Launches the different system tools from a fuzzel dmenu: appearance, language,
# keyboard settings, touch and mouse, display, night light, date/time, sound,
# network, devices, printing and scanning, power mode, lock/suspend,
# notification behavior, default applications, settings, startup commands,
# services, system health settings, user administration and the software
# update check.
#
# The initial setup entries listed in SETUP_ONLY can be hidden with the
# hide_setup_items setting; the Settings entry always stays visible so the
# setting can be turned off again.
#
# The menu labels come from the system_menu array in the language file
# (lang/en.sh, lang/tr.sh). The icons and the commands are hard coded here and
# are matched to the labels by their key (APPEARANCE_THEME, LANGUAGE, ...).
#
# Usage: kayra-system-menu.sh [fuzzel parameters...]
#
# Used commands: fuzzel, pkill, swaymsg, and the tools launched by the menu
# entries.

set -euo pipefail
export LC_ALL=C.UTF-8

source /usr/local/lib/kayra/admin.sh

source /usr/local/lib/kayra/i18n.sh
declare -n MSG=i18n_SYSTEM_MENU

# Display order of the menu entries. Admin-only entries keep their logical
# position and are skipped for other users. No separator rows are used:
# fuzzel dmenu treats every input line as a selectable entry.
declare -a ORDER=(
    APPEARANCE_THEME
    LANGUAGE
    KEYBOARD
    TOUCH_MOUSE
    KEYBINDINGS
    DISPLAY
    NIGHT_LIGHT
    DATETIME
    SOUND
    NETWORK
    FILE_SHARING
    DEVICES
    PRINTING
    POWER_MODE
    LOCK_SUSPEND
    NOTIFICATIONS
    ACTIONS
    DEFAULT_APPS
    SETTINGS
    STARTUP
    SERVICES
    HEALTH
    USERS
    UPDATES
)

# Entries that require kayra-admin (they use Kayra root sockets).
declare -A ADMIN_ONLY=(
    [POWER_MODE]=1
    [SERVICES]=1
    [USERS]=1
    [UPDATES]=1
)

# Menus grouped as initial setup entries. They stay visible by default and are
# hidden when hide_setup_items is true. Some configure the system once; others
# are management or preference menus typically used during initial setup.
declare -A SETUP_ONLY=(
    [APPEARANCE_THEME]=1
    [LANGUAGE]=1
    [KEYBOARD]=1
    [TOUCH_MOUSE]=1
    [DISPLAY]=1
    [DATETIME]=1
    [DEVICES]=1
    [NOTIFICATIONS]=1
    [DEFAULT_APPS]=1
    [STARTUP]=1
    [USERS]=1
)

# Resolve the admin state once; is_kayra_admin returns non-zero for others.
IS_ADMIN=0
if is_kayra_admin; then
    IS_ADMIN=1
fi

# Hide the initial setup entries when the user enabled the setting. A missing
# key (older settings.conf) means false, so the full menu stays visible.
HIDE_SETUP=0
if [ "$(conf_get hide_setup_items | head -n1)" = "true" ]; then
    HIDE_SETUP=1
fi

# Symbols Nerd Font Mono (MDI) icons per menu key
declare -A ICONS=(
    [APPEARANCE_THEME]="F03D8"
    [LANGUAGE]="F05CA"
    [KEYBOARD]="F030C"
    [TOUCH_MOUSE]="F07CB"
    [KEYBINDINGS]="F030C"
    [DISPLAY]="F0379"
    [NIGHT_LIGHT]="F0594"
    [DATETIME]="F0150"
    [SOUND]="F057E"
    [NETWORK]="F0317"
    [FILE_SHARING]="F0497"
    [PRINTING]="F042A"
    [POWER_MODE]="F140B"
    [DEVICES]="F0FB0"
    [LOCK_SUSPEND]="F06A5"
    [NOTIFICATIONS]="F009A"
    [ACTIONS]="F06A9"
    [DEFAULT_APPS]="F003B"
    [SERVICES]="F0493"
    [HEALTH]="F062E"
    [USERS]="F0849"
    [SETTINGS]="F0493"
    [STARTUP]="F0463"
    [UPDATES]="F06B0"
)

# Check if system_menu array exists
if [ -z "${system_menu[*]:-}" ]; then
    echo "$(i18n_template "${MSG[MSG_NO_ITEMS]}")" >&2
    exit 1
fi

# Build the icon lines
declare -a LINES=()
for key in "${ORDER[@]}"; do
    if [ "${ADMIN_ONLY[$key]:-0}" -eq 1 ] && [ "$IS_ADMIN" -eq 0 ]; then
        continue
    fi

    if [ "$HIDE_SETUP" -eq 1 ] && [ "${SETUP_ONLY[$key]:-0}" -eq 1 ]; then
        continue
    fi

    if [ -z "${system_menu[$key]:-}" ]; then
        echo "$(i18n_template "${MSG[MSG_NO_ITEMS]}")" >&2
        exit 1
    fi
    LINES+=("$(printf '%b' "\U000${ICONS[$key]}") ${system_menu[$key]}")
done

# Close any existing fuzzel processes
pkill -x fuzzel 2>/dev/null || true; [[ ${KAYRA_MOVE_POINTER:-0} == 1 ]] && swaymsg seat - cursor move 0 50 >/dev/null 2>&1 || true

# Window width of the longest menu entry (Nerd Font glyphs are one cell)
MAX_WIDTH=$(printf '%s\n' "${LINES[@]}" | awk '{ n = length($0) + 2; if (n > m) m = n } END { print m+0 }')

# Get selection from fuzzel dmenu
SELECTED=$(printf '%s\n' "${LINES[@]}" | fuzzel --dmenu --anchor=top-right --log-no-syslog --minimal-lines --lines="${#LINES[@]}" --width="$MAX_WIDTH" --hide-prompt "$@") || true
unset KAYRA_MOVE_POINTER

[ -z "$SELECTED" ] && exit 0

# Run the command of the selected text
case "${SELECTED#* }" in
    "${system_menu[APPEARANCE_THEME]}")
        "/usr/local/bin/kayra-appearance-settings.sh" &
        ;;
    "${system_menu[LANGUAGE]}")
        "/usr/local/bin/kayra-language-settings.sh" &
        ;;
    "${system_menu[KEYBOARD]}")
        # Keyboard submenu: layout plus repeat, XKB options and NumLock.
        "/usr/local/bin/kayra-keyboard-menu.sh" &
        ;;
    "${system_menu[TOUCH_MOUSE]}")
        "/usr/local/bin/kayra-input-settings.sh" &
        ;;
    "${system_menu[KEYBINDINGS]}")
        "/usr/local/bin/kayra-keybinding-settings.sh" ui &
        ;;
    "${system_menu[DISPLAY]}")
        "/usr/local/bin/kayra-display-settings.sh" &
        ;;
    "${system_menu[NIGHT_LIGHT]}")
        # Manual color temperature and dusk/dawn schedule (gammastep).
        "/usr/local/bin/kayra-night-light.sh" menu &
        ;;
    "${system_menu[DATETIME]}")
        # System time zone and NTP/chrony status.
        "/usr/local/bin/kayra-datetime-settings.sh" &
        ;;
    "${system_menu[SOUND]}")
        # Output/input volume, mute, default devices and the advanced mixer.
        "/usr/local/bin/kayra-sound-settings.sh" &
        ;;
    "${system_menu[NETWORK]}")
        # One level between the system menu and the network tools: Wi-Fi,
        # saved networks and NetworkManager's connection editor.
        "/usr/local/bin/kayra-network-menu.sh" &
        ;;
    "${system_menu[FILE_SHARING]}")
        # Connect to a server, open the public folder or send selected files.
        "/usr/local/bin/kayra-share-menu.sh" &
        ;;
    "${system_menu[PRINTING]}")
        # Printer management and document scanning submenu.
        "/usr/local/bin/kayra-print-scan-menu.sh" &
        ;;
    "${system_menu[POWER_MODE]}")
        # TLP power profile submenu (Performance / Balanced / Power Saver / Automatic).
        "/usr/local/bin/kayra-power-mode-menu.sh" &
        ;;
    "${system_menu[DEVICES]}")
        # Standalone hardware inspection application.
        "/usr/local/bin/kayra-hardware-inspector" &
        ;;
    "${system_menu[LOCK_SUSPEND]}")
        # User lock/display timeouts and the administrator suspend policy.
        "/usr/local/bin/kayra-lock-suspend-settings.sh" &
        ;;
    "${system_menu[NOTIFICATIONS]}")
        # SwayNC notification behavior settings.
        "/usr/local/bin/kayra-notification-settings.sh" &
        ;;
    "${system_menu[ACTIONS]}")
        # Configured actions, timeouts and tracking settings.
        "/usr/local/bin/kayra-action-menu.sh" manage &
        ;;
    "${system_menu[DEFAULT_APPS]}")
        # Default application per file type (~/.config/mimeapps.list).
        "/usr/local/bin/kayra-default-apps.sh" &
        ;;
    "${system_menu[SERVICES]}")
        "/usr/local/bin/kayra-show-services.sh" &
        ;;
    "${system_menu[HEALTH]}")
        # Health module preferences and, for administrators, the monitoring limits.
        "/usr/local/bin/kayra-health-settings.sh" &
        ;;
    "${system_menu[USERS]}")
        # Create users and manage the groups/passwords of other users.
        "/usr/local/bin/kayra-users-menu.sh" &
        ;;
    "${system_menu[SETTINGS]}")
        # Boolean settings submenu (automatic theme / updates).
        "/usr/local/bin/kayra-settings-menu.sh" &
        ;;
    "${system_menu[STARTUP]}")
        # User startup command manager.
        "/usr/local/bin/kayra-autostart.sh" menu &
        ;;
    "${system_menu[UPDATES]}")
        # Open the update list; it hands over to the confirmation flow.
        "/usr/local/bin/kayra-xbps-updates-menu.sh" &
        ;;
esac
