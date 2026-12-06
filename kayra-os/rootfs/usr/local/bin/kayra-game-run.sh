#!/usr/bin/env bash
#
# kayra-game-run.sh - Launch a game with a temporary Sway game profile.
#
# The launcher reads the profile for the selected output from
# ~/.config/kayra/game-mode.conf, captures the current adaptive_sync,
# allow_tearing and max_render_time values, applies the profile with
# swaymsg, runs the command through gamemoderun when it is installed, and
# restores the captured values when the command exits.
#
# It never writes ~/.config/sway/output.conf or any system file. The only
# persistent game mode file is the profile file managed by
# kayra-game-mode-menu.sh. A temporary state file makes the Waybar icon show
# that game mode is active for the duration of the game.
#
# GameMode is used automatically when gamemoderun exists. It is optional:
# without the package or without the gamemode group the game still runs.
#
# Profiles:
#   auto     VRR is supported -> smooth, otherwise off
#   smooth   adaptive_sync on,  allow_tearing no
#   tearing  adaptive_sync off, allow_tearing yes, max_render_time off
#   off      adaptive_sync off, allow_tearing no
#
# Usage:
#   kayra-game-run.sh [--output NAME] [--profile auto|smooth|tearing|off]
#       [--no-restore] -- COMMAND [args...]
#
#   Steam launch option:
#       kayra-game-run.sh %command%
#
# Used commands: swaymsg, jq, flock, gamemoderun (optional), id,
#                notify-send (via notify.sh), log (via klog.sh).

set -uo pipefail
export LC_ALL=C.UTF-8

source /usr/local/lib/kayra/i18n.sh
declare -n MSG=i18n_GAME_RUN

source /usr/local/lib/kayra/klog.sh
source /usr/local/lib/kayra/notify.sh
source /usr/local/lib/kayra/game-mode-conf.sh

OUTPUT=""
PROFILE=""
NO_RESTORE=0
APPLIED=0
OUTPUT_PROFILE=""

usage() {
    printf 'Usage: %s [--output NAME] [--profile auto|smooth|tearing|off]\n' "${0##*/}"
    printf '       [--no-restore] -- COMMAND [args...]\n'
}

while (( $# > 0 )); do
    case "$1" in
        --output)
            OUTPUT=${2:-}
            shift 2 || { usage >&2; exit 1; }
            ;;
        --output=*)
            OUTPUT=${1#--output=}
            shift
            ;;
        --profile)
            PROFILE=${2:-}
            shift 2 || { usage >&2; exit 1; }
            ;;
        --profile=*)
            PROFILE=${1#--profile=}
            shift
            ;;
        --no-restore)
            NO_RESTORE=1
            shift
            ;;
        --help|-h)
            usage
            exit 0
            ;;
        --)
            shift
            break
            ;;
        -*)
            printf 'Unknown option: %s\n' "$1" >&2
            usage >&2
            exit 1
            ;;
        *)
            break
            ;;
    esac
done

if (( $# == 0 )); then
    usage >&2
    exit 1
fi

# Environment defaults are applied after the command line so the explicit
# options keep precedence.
if [ -z "$OUTPUT" ]; then
    OUTPUT=${KAYRA_GAME_OUTPUT:-}
fi
if [ -z "$PROFILE" ]; then
    PROFILE=${KAYRA_GAME_PROFILE:-}
fi
if [ -n "$PROFILE" ] && ! gm_valid_profile "$PROFILE"; then
    printf 'Invalid profile: %s\n' "$PROFILE" >&2
    exit 1
fi

# Restore the captured output values unless --no-restore was requested.
# With --no-restore the state is converted to a toggle-owned state, so the
# user can turn game mode off from the icon later.
cleanup() {
    local rc=$?
    trap - EXIT INT TERM HUP

    if [ "$APPLIED" = 1 ]; then
        if [ "$NO_RESTORE" = 1 ]; then
            gm_state_write toggle "$$" "$OUTPUT" "$OUTPUT_PROFILE" \
                "$GM_OLD_SYNC" "$GM_OLD_TEARING" "$GM_OLD_MRT" >/dev/null 2>&1 ||
                log WARN "Could not keep game mode state for $OUTPUT" >&2
        else
            if gm_restore_state; then
                gm_state_clear
            else
                log ERROR "Could not restore display settings for $OUTPUT" >&2
                notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_RESTORE_FAILED]}"
            fi
        fi
    fi

    exit "$rc"
}

trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

# Serialize with the icon toggle and with other game launchers. Without the
# lock the game still starts, but the output is left untouched.
mkdir -p -- "$GM_STATE_DIR" 2>/dev/null || true
chmod 0700 -- "$GM_STATE_DIR" 2>/dev/null || true
exec 9>"$GM_LOCK_FILE" || true
if ! flock -n 9; then
    log WARN "Another game mode session is active; starting without output changes" >&2
    LOCKED=0
else
    LOCKED=1
fi

if [ "$LOCKED" = 1 ]; then
    gm_recover_stale_state

    if [ -z "$OUTPUT" ]; then
        OUTPUT=$(gm_focused_output)
    fi

    if ! gm_valid_output "$OUTPUT"; then
        log WARN "No active output found; starting without game mode" >&2
        OUTPUT=""
    fi
fi

if [ "$LOCKED" = 1 ] && [ -n "$OUTPUT" ] && ! gm_state_active; then
    if [ -z "$PROFILE" ]; then
        PROFILE=$(gm_profile_get "$OUTPUT") || PROFILE=auto
    fi
    gm_valid_profile "$PROFILE" || PROFILE=auto

    if gm_snapshot_output "$OUTPUT"; then
        if gm_apply_profile "$OUTPUT" "$PROFILE"; then
            OUTPUT_PROFILE=$GM_APPLIED_PROFILE
            if gm_state_write game-run "$$" "$OUTPUT" "$OUTPUT_PROFILE" \
                "$GM_OLD_SYNC" "$GM_OLD_TEARING" "$GM_OLD_MRT"; then
                APPLIED=1
                log INFO "Game mode enabled on $OUTPUT ($OUTPUT_PROFILE)" >&2
            else
                gm_restore_values "$OUTPUT" "$GM_OLD_SYNC" "$GM_OLD_TEARING" \
                    "$GM_OLD_MRT" >/dev/null 2>&1 || true
                log WARN "Could not save game mode state; starting without it" >&2
            fi
        else
            gm_restore_values "$OUTPUT" "$GM_OLD_SYNC" "$GM_OLD_TEARING" \
                "$GM_OLD_MRT" >/dev/null 2>&1 || true
            log WARN "Could not apply game profile $PROFILE; starting without it" >&2
        fi
    else
        log WARN "Could not read output $OUTPUT; starting without game mode" >&2
    fi
elif [ "$LOCKED" = 1 ] && gm_state_active; then
    log INFO "Game mode is already active; launching without changing it" >&2
fi

# Best-effort automatic group membership. The current session cannot gain the
# group without a new login, so the game still starts normally.
if command -v gamemoderun >/dev/null 2>&1 &&
   ! grep -qx gamemode <<<"$(id -nG 2>/dev/null | tr ' ' '\n')"; then
    log WARN "User is not in the gamemode group; log out and sign in again" >&2
    if source /usr/local/lib/kayra/admin.sh >/dev/null 2>&1 && is_kayra_admin; then
        (
            source /usr/local/lib/kayra/groups-client.sh >/dev/null 2>&1 || exit 0
            groups_add "$(id -un)" gamemode >/dev/null 2>&1 || true
        ) &
    fi
fi

# gamemoderun is used automatically when present. The launcher never depends
# on it: a missing package or a missing group still runs the command.
if command -v gamemoderun >/dev/null 2>&1; then
    gamemoderun "$@"
else
    "$@"
fi
exit $?
