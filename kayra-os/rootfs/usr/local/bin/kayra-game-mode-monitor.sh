#!/usr/bin/env bash
#
# kayra-game-mode-monitor.sh - Waybar status producer for "custom/game-mode".
#
# The module is always present in the Waybar configuration. It reports an
# empty hidden JSON object when the game_mode_icon setting in
# ~/.config/kayra/settings.conf is not true, so the icon takes no space by
# default.
#
# Visible states:
#   on  - a temporary game mode is active (toggle or kayra-game-run.sh)
#   off - no game mode is active
#
# The tooltip shows the state, the effective profile and the right-click
# hint. It deliberately does not contain the launcher usage text; that is
# shown once when the icon is switched on.
#
# Used commands: jq, grep, awk, sleep, printf (via bash),
#                settings-conf.sh (conf_get), single-instance.sh.
#
# Usage: kayra-game-mode-monitor.sh

export LC_ALL=C.UTF-8

source /usr/local/lib/kayra/single-instance.sh
single_instance

source /usr/local/lib/kayra/klog.sh
source /usr/local/lib/kayra/i18n.sh
source /usr/local/lib/kayra/settings-conf.sh
source /usr/local/lib/kayra/game-mode-conf.sh
declare -n MSG=i18n_GAME_MODE_MONITOR

ICON=$(printf '%b' '\U000F0297')  # md-gamepad_variant
POLL_INTERVAL=1
LAST_STATUS=""

profile_label() {
    case "${1:-}" in
        auto)    printf '%s' "${MSG[PROFILE_AUTO]}" ;;
        smooth)  printf '%s' "${MSG[PROFILE_SMOOTH]}" ;;
        tearing) printf '%s' "${MSG[PROFILE_TEARING]}" ;;
        off)     printf '%s' "${MSG[PROFILE_OFF]}" ;;
        *)       printf '%s' "${1:-}" ;;
    esac
}

emit_state() {
    local profile tooltip status

    if [[ "$(conf_get game_mode_icon | head -n1)" != "true" ]]; then
        if [[ "$LAST_STATUS" != "hidden" ]]; then
            log INFO "Game mode icon hidden (disabled)" >&2
            LAST_STATUS="hidden"
        fi
        jq -nc '{"text":"","tooltip":"","class":"hidden"}'
        return
    fi

    # A launcher state whose process disappeared must not stay green forever.
    gm_recover_stale_state

    if gm_state_active; then
        profile=$(gm_state_get PROFILE)
        profile=$(profile_label "$profile")
        tooltip=$(i18n_template "${MSG[TOOLTIP_ON]}" PROFILE="$profile")
        status="on"
    else
        tooltip="${MSG[TOOLTIP_OFF]}"
        status="off"
    fi

    if [[ "$LAST_STATUS" != "$status" ]]; then
        log INFO "Game mode status changed: $status" >&2
        LAST_STATUS="$status"
    fi

    jq -nc --arg icon "$ICON" --arg tooltip "$tooltip" --arg class "$status" \
        '{"text": $icon, "tooltip": $tooltip, "class": $class}'
}

log INFO "Game mode monitor started" >&2

while :; do
    emit_state
    sleep "$POLL_INTERVAL"
done
