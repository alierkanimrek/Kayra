#!/usr/bin/env bash
#
# kayra-game-mode-toggle.sh - Toggle the temporary game mode.
#
# Click action for the "custom/game-mode" Waybar module and the GAME_MODE
# keyboard shortcut. Turning game mode on snapshots the focused output,
# applies the profile from ~/.config/kayra/game-mode.conf and leaves the
# settings active until the user toggles it off again. Turning it off
# restores the captured values.
#
# The persistent Sway output fragment (output.conf) is never modified. The
# only persistent file touched here is the game mode profile file, which is
# written by kayra-game-mode-menu.sh, not by this toggle.
#
# Toggling game mode is silent. The launcher usage notification is shown by
# the settings menu when the game mode icon is made visible, not here.
#
# Used commands: swaymsg, jq, flock, notify-send (via notify.sh),
#                log (via klog.sh)
#
# Usage: kayra-game-mode-toggle.sh

set -uo pipefail
export LC_ALL=C.UTF-8

source /usr/local/lib/kayra/i18n.sh
declare -n MSG=i18n_GAME_MODE_TOGGLE

source /usr/local/lib/kayra/klog.sh
source /usr/local/lib/kayra/notify.sh
source /usr/local/lib/kayra/game-mode-conf.sh

# Serialize the toggle with kayra-game-run.sh. If another process owns the
# lock, leave the state alone.
mkdir -p -- "$GM_STATE_DIR" 2>/dev/null || exit 1
chmod 0700 -- "$GM_STATE_DIR" 2>/dev/null || true
exec 9>"$GM_LOCK_FILE" || exit 1
flock -n 9 || exit 0

# A launcher state whose process disappeared is not a valid game mode.
gm_recover_stale_state

if gm_state_active; then
    owner=$(gm_state_get OWNER)
    if [ "$owner" = "game-run" ]; then
        log INFO "Game mode is owned by a running game; toggle ignored" >&2
        exit 0
    fi

    if gm_restore_state; then
        gm_state_clear
        log INFO "Game mode disabled" >&2
    else
        log ERROR "Failed to restore the output after game mode" >&2
        notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_RESTORE_FAILED]}"
        exit 1
    fi
    exit 0
fi

OUTPUT=$(gm_focused_output)
if ! gm_valid_output "$OUTPUT"; then
    log ERROR "No active output found for game mode" >&2
    notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_NO_OUTPUT]}"
    exit 1
fi

PROFILE=$(gm_profile_get "$OUTPUT") || PROFILE=auto

if ! gm_snapshot_output "$OUTPUT"; then
    log ERROR "Could not snapshot output $OUTPUT" >&2
    notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_NO_OUTPUT]}"
    exit 1
fi

if ! gm_apply_profile "$OUTPUT" "$PROFILE"; then
    # Undo a partial apply before reporting the failure.
    gm_restore_values "$OUTPUT" "$GM_OLD_SYNC" "$GM_OLD_TEARING" "$GM_OLD_MRT" \
        >/dev/null 2>&1 || true
    log ERROR "Could not apply game profile $PROFILE on $OUTPUT" >&2
    notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_APPLY_FAILED]}"
    exit 1
fi

if ! gm_state_write toggle "$$" "$OUTPUT" "$GM_APPLIED_PROFILE" \
    "$GM_OLD_SYNC" "$GM_OLD_TEARING" "$GM_OLD_MRT"; then
    gm_restore_values "$OUTPUT" "$GM_OLD_SYNC" "$GM_OLD_TEARING" "$GM_OLD_MRT" \
        >/dev/null 2>&1 || true
    log ERROR "Could not save the game mode state" >&2
    notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_APPLY_FAILED]}"
    exit 1
fi

log INFO "Game mode enabled on $OUTPUT ($GM_APPLIED_PROFILE)" >&2
exit 0
