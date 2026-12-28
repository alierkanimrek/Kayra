#!/usr/bin/env bash
#
# kayra-lib.sh - Kayra OS shared user-script helpers (source it; do not execute).
#
# Collects the small helpers that were copied into many kayra-* scripts so the
# behaviour stays the same everywhere.
#
# Provides:
#   trim <text>
#   normalize_int <value> <default> <min> <max>
#   normalize_bool <value> <default>
#   msg_text <key> [fallback]
#   menu_width <prompt> <icon_count> <line>...
#   menu_width_stdin <prompt> <icon_count>
#   menu_dismiss
#   waybar_ready_file
#   waybar_ready
#   waybar_reload
#   wayland_available
#
# Usage in a script:
#   source /usr/lib/kayra/kayra-lib.sh
#
# menu_width notes:
#   * Fuzzel --width is in character cells.
#   * A Symbols Nerd Font Mono glyph is counted as one character by length(),
#     but occupies roughly two cells, so pass the maximum number of icon
#     glyphs on a line as icon_count (1 for a normal icon row, 2 for the
#     action menu rows with the action and mode icons).
#   * The prompt and its cursor are always included in the width.
#   * KAYRA_MENU_MIN_WIDTH and KAYRA_MENU_MAX_WIDTH clamp the result.
#
# Used commands: awk, id, pgrep, pkill, swaymsg, timeout
#

export LC_ALL=C.UTF-8

# Remove leading and trailing whitespace and print the result.
trim() {
    local value=${1:-}
    value="${value#"${value%%[![:space:]]*}"}"
    value="${value%"${value##*[![:space:]]}"}"
    printf '%s' "$value"
}

# Print a bounded non-negative integer (base 10).
normalize_int() {  # normalize_int <value> <default> <min> <max>
    local value=${1:-} default=${2:-0} min=${3:-0} max=${4:-0}

    [[ $value =~ ^[0-9]+$ ]] || value=$default
    value=$((10#$value))
    (( value < min )) && value=$min
    (( value > max )) && value=$max
    printf '%s\n' "$value"
}

# Print true or false, falling back to the default for anything else.
normalize_bool() {  # normalize_bool <value> <default>
    case "${1:-}" in
        true|false) printf '%s\n' "$1" ;;
        *) printf '%s\n' "${2:-false}" ;;
    esac
}

# Print a translated message from the caller's MSG array with a fallback.
msg_text() {  # msg_text <key> [fallback]
    local value="${MSG[$1]-}"
    [ -n "$value" ] || value="${2:-}"
    printf '%s' "$value"
}

# Print the fuzzel window width for lines read from stdin. This is used by
# the existing "printf ... |" pipelines.
menu_width_stdin() {  # menu_width_stdin <prompt> <icon_count>
    local prompt=${1:-}
    local icons=${2:-0}
    local min=${KAYRA_MENU_MIN_WIDTH:-0}
    local max=${KAYRA_MENU_MAX_WIDTH:-0}

    awk -v icons="$icons" -v prompt=$(( ${#prompt} + 1 )) -v min="$min" -v max="$max" '
        {
            n = length($0) + icons + 1
            if (n > m) m = n
        }
        END {
            if (prompt > m) m = prompt
            if (min > 0 && m < min) m = min
            if (max > 0 && m > max) m = max
            print m + 0
        }'
}

# Print the fuzzel window width in character cells for several menu lines.
# icon_count is the maximum number of Nerd Font glyphs on a line.
menu_width() {  # menu_width <prompt> <icon_count> <line>...
    local prompt=${1:-}
    local icons=${2:-0}
    shift 2 || true

    printf '%s\n' "$@" | menu_width_stdin "$prompt" "$icons"
}

# Close any open fuzzel menu and optionally move the pointer away from it.
menu_dismiss() {
    pkill -x fuzzel 2>/dev/null || true
    if [[ ${KAYRA_MOVE_POINTER:-0} == 1 ]]; then
        swaymsg seat - cursor move 0 50 >/dev/null 2>&1 || true
    fi
}

# Print the Waybar readiness marker path. The marker is created by
# kayra-waybar-run.sh after Waybar has initialized and is removed on exit.
waybar_ready_file() {
    printf '%s/kayra/waybar.ready\n' \
        "${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
}

# Return 0 when Waybar is running and its readiness marker exists.
waybar_ready() {
    [ -f "$(waybar_ready_file)" ] || return 1
    pgrep -x waybar >/dev/null 2>&1 || return 1
    return 0
}

# Reload Waybar only when it is ready. Returns 0 when skipped.
waybar_reload() {
    if waybar_ready; then
        pkill -SIGUSR2 -x waybar 2>/dev/null || true
    fi
    return 0
}

# Return 0 when the current Wayland session still accepts connections.
# The socket check catches a stale WAYLAND_DISPLAY; swaymsg verifies the
# compositor is still alive during session teardown.
wayland_available() {
    local display=${WAYLAND_DISPLAY:-}
    [ -n "$display" ] || return 1
    [ -S "${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/$display" ] || return 1
    if [ -n "${SWAYSOCK:-}" ] && command -v swaymsg >/dev/null 2>&1; then
        timeout 1 swaymsg -t get_version >/dev/null 2>&1 || return 1
    fi
    return 0
}
