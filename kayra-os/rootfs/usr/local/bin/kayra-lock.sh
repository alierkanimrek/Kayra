#!/usr/bin/env bash
#
# kayra-lock.sh - Lock the session with the current desktop wallpaper.
#
# Resolves the wallpaper applied by sway from ~/.config/sway/background.conf
# and starts swaylock with that image and sway's "fill" scaling. When no usable
# image is found it falls back to the shipped Kayra wallpaper, then to a plain
# swaylock screen, so locking never depends on the wallpaper being available.
#
# Usage: kayra-lock.sh [swaylock arguments...]
#
# The -f (daemonize) option is always set, matching the other Kayra lock call
# sites. Use swaylock directly when a foreground lock is needed.
#
# No logging or notification is done here: the lock path must stay fast and
# must keep working even when the user's log directory is unavailable.
#
# Used commands: swaylock, awk
#

set -uo pipefail
export LC_ALL=C.UTF-8

DEFAULT_WALLPAPER="/usr/share/backgrounds/kayra/kayra-masaustu-3840x2160.png"

# Print the wallpaper path configured for sway. The last "output *" line wins,
# matching sway's later-overrides-earlier behaviour. When there is no wildcard
# line, the last output-specific line is used.
wallpaper_from_settings() {
    local conf="${XDG_CONFIG_HOME:-${HOME:-}/.config}/sway/background.conf"

    [ -r "$conf" ] || return 1

    awk '
        /^[[:space:]]*#/ { next }
        $1 == "output" && $3 == "bg" {
            if (!match($0, /bg[[:space:]]+/)) {
                next
            }
            rest = substr($0, RSTART + RLENGTH)
            if (rest ~ /^"/) {
                match(rest, /"[^"]*"/)
                path = substr(rest, RSTART + 1, RLENGTH - 2)
            } else {
                split(rest, fields, /[[:space:]]+/)
                path = fields[1]
            }
            if (path == "") {
                next
            }
            if ($2 == "*") {
                wildcard = path
            } else {
                count++
                specific[count] = path
            }
        }
        END {
            if (wildcard != "") {
                print wildcard
            } else if (count > 0) {
                print specific[count]
            }
        }
    ' "$conf"
}

# Print a usable wallpaper path. Prefer the configured image, then the shipped
# Kayra artwork, and print nothing when neither can be used.
resolve_wallpaper() {
    local path

    path=$(wallpaper_from_settings 2>/dev/null) || path=

    # Expand the "~/" form that users may write by hand.
    if [[ $path == "~/"* ]]; then
        path="${HOME:-}/${path:2}"
    fi

    if [ -n "$path" ] && [ "${path#/}" != "$path" ] &&
        [ -f "$path" ] && [ -r "$path" ]; then
        printf '%s\n' "$path"
        return 0
    fi

    if [ -f "$DEFAULT_WALLPAPER" ] && [ -r "$DEFAULT_WALLPAPER" ]; then
        printf '%s\n' "$DEFAULT_WALLPAPER"
        return 0
    fi

    return 1
}

wallpaper=$(resolve_wallpaper) || wallpaper=

args=(-f)
if [ -n "$wallpaper" ]; then
    # A colon inside the path would otherwise be parsed as an output prefix.
    if [[ $wallpaper == *:* ]]; then
        args+=(-i ":$wallpaper")
    else
        args+=(-i "$wallpaper")
    fi
    args+=(-s fill)
fi

exec swaylock "${args[@]}" "$@"
