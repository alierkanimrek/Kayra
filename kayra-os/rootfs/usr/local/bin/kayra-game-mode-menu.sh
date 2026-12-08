#!/usr/bin/env bash
#
# kayra-game-mode-menu.sh - Edit the game mode profile of one output.
#
# Opened by the right-click action of the Waybar game mode icon and by the
# "Gaming" entry of the display settings menu. The selected profile is saved
# in ~/.config/kayra/game-mode.conf. It is never written to the Sway output
# fragment, so the normal desktop settings stay untouched.
#
# When a game mode session is already active for the same output, the new
# profile is applied live as well. Otherwise the profile is only stored for
# the next kayra-game-run.sh launch or icon toggle.
#
# Used commands: fuzzel, pkill, swaymsg, awk, printf, jq (via notify.sh),
#                notify-send (via notify.sh), log (via klog.sh)
#
# Usage: kayra-game-mode-menu.sh [--output NAME]

set -uo pipefail
export LC_ALL=C.UTF-8

source /usr/local/lib/kayra/i18n.sh
declare -n MSG=i18n_GAME_MODE_MENU

source /usr/local/lib/kayra/klog.sh
source /usr/local/lib/kayra/notify.sh
source /usr/local/lib/kayra/game-mode-conf.sh

ICON_CHECK=$(printf '%b' '\U0000E5CA')  # check

OUTPUT=""
while (( $# > 0 )); do
    case "$1" in
        --output)
            OUTPUT=${2:-}
            shift 2 || { echo "Missing value for --output" >&2; exit 1; }
            ;;
        --output=*)
            OUTPUT=${1#--output=}
            shift
            ;;
        --help|-h)
            printf 'Usage: %s [--output NAME]\n' "${0##*/}"
            exit 0
            ;;
        *)
            echo "Unknown argument: $1" >&2
            exit 1
            ;;
    esac
done

if [ -z "$OUTPUT" ]; then
    OUTPUT=$(gm_focused_output)
fi
if ! gm_valid_output "$OUTPUT"; then
    log ERROR "No active output found for game mode profile" >&2
    notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_NO_OUTPUT]}"
    exit 1
fi

CURRENT=$(gm_profile_get "$OUTPUT") || CURRENT=auto

profile_label() {
    case "${1:-}" in
        auto)    printf '%s' "${MSG[PROFILE_AUTO]}" ;;
        smooth)  printf '%s' "${MSG[PROFILE_SMOOTH]}" ;;
        tearing) printf '%s' "${MSG[PROFILE_TEARING]}" ;;
        off)     printf '%s' "${MSG[PROFILE_OFF]}" ;;
        *)       printf '%s' "${1:-}" ;;
    esac
}

declare -a PROFILE_IDS=(auto smooth tearing off)
declare -a MENU_LINES=()
declare -A MENU_MAP=()

for profile in "${PROFILE_IDS[@]}"; do
    label=$(profile_label "$profile")
    mark=""
    [ "$profile" = "$CURRENT" ] && mark="$ICON_CHECK "
    line="$mark$label"
    MENU_LINES+=("$line")
    MENU_MAP["$line"]="$profile"
done

pkill -x fuzzel 2>/dev/null || true; [[ ${KAYRA_MOVE_POINTER:-0} == 1 ]] && swaymsg seat - cursor move 0 50 >/dev/null 2>&1 || true
MAX_WIDTH=$(printf '%s\n' "${MENU_LINES[@]}" | awk '{ n = length($0) - 1 + 3; if (n > m) m = n } END { print m+0 }')
SELECTED=$(printf '%s\n' "${MENU_LINES[@]}" \
    | fuzzel --dmenu --log-no-syslog --minimal-lines --hide-prompt \
        --width="$MAX_WIDTH") || true
unset KAYRA_MOVE_POINTER
[ -z "$SELECTED" ] && exit 0

PROFILE=${MENU_MAP[$SELECTED]:-}
if ! gm_valid_profile "$PROFILE"; then
    log WARN "Invalid game mode profile selected" >&2
    exit 0
fi
PROFILE_LABEL=$(profile_label "$PROFILE")

if ! gm_profile_set "$OUTPUT" "$PROFILE"; then
    log ERROR "Could not save game mode profile for $OUTPUT" >&2
    notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_SAVE_FAILED]}"
    exit 1
fi

log INFO "Game mode profile for $OUTPUT set to $PROFILE" >&2

if gm_state_active; then
    STATE_OUTPUT=$(gm_state_get OUTPUT)
    if [ "$STATE_OUTPUT" = "$OUTPUT" ]; then
        if gm_apply_profile "$OUTPUT" "$PROFILE"; then
            gm_state_update_profile "$GM_APPLIED_PROFILE" || true
        else
            log ERROR "Could not apply game profile $PROFILE on $OUTPUT" >&2
            notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_APPLY_FAILED]}"
            exit 1
        fi
    fi
fi

notify_ok "${MSG[NOTIFY_TITLE]}" \
    "$(i18n_template "${MSG[MSG_SAVED]}" NAME="$OUTPUT" PROFILE="$PROFILE_LABEL")"
exit 0
