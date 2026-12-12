#!/usr/bin/env bash
#
# kayra-settings-menu.sh - Kayra OS boolean settings menu (opened from the system menu).
#
# Lists the boolean settings of ~/.config/kayra/settings.conf in a fuzzel
# dmenu, each prefixed with its state icon (true = radio_button_checked,
# false = radio_button_unchecked, same glyphs as removable-menu.sh).
# Selecting an entry toggles the value (true <-> false) and saves it.
#
# Currently: the action tracking master switch, automatic theme switching,
# Alacritty automatic theming, interface animations, automatic paste after a
# clipboard copy, the airplane mode icon,
# the game mode icon, the screen recording icon, hiding the initial setup
# entries from the system menu, showing health information, and muting health
# notifications in game mode for every user; automatic package update checks
# and opt-in background downloads for kayra-admin members.
#
# Add a user setting to USER_SETTING_KEYS or an admin-only setting to
# ADMIN_SETTING_KEYS, and its translated label as [LABEL_<key>] in
# i18n_SETTINGS_MENU (lang/en.sh, lang/tr.sh).
#
# Used commands: fuzzel, pkill, grep, sed, awk, printf,
#                kayra-action-menu.sh clear, notify-send (via notify.sh)
#

set -euo pipefail
export LC_ALL=C.UTF-8

SCRIPT_DIR="$(dirname "$(readlink -f "$0")")"

# Provides conf_get / conf_set and CONFIG_FILE
source /usr/local/lib/kayra/settings-conf.sh

# Provides is_kayra_admin for the admin-only package settings
source /usr/local/lib/kayra/admin.sh

# Localization strings
source /usr/local/lib/kayra/i18n.sh
declare -n MSG=i18n_SETTINGS_MENU

# Logging and notifications
source /usr/local/lib/kayra/klog.sh
source /usr/local/lib/kayra/notify.sh

# ------------------------------------------------------------------
# Settings registry - add new boolean settings to the matching list
# ------------------------------------------------------------------
# Available to every user.
USER_SETTING_KEYS=(
    auto_theme
    alacritty_auto_theme
    animations
    clipboard_paste_on_select
    plane_mode_icon
    game_mode_icon
    record_icon
    hide_setup_items
    show_health_info
    health_notify_game_mode
    actions_watch_enabled
)

# Admin-only: these settings drive kayra-package-services, whose socket is
# restricted to kayra-admin. They are appended as normal menu rows for admins;
# there is no separator line.
ADMIN_SETTING_KEYS=(
    auto_update
    auto_download
)

# Optional display labels; missing keys fall back to the key name
declare -A SETTING_LABELS=()

# Defaults used when the key is missing from an older settings file. Every
# other setting falls back to false.
declare -A SETTING_DEFAULTS=(
    [actions_watch_enabled]="true"
    [alacritty_auto_theme]="true"
    [animations]="true"
    [record_icon]="true"
    [show_health_info]="false"
    [health_notify_game_mode]="true"
)

# State icons (Nerd Font, matched to the removable storage menu)
ICON_TRUE=$(printf '%b' '\U000F043E')     # radio_button_checked
ICON_FALSE=$(printf '%b' '\U000F043D')    # radio_button_unchecked

# Applies the generated motion stylesheets after the animations setting
# changes. The script is a short-lived helper, not a service.
APPLY_ANIMATIONS="/usr/local/bin/kayra-animations-apply.sh"

# Applies the current theme colors and shell font to Alacritty when the
# automatic theming setting is enabled. It is only called from this menu, not
# at session startup.
SYNC_ALACRITTY="/usr/local/bin/kayra-alacritty-sync.sh"

# Reads a boolean setting, prints "true" or "false"
setting_get() {
    local key="$1"
    local default="${SETTING_DEFAULTS[$key]:-false}"
    local value
    value=$(conf_get "$key" || true)
    value=${value%%$'\n'*}
    if [ -z "$value" ]; then
        printf '%s\n' "$default"
    elif [ "$value" = "true" ]; then
        printf 'true\n'
    else
        printf 'false\n'
    fi
}

# Writes a boolean setting, creating the file/entry when missing
setting_set() {
    local key="$1"
    local value="$2"

    mkdir -p "$(dirname "$CONFIG_FILE")"
    if [ ! -f "$CONFIG_FILE" ]; then
        touch "$CONFIG_FILE"
    fi

    if grep -q "^${key}=" "$CONFIG_FILE"; then
        conf_set "$key" "$value"
    else
        printf '%s="%s"\n' "$key" "$value" >>"$CONFIG_FILE"
    fi
}

# Flips true <-> false and prints the new value
setting_toggle() {
    local key="$1"
    local current
    current=$(setting_get "$key")

    local new_value="true"
    [ "$current" = "true" ] && new_value="false"

    setting_set "$key" "$new_value"
    echo "$new_value"
}

# ------------------------------------------------------------------
# Build the menu entries
# ------------------------------------------------------------------
declare -a MENU_LINES=()
declare -a MENU_KEYS=()

# Append one setting row to the parallel MENU_LINES / MENU_KEYS arrays.
add_setting_line() {
    local key="$1"
    local current icon label

    current=$(setting_get "$key")

    if [ "$current" = "true" ]; then
        icon="$ICON_TRUE"
    else
        icon="$ICON_FALSE"
    fi

    label="${MSG[LABEL_${key}]:-${SETTING_LABELS[$key]:-$key}}"

    MENU_LINES+=("${icon} ${label}")
    MENU_KEYS+=("$key")
}

for key in "${USER_SETTING_KEYS[@]}"; do
    add_setting_line "$key"
done

# Admin-only package settings are appended as normal rows; no separator line.
if is_kayra_admin; then
    for key in "${ADMIN_SETTING_KEYS[@]}"; do
        add_setting_line "$key"
    done
fi

if [ "${#MENU_LINES[@]}" -eq 0 ]; then
    echo "${MSG[MSG_NO_ITEMS]:-No settings found}" >&2
    exit 1
fi

# Close any open fuzzel menu before showing a new one
pkill -x fuzzel 2>/dev/null || true

# Window width of the longest menu entry (Nerd Font glyphs are one cell)
MAX_WIDTH=$(printf '%s\n' "${MENU_LINES[@]}" | awk '{ n = length($0) + 2; if (n > m) m = n } END { print m+0 }')

# --- Show the menu ------------------------------------------------
SELECTED=$(printf '%s\n' "${MENU_LINES[@]}" | fuzzel --dmenu --log-no-syslog --width="$MAX_WIDTH" --hide-prompt "$@") || true

[ -z "$SELECTED" ] && exit 0

# Find the index of the selected line
SELECTED_INDEX=-1
for i in "${!MENU_LINES[@]}"; do
    if [ "${MENU_LINES[$i]}" = "$SELECTED" ]; then
        SELECTED_INDEX=$i
        break
    fi
done

[ "$SELECTED_INDEX" -lt 0 ] && exit 0

TARGET_KEY="${MENU_KEYS[$SELECTED_INDEX]}"
NEW_VALUE=$(setting_toggle "$TARGET_KEY")

log INFO "Setting $TARGET_KEY toggled to $NEW_VALUE"

# Turning the action tracking master switch off also clears the pending list.
if [ "$TARGET_KEY" = "actions_watch_enabled" ] && [ "$NEW_VALUE" = "false" ]; then
    /usr/local/bin/kayra-action-menu.sh clear >/dev/null 2>&1 || true
fi

# The animations setting changes generated stylesheets and GTK settings. Apply
# it now; a failure reverts the value so the menu and the files stay in sync.
if [ "$TARGET_KEY" = "animations" ]; then
    if ! "$APPLY_ANIMATIONS"; then
        setting_toggle "$TARGET_KEY" >/dev/null
        log ERROR "could not apply the animation setting, value reverted"
        notify_error "${MSG[NOTIFY_TITLE]}" \
            "${MSG[MSG_APPLY_FAILED]:-Could not apply the setting}"
        exit 1
    fi
fi

# Alacritty theming is opt-in and depends on the global auto_theme switch.
# Enabling it applies the current colors and shell font once. Disabling it only
# stops future updates; the last values stay in place.
if [ "$TARGET_KEY" = "alacritty_auto_theme" ] && [ "$NEW_VALUE" = "true" ]; then
    if [ "$(setting_get auto_theme)" = "true" ]; then
        if "$SYNC_ALACRITTY" all; then
            :
        else
            rc=$?
            if [ "$rc" -ne 1 ]; then
                setting_toggle "$TARGET_KEY" >/dev/null
                log ERROR "could not apply the Alacritty theme, value reverted"
                notify_error "${MSG[NOTIFY_TITLE]}" \
                    "${MSG[MSG_APPLY_FAILED]:-Could not apply the setting}"
                exit 1
            fi
        fi
    else
        notify_info "${MSG[NOTIFY_TITLE]}" \
            "${MSG[MSG_ALACRITTY_NEEDS_AUTO_THEME]}"
    fi
fi

# Turning the global switch back on applies Alacritty once as well.
if [ "$TARGET_KEY" = "auto_theme" ] && [ "$NEW_VALUE" = "true" ] &&
   [ "$(setting_get alacritty_auto_theme)" = "true" ]; then
    if "$SYNC_ALACRITTY" all; then
        :
    else
        rc=$?
        [ "$rc" -eq 1 ] ||
            log WARN "could not sync Alacritty with the theme (exit $rc)"
    fi
fi

# game_mode_icon explains the launcher once when the icon is made visible.
# Turning it off is silent. hide_setup_items only changes the next system menu,
# so it does not need a notification either.
if [ "$TARGET_KEY" = "game_mode_icon" ]; then
    if [ "$NEW_VALUE" = "true" ]; then
        notify_info "${MSG[GAME_MODE_TITLE]}" "${MSG[MSG_GAME_MODE_ICON_SHOWN]}"
    fi
elif [ "$TARGET_KEY" != "hide_setup_items" ]; then
    TARGET_LABEL="${MSG[LABEL_${TARGET_KEY}]:-${SETTING_LABELS[$TARGET_KEY]:-$TARGET_KEY}}"

    STATE_LABEL="${MSG[STATE_ON]}"
    [ "$NEW_VALUE" = "false" ] && STATE_LABEL="${MSG[STATE_OFF]}"

    # The notification is sent in the background, the menu script does not wait
    # for the user. The undo button switches the setting back.
    (
        ACTION=$(notify_action "${MSG[NOTIFY_TITLE]}" \
            "$(i18n_template "${MSG[MSG_TOGGLED]}" LABEL="$TARGET_LABEL" STATE="$STATE_LABEL")" \
            "undo=${MSG[ACTION_UNDO]}")

        if [ "$ACTION" = "undo" ]; then
            setting_toggle "$TARGET_KEY" >/dev/null
            if [ "$TARGET_KEY" = "animations" ]; then
                "$APPLY_ANIMATIONS" >/dev/null 2>&1 ||
                    log ERROR "could not re-apply the animation setting"
            fi
            log INFO "Setting $TARGET_KEY toggled back by the user"
        fi
    ) &
fi

exit 0
