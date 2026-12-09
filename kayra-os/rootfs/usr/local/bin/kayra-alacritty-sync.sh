#!/usr/bin/env bash
#
# kayra-alacritty-sync.sh - Apply Kayra theme colors and/or the shell font to
# Alacritty.
#
# Alacritty is neither a GTK nor a shell application, so the automatic
# integration is opt-in through the following settings:
#
#   auto_theme             global switch; false overrides everything
#   alacritty_auto_theme   Alacritty-specific switch; missing means true
#
# When both are true, the script can apply two independent parts:
#
#   colors   writes ~/.config/alacritty/kayra-colors.toml from the active GTK
#            theme. It never touches the font section of alacritty.toml.
#   font     updates the font family and size in
#            ~/.config/alacritty/alacritty.toml from settings.conf. It never
#            touches kayra-colors.toml.
#   all      runs colors and font once. It is only used when the user enables
#            the setting, never at session startup.
#
# Usage:
#   kayra-alacritty-sync.sh colors [<palette-json>]
#   kayra-alacritty-sync.sh font
#   kayra-alacritty-sync.sh all
#
# Exit: 0 changed, 1 unchanged/no-op or disabled, 2 error.
#
# Used libraries: klog.sh, settings-conf.sh
# Used commands: jq, awk, sed, mktemp, cmp, chmod, mv, mkdir, dirname,
#                kayra-theme-probe.gjs
#

set -uo pipefail
export LC_ALL=C.UTF-8

source /usr/local/lib/kayra/klog.sh
source /usr/local/lib/kayra/settings-conf.sh

readonly PROBE=/usr/local/bin/kayra-theme-probe.gjs
CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
ALACRITTY_DIR="$CONFIG_HOME/alacritty"
ALACRITTY_CONFIG="$ALACRITTY_DIR/alacritty.toml"
ALACRITTY_COLORS="$ALACRITTY_DIR/kayra-colors.toml"

# The global auto_theme switch takes precedence. alacritty_auto_theme defaults
# to true when the key is missing from an older settings file.
alacritty_enabled() {
    local global local_value

    global=$(conf_get auto_theme)
    global=${global%%$'\n'*}
    [ "$global" = "true" ] || return 1

    local_value=$(conf_get alacritty_auto_theme)
    local_value=${local_value%%$'\n'*}
    [ "${local_value:-true}" = "true" ]
}

# Writes stdin to $1 atomically.
# Returns 0 when the file changed, 1 when it was already up to date, 2 on error.
write_atomic() {
    local target="$1" tmp dir

    dir=$(dirname -- "$target")
    mkdir -p "$dir" || {
        log ERROR "cannot create directory $dir"
        return 2
    }

    tmp=$(mktemp "$dir/.kayra-tmp.XXXXXX") || {
        log ERROR "cannot create a temporary file in $dir"
        return 2
    }

    cat >"$tmp" || {
        log ERROR "cannot write the temporary file $tmp"
        rm -f "$tmp"
        return 2
    }
    chmod 0644 "$tmp" || {
        log ERROR "cannot set permissions on $tmp"
        rm -f "$tmp"
        return 2
    }

    if [ -f "$target" ] && cmp -s "$tmp" "$target"; then
        rm -f "$tmp"
        return 1
    fi

    mv -f "$tmp" "$target" || {
        log ERROR "cannot replace $target"
        rm -f "$tmp"
        return 2
    }

    return 0
}

# Prints the generated kayra-colors.toml to stdout.
build_colors() {
    local json=${1:-} bg surface fg selected_bg selected_fg warning error
    local success accent is_dark palette_available key
    local n_black n_red n_green n_yellow n_blue n_magenta n_cyan n_white
    local b_black b_red b_green b_yellow b_blue b_magenta b_cyan b_white
    local -A palette=()

    if [ -z "$json" ]; then
        json=$("$PROBE" 2>/dev/null) || {
            log ERROR "theme probe failed"
            return 2
        }
    fi

    if ! jq -e '
            type == "object"
            and ([.bg, .surface, .fg, .selected_bg, .selected_fg, .warning, .error]
                 | all(.[]; type == "string" and test("^#[0-9a-fA-F]{6}$")))
        ' >/dev/null 2>&1 <<<"$json"; then
        log ERROR "invalid palette JSON"
        return 2
    fi

    read -r bg surface fg selected_bg selected_fg warning error < <(
        jq -r '[.bg, .surface, .fg, .selected_bg, .selected_fg, .warning, .error] | @tsv' <<<"$json"
    )
    success=$(jq -r '.success // ""' <<<"$json")
    accent=$(jq -r '.accent // ""' <<<"$json")
    is_dark=$(jq -r 'if .is_dark == true then "1" else "0" end' <<<"$json")
    palette_available=$(jq -r 'if .palette_available == true then "1" else "0" end' <<<"$json")

    while IFS=$'\t' read -r key value; do
        [ -n "$key" ] && palette["$key"]=$value
    done < <(jq -r '(.palette // {}) | to_entries[] | [.key, .value] | @tsv' <<<"$json")

    # accent_color is optional; selected_bg is the GTK theme accent and a safe
    # fallback.
    [ -n "$accent" ] || accent=$selected_bg

    if [ "$palette_available" = "1" ]; then
        for key in blue_1 blue_3 blue_4 blue_5 green_2 green_4 green_5 \
                   yellow_3 yellow_5 red_1 red_2 red_3 purple_1 purple_2 \
                   purple_3 purple_4 dark_1 dark_2 dark_3 dark_4 light_1 \
                   light_3 light_5 orange_4; do
            if [ -z "${palette[$key]:-}" ]; then
                palette_available=0
                break
            fi
        done
    fi

    # The light palette uses semantic colors for red, green and yellow. They
    # must be present when the full palette is used.
    if [ "$palette_available" = "1" ] && [ "$is_dark" != "1" ] &&
       [ -z "$success" ]; then
        palette_available=0
    fi

    printf '%s\n' \
        '# Generated by kayra-alacritty-sync.sh - do not edit.' \
        '' \
        '[colors.primary]' \
        "background = \"$bg\"" \
        "foreground = \"$fg\"" \
        '' \
        '[colors.cursor]' \
        "text = \"$selected_fg\"" \
        "cursor = \"$selected_bg\"" \
        '' \
        '[colors.selection]' \
        "text = \"$selected_fg\"" \
        "background = \"$selected_bg\""

    [ "$palette_available" = "1" ] || return 0

    if [ "$is_dark" = "1" ]; then
        n_black=${palette[dark_1]}
        n_red=${palette[red_2]}
        n_green=${palette[green_4]}
        n_yellow=${palette[yellow_5]}
        n_blue=${palette[blue_3]}
        n_magenta=${palette[purple_2]}
        n_cyan=$selected_bg
        n_white=$fg

        b_black=${palette[light_5]}
        b_red=${palette[red_1]}
        b_green=${palette[green_2]}
        b_yellow=${palette[yellow_3]}
        b_blue=${palette[blue_1]}
        b_magenta=${palette[purple_1]}
        b_cyan=$accent
        b_white=${palette[light_1]}
    else
        n_black=${palette[dark_4]}
        n_red=$error
        n_green=$success
        n_yellow=$warning
        n_blue=${palette[blue_5]}
        n_magenta=${palette[purple_4]}
        n_cyan=$accent
        n_white=$fg

        b_black=${palette[dark_2]}
        b_red=${palette[red_3]}
        b_green=${palette[green_5]}
        b_yellow=${palette[orange_4]}
        b_blue=${palette[blue_4]}
        b_magenta=${palette[purple_3]}
        b_cyan=$selected_bg
        b_white=${palette[dark_3]}
    fi

    printf '%s\n' \
        '' \
        '[colors.normal]' \
        "black = \"$n_black\"" \
        "red = \"$n_red\"" \
        "green = \"$n_green\"" \
        "yellow = \"$n_yellow\"" \
        "blue = \"$n_blue\"" \
        "magenta = \"$n_magenta\"" \
        "cyan = \"$n_cyan\"" \
        "white = \"$n_white\"" \
        '' \
        '[colors.bright]' \
        "black = \"$b_black\"" \
        "red = \"$b_red\"" \
        "green = \"$b_green\"" \
        "yellow = \"$b_yellow\"" \
        "blue = \"$b_blue\"" \
        "magenta = \"$b_magenta\"" \
        "cyan = \"$b_cyan\"" \
        "white = \"$b_white\""

    return 0
}

sync_colors() {
    local json=${1:-} content

    content=$(build_colors "$json") || return 2
    printf '%s\n' "$content" | write_atomic "$ALACRITTY_COLORS"
}

sync_font() {
    local font size size_pt family tmp dir

    [ -f "$ALACRITTY_CONFIG" ] || {
        log ERROR "Alacritty configuration not found: $ALACRITTY_CONFIG"
        return 2
    }

    font=$(conf_get font)
    font=${font%%$'\n'*}
    size=$(conf_get font_size)
    size=${size%%$'\n'*}

    if [ -z "$font" ] || ! [[ "$size" =~ ^[0-9]+$ ]] ||
       (( size < 8 || size > 48 )); then
        log ERROR "invalid shell font or font size in settings.conf"
        return 2
    fi

    # settings.conf stores pixels; Alacritty font.size is in points. At the
    # standard 96 DPI one point is 96/72 pixels, so px -> pt is px * 0.75.
    size_pt=$(awk -v px="$size" 'BEGIN { printf "%.2f", px * 72 / 96 }')

    # Escape the font family for a TOML basic string.
    family=$(printf '%s' "$font" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g')

    dir=$(dirname -- "$ALACRITTY_CONFIG")
    tmp=$(mktemp "$dir/.kayra-tmp.XXXXXX") || {
        log ERROR "cannot create a temporary file in $dir"
        return 2
    }

    if ! FAMILY="$family" SIZE="$size_pt" awk '
        BEGIN {
            family = ENVIRON["FAMILY"]
            size = ENVIRON["SIZE"]
        }
        /^\[/ {
            if (in_font && !size_written) {
                print "size = " size
                size_written = 1
            }
            in_font = ($0 ~ /^\[font\][[:space:]]*$/)
            in_style = ($0 ~ /^\[font\.(normal|bold|italic|bold_italic)\][[:space:]]*$/)
            print
            next
        }
        in_font && /^[[:space:]]*size[[:space:]]*=/ {
            print "size = " size
            size_written = 1
            next
        }
        in_style && /^[[:space:]]*family[[:space:]]*=/ {
            print "family = \"" family "\""
            family_written = 1
            next
        }
        { print }
        END {
            if (in_font && !size_written)
                print "size = " size
            if (!family_written)
                exit 3
        }
    ' "$ALACRITTY_CONFIG" >"$tmp"; then
        rm -f "$tmp"
        log ERROR "cannot update the Alacritty font section"
        return 2
    fi

    chmod --reference="$ALACRITTY_CONFIG" "$tmp" 2>/dev/null ||
        chmod 0644 "$tmp"

    if cmp -s "$tmp" "$ALACRITTY_CONFIG"; then
        rm -f "$tmp"
        return 1
    fi

    mv -f "$tmp" "$ALACRITTY_CONFIG" || {
        log ERROR "cannot replace $ALACRITTY_CONFIG"
        rm -f "$tmp"
        return 2
    }

    return 0
}

sync_all() {
    local json result=1 rc

    json=$("$PROBE" 2>/dev/null) || {
        log ERROR "theme probe failed"
        return 2
    }

    if sync_colors "$json"; then
        result=0
    else
        rc=$?
        [ "$rc" -eq 1 ] || return 2
    fi

    if sync_font; then
        result=0
    else
        rc=$?
        [ "$rc" -eq 1 ] || return 2
    fi

    return "$result"
}

usage() {
    printf '%s\n' \
        "Usage: kayra-alacritty-sync.sh colors [<palette-json>]" \
        "       kayra-alacritty-sync.sh font" \
        "       kayra-alacritty-sync.sh all" >&2
}

mode=${1:-}
case "$mode" in
    colors|font|all) ;;
    -h|--help)
        usage
        exit 0
        ;;
    *)
        usage
        exit 2
        ;;
esac

if ! alacritty_enabled; then
    log DEBUG "Alacritty automatic theme is disabled"
    exit 1
fi

case "$mode" in
    colors)
        sync_colors "${2:-}"
        ;;
    font)
        sync_font
        ;;
    all)
        sync_all
        ;;
esac
exit $?
