#!/usr/bin/env bash
#
# kayra-screenshot.sh - Screenshot helper for Sway.
#
# Captures the whole screen, a region selected with slurp or the focused
# window. The result is either saved to the screenshot directory or copied to
# the clipboard, and every action is reported through notify.sh.
#
# Modes:
#   full         Capture every output and save it as a PNG.
#   region       Select a region with slurp and save it.
#   window       Capture the focused window and save it.
#   copy         Capture every output into the clipboard.
#   copy-region  Select a region and copy it into the clipboard.
#   edit         Select a region, open it in swappy and save the result.
#
# Files are saved to $KAYRA_SCREENSHOT_DIR, or to the XDG Pictures directory
# when the variable is not set. All saving modes (full, region, window, edit)
# use that directory; copy modes write to the clipboard only. The directory is
# created when it is missing.
#
# Usage:
#   kayra-screenshot.sh [full|region|window|copy|copy-region|edit]
#
# Commands used: grim, slurp, swappy, wl-copy, swaymsg, jq, date, mkdir, head
# Used libraries: klog.sh, i18n.sh, notify.sh, xdg-dirs.sh
#

set -uo pipefail
export LC_ALL=C.UTF-8

source /usr/local/lib/kayra/klog.sh
source /usr/local/lib/kayra/i18n.sh
source /usr/local/lib/kayra/notify.sh
source /usr/local/lib/kayra/xdg-dirs.sh
declare -n MSG=i18n_SCREENSHOT

# Symbols Nerd Font Mono "photo_camera" glyph for the notifications.
export NOTIFY_ICON=$(printf '%b' '\U000F0100')

MODE=${1:-full}
OUT_DIR=${KAYRA_SCREENSHOT_DIR:-"$(xdg_dir PICTURES)"}

# Print the usage line and stop on an unknown mode.
usage_error() {
    printf '%s\n' "${MSG[USAGE]}" >&2
    log ERROR "Invalid screenshot mode: ${MODE:-<empty>}"
    notify_error "${MSG[NOTIFY_TITLE]}" \
        "$(i18n_template "${MSG[INVALID_MODE]}" "MODE=${MODE:-}")"
    exit 2
}

# Report a failure with a localized message and an English log line.
fail() {
    local message=$1 log_message=$2
    log ERROR "$log_message"
    notify_error "${MSG[NOTIFY_TITLE]}" "$message"
    exit 1
}

# Print a new PNG path in OUT_DIR. A numeric suffix keeps the name unique.
new_file() {
    local stamp base candidate n=0
    stamp=$(date '+%Y-%m-%d_%H-%M-%S')
    base="$OUT_DIR/screenshot-$stamp"
    candidate="$base.png"
    while [[ -e $candidate ]]; do
        n=$((n + 1))
        candidate="$base-$n.png"
    done
    printf '%s' "$candidate"
}

# Print the geometry of the focused window for grim -g.
window_geometry() {
    swaymsg -t get_tree 2>/dev/null |
        jq -r '.. | objects |
               select(.focused == true and .window != null) |
               "\(.rect.x),\(.rect.y) \(.rect.width)x\(.rect.height)"' |
        head -n1
}

# Notify that a screenshot file was written.
saved_notify() {
    local file=$1
    log INFO "Screenshot saved: $file"
    notify_ok "${MSG[NOTIFY_TITLE]}" \
        "$(i18n_template "${MSG[SAVED]}" "PATH=$file")"
}

# Notify that the clipboard now holds a screenshot.
copied_notify() {
    log INFO "Screenshot copied to the clipboard"
    notify_ok "${MSG[NOTIFY_TITLE]}" "${MSG[COPIED]}"
}

# Select a region. Returns 2 when the selection was cancelled.
select_region() {
    local geometry
    if ! geometry=$(slurp); then
        return 2
    fi
    printf '%s' "$geometry"
}

case "$MODE" in
    full|region|window|copy|copy-region|edit) ;;
    *) usage_error ;;
esac

case "$MODE" in
    full|region|window|edit)
        if ! mkdir -p -- "$OUT_DIR"; then
            log ERROR "Cannot create screenshot directory: $OUT_DIR"
            notify_error "${MSG[NOTIFY_TITLE]}" \
                "$(i18n_template "${MSG[DIR_FAILED]}" "PATH=$OUT_DIR")"
            exit 1
        fi
        ;;
esac

case "$MODE" in
    full)
        file=$(new_file)
        if ! grim "$file"; then
            fail "${MSG[SAVE_FAILED]}" "grim failed: $file"
        fi
        saved_notify "$file"
        ;;

    region)
        file=$(new_file)
        geometry=$(select_region) || {
            log DEBUG "Region selection cancelled"
            exit 0
        }
        if ! grim -g "$geometry" "$file"; then
            fail "${MSG[SAVE_FAILED]}" "grim failed: $file"
        fi
        saved_notify "$file"
        ;;

    window)
        geometry=$(window_geometry)
        if [[ -z $geometry ]]; then
            fail "${MSG[WINDOW_NOT_FOUND]}" "No focused window found"
        fi
        file=$(new_file)
        if ! grim -g "$geometry" "$file"; then
            fail "${MSG[SAVE_FAILED]}" "grim failed: $file"
        fi
        saved_notify "$file"
        ;;

    copy)
        if ! grim - | wl-copy; then
            fail "${MSG[COPY_FAILED]}" "Could not copy the screenshot to the clipboard"
        fi
        copied_notify
        ;;

    copy-region)
        geometry=$(select_region) || {
            log DEBUG "Region selection cancelled"
            exit 0
        }
        if ! grim -g "$geometry" - | wl-copy; then
            fail "${MSG[COPY_FAILED]}" "Could not copy the screenshot to the clipboard"
        fi
        copied_notify
        ;;

    edit)
        file=$(new_file)
        geometry=$(select_region) || {
            log DEBUG "Region selection cancelled"
            exit 0
        }
        if ! grim -g "$geometry" - | swappy -f - -o "$file"; then
            fail "${MSG[SAVE_FAILED]}" "swappy failed: $file"
        fi
        if [[ ! -f $file ]]; then
            fail "${MSG[SAVE_FAILED]}" "swappy did not write the output file: $file"
        fi
        saved_notify "$file"
        ;;
esac
