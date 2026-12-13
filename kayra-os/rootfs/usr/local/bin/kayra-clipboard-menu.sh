#!/usr/bin/env bash
#
# kayra-clipboard-menu.sh - Clipboard history menu for Sway and Waybar.
#
# The default (copy) mode shows the cliphist entries in a fuzzel menu and
# copies the selected entry back to the clipboard. It has no other action:
# cancelling the menu or an empty history leaves the clipboard untouched.
# When clipboard_paste_on_select is true, the separate autopaste helper is
# called after a successful copy; the copy menu itself never sends keys.
#
# "manage" mode is the right-click management menu. It deletes a single
# history entry or clears the whole history. It never copies or pastes.
#
# The list is long and variable, so the search prompt stays visible and the
# menu height is left to fuzzel. The entry ID is hidden with --with-nth and
# the selection is mapped back with --index; the width is measured from the
# displayed preview only.
#
# Commands used: cliphist, fuzzel, wl-copy, pkill, swaymsg, awk, printf,
#                notify-send (through notify.sh).
# Used libraries: klog.sh, i18n.sh, settings-conf.sh, notify.sh.
#
# Usage:
#   kayra-clipboard-menu.sh          # copy mode (left click / Mod4+Control+v)
#   kayra-clipboard-menu.sh manage   # management mode (Waybar right click)

set -uo pipefail
export LC_ALL=C.UTF-8

source /usr/local/lib/kayra/klog.sh
source /usr/local/lib/kayra/i18n.sh
source /usr/local/lib/kayra/settings-conf.sh
source /usr/local/lib/kayra/notify.sh
declare -n MSG=i18n_CLIPBOARD_MENU

MODE=${1:-copy}

# Symbols Nerd Font Mono (MDI) codepoints for the management menu rows.
ICON_DELETE=$(printf '%b' '\U000F01B4')   # delete
ICON_CLEAR=$(printf '%b' '\U000F01B4')    # delete (clear all)
ICON_TRUE=$(printf '%b' '\U000F043E')    # radio_button_checked
ICON_FALSE=$(printf '%b' '\U000F043D')   # radio_button_unchecked

ORIG=()
DISPLAY=()
SELECTED_INDEX=""
MAX_WIDTH=0

# Reads the cliphist entries into the global ORIG and DISPLAY arrays.
# ORIG keeps the original "id<TAB>preview" line for decode/delete; DISPLAY
# holds the same line with a sanitized preview for fuzzel. The ID stays in
# both so --with-nth can hide it and --index can map the choice back.
load_entries() {
    local out db

    ORIG=()
    DISPLAY=()

    if ! out=$(cliphist list 2>/dev/null); then
        # A fresh profile has no database yet; that is an empty history,
        # not an error. cliphist creates the file on the first store.
        db="${XDG_CACHE_HOME:-${HOME:-}/.cache}/cliphist/db"
        [ -f "$db" ] || return 0
        log ERROR "Failed to read the clipboard history" >&2
        return 1
    fi

    [ -n "$out" ] || return 0

    mapfile -t ORIG <<<"$out"
    mapfile -t DISPLAY < <(
        printf '%s\n' "${ORIG[@]}" | awk -F'\t' '
            BEGIN { OFS = "\t" }
            {
                preview = $2
                gsub(/\033\[[0-9;?]*[A-Za-z]/, "", preview)
                gsub(/[[:cntrl:]]/, " ", preview)
                print $1, preview
            }'
    )
}

# Prints the fuzzel width from the preview column of DISPLAY.
measure_width() {
    printf '%s\n' "${DISPLAY[@]}" | awk -F'\t' '
        { n = length($2) + 3; if (n > m) m = n }
        END { print m + 0 }'
}

# Prints true when automatic paste is enabled. The settings menu writes
# true/false; an older file without the key means false.
paste_enabled() {
    local value
    value=$(conf_get clipboard_paste_on_select 2>/dev/null) || value=""
    value=${value%%$'\n'*}
    [ "$value" = "true" ]
}

# Saves the automatic paste setting. The key may be missing in an older
# settings file, so create the line when needed.
set_paste_setting() {
    local value=$1

    mkdir -p "$(dirname -- "$CONFIG_FILE")" || return 1
    [ -f "$CONFIG_FILE" ] || touch "$CONFIG_FILE" || return 1

    if grep -q '^clipboard_paste_on_select=' "$CONFIG_FILE"; then
        conf_set clipboard_paste_on_select "$value"
    else
        printf 'clipboard_paste_on_select="%s"\n' "$value" >>"$CONFIG_FILE"
    fi
}

# Flips the automatic paste setting and reports the new state.
toggle_paste() {
    local new_value=false

    paste_enabled || new_value=true
    if ! set_paste_setting "$new_value"; then
        log ERROR "Failed to save clipboard_paste_on_select" >&2
        notify_error "${MSG[MANAGE_TITLE]}" "${MSG[AUTOPASTE_SAVE_FAILED]}"
        exit 1
    fi

    if [ "$new_value" = true ]; then
        notify_info "${MSG[MANAGE_TITLE]}" "${MSG[AUTOPASTE_ENABLED]}"
    else
        notify_info "${MSG[MANAGE_TITLE]}" "${MSG[AUTOPASTE_DISABLED]}"
    fi
}

# Shows the entry list and stores the selected zero-based index in
# SELECTED_INDEX. Prints nothing. Returns 1 when the menu was cancelled.
select_entry() {
    local prompt=$1
    local rc

    MAX_WIDTH=$(measure_width)
    pkill -x fuzzel 2>/dev/null || true
    [[ ${KAYRA_MOVE_POINTER:-0} == 1 ]] && swaymsg seat - cursor move 0 50 >/dev/null 2>&1 || true

    SELECTED_INDEX=$(printf '%s\n' "${DISPLAY[@]}" |
        fuzzel --dmenu --anchor=top-right --log-no-syslog \
            --with-nth=2 --index --width="$MAX_WIDTH" --prompt="$prompt")
    rc=$?
    unset KAYRA_MOVE_POINTER
    (( rc == 0 )) || return 1

    [[ $SELECTED_INDEX =~ ^[0-9]+$ ]] || return 1
    local idx=$((10#$SELECTED_INDEX))
    (( idx < ${#ORIG[@]} )) || return 1
    SELECTED_INDEX=$idx
    return 0
}

# Default mode: copy the selected entry and stop. The optional autopaste
# helper is a separate script; it is only called when the user enabled it.
copy_mode() {
    local line paste_on_select

    if ! load_entries; then
        notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[LIST_FAILED]}"
        exit 1
    fi

    # An empty history is not an error: keep the clipboard and close silently.
    [ "${#ORIG[@]}" -gt 0 ] || exit 0

    select_entry "${MSG[PROMPT_SEARCH]}" || exit 0
    line=${ORIG[$SELECTED_INDEX]}

    if ! printf '%s\n' "$line" | cliphist decode | wl-copy; then
        log ERROR "Failed to copy the selected clipboard entry" >&2
        exit 1
    fi

    paste_on_select=$(conf_get clipboard_paste_on_select 2>/dev/null) || paste_on_select=""
    if [ "${paste_on_select,,}" = "true" ]; then
        /usr/local/bin/kayra-clipboard-autopaste.sh || true
    fi
}

# Management mode: delete one entry or clear the whole history. It never
# touches the clipboard.
manage_mode() {
    local sel paste_label delete_label="" clear_label=""
    local -a actions=()

    if ! load_entries; then
        notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[LIST_FAILED]}"
        exit 1
    fi

    if paste_enabled; then
        paste_label="$ICON_TRUE ${MSG[ACTION_AUTOPASTE]}"
    else
        paste_label="$ICON_FALSE ${MSG[ACTION_AUTOPASTE]}"
    fi
    actions+=("$paste_label")

    # The automatic paste switch stays available even when the history is
    # empty; the history actions only appear when there is something to act on.
    if [ "${#ORIG[@]}" -gt 0 ]; then
        delete_label="$ICON_DELETE ${MSG[ACTION_DELETE_ENTRY]}"
        clear_label="$ICON_CLEAR ${MSG[ACTION_CLEAR_ALL]}"
        actions+=("$delete_label" "$clear_label")
    fi

    pkill -x fuzzel 2>/dev/null || true
    [[ ${KAYRA_MOVE_POINTER:-0} == 1 ]] && swaymsg seat - cursor move 0 50 >/dev/null 2>&1 || true
    sel=$(printf '%s\n' "${actions[@]}" |
        fuzzel --dmenu --anchor=top-right --log-no-syslog --minimal-lines \
            --prompt="${MSG[MANAGE_TITLE]}: ")
    [[ $? -eq 0 ]] || { unset KAYRA_MOVE_POINTER; exit 0; }
    unset KAYRA_MOVE_POINTER

    case "$sel" in
        "$paste_label") toggle_paste ;;
        "$delete_label") [ -n "$delete_label" ] && delete_entry ;;
        "$clear_label") [ -n "$clear_label" ] && clear_history ;;
        *) exit 0 ;;
    esac
    exit 0
}

delete_entry() {
    local line

    if ! load_entries; then
        notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[LIST_FAILED]}"
        exit 1
    fi

    if [ "${#ORIG[@]}" -eq 0 ]; then
        notify_info "${MSG[NOTIFY_TITLE]}" "${MSG[EMPTY_HISTORY]}"
        exit 0
    fi

    select_entry "${MSG[PROMPT_DELETE_ENTRY]}" || exit 0
    line=${ORIG[$SELECTED_INDEX]}

    if printf '%s\n' "$line" | cliphist delete; then
        notify_ok "${MSG[NOTIFY_TITLE]}" "${MSG[DELETED]}"
    else
        log ERROR "Failed to delete the selected clipboard entry" >&2
        notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[DELETE_FAILED]}"
        exit 1
    fi
}

clear_history() {
    local action

    # A single action button is enough; closing the notification cancels.
    NOTIFY_ICON='\U000F01B4'
    action=$(notify_action "${MSG[CONFIRM_CLEAR_TITLE]}" "${MSG[CONFIRM_CLEAR]}" \
        "clear=${MSG[ACTION_CLEAR]}") || action=""
    [ "$action" = "clear" ] || exit 0

    if cliphist wipe; then
        notify_ok "${MSG[NOTIFY_TITLE]}" "${MSG[CLEARED]}"
    else
        log ERROR "Failed to clear the clipboard history" >&2
        notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[CLEAR_FAILED]}"
        exit 1
    fi
}

case "$MODE" in
    copy) copy_mode ;;
    manage) manage_mode ;;
    *)
        printf 'Usage: %s [manage]\n' "$0" >&2
        exit 2
        ;;
esac
