#!/usr/bin/env bash
#
# kayra-change-theme.sh - Apply the GTK palette to SwayNC, Sway, Fuzzel and
# the libadwaita user stylesheet.
#
# The palette JSON is produced by kayra-theme-probe.gjs. Waybar reads the colors
# directly from the GTK theme. SwayNC is a GTK4 application, but the GTK4 theme's
# gresource is not available to it in this environment, so its colors are
# written directly. The script writes:
#
#   ~/.config/swaync/theme.css         SwayNC color definitions and opaque
#                                      hover, border and muted colors derived
#                                      from the palette
#   ~/.config/sway/theme-colors.conf   client.* window colors
#   ~/.config/fuzzel/colors.ini        [colors] section
#   ~/.config/gtk-4.0/gtk.css          libadwaita colors of the active theme
#
# When Alacritty automatic theming is enabled, the same palette is also passed
# to kayra-alacritty-sync.sh colors. That script writes only
# ~/.config/alacritty/kayra-colors.toml; it never changes the Alacritty font.
#
# The files are written atomically and only when their content changes. When
# something changed, the running Sway session is updated with swaymsg and the
# GTK applications are reloaded (Waybar with SIGUSR2, SwayNC with
# swaync-client -rs).
#
# Usage: kayra-change-theme.sh '<json>'
# Exit: 0 when nothing changed, 10 when the palette was applied, 1 on error.
#       The exit code lets the monitor log only real changes.
#
# Used libraries: klog.sh, kayra-lib.sh
# Used commands: jq, mktemp, cmp, cp, mv, chmod, mkdir, dirname, sed, head,
#                gsettings, swaymsg, swaync-client,
#                kayra-alacritty-sync.sh
#

set -euo pipefail
export LC_ALL=C.UTF-8

source /usr/lib/kayra/klog.sh
source /usr/lib/kayra/kayra-lib.sh

CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
SWAYNC_COLORS="$CONFIG_HOME/swaync/theme.css"
SWAY_COLORS="$CONFIG_HOME/sway/theme-colors.conf"
FUZZEL_COLORS="$CONFIG_HOME/fuzzel/colors.ini"
GTK4_CSS="$CONFIG_HOME/gtk-4.0/gtk.css"
ALACRITTY_SYNC=/usr/bin/kayra-alacritty-sync.sh

json=${1:-}
if [ -z "$json" ]; then
    log ERROR "missing palette JSON argument"
    exit 1
fi

if ! jq -e '
        type == "object"
        and ([.bg, .surface, .fg, .selected_bg, .selected_fg, .warning, .error]
             | all(.[]; type == "string" and test("^#[0-9a-fA-F]{6}$")))
    ' >/dev/null 2>&1 <<<"$json"; then
    log ERROR "invalid palette JSON"
    exit 1
fi

read -r bg surface fg selected_bg selected_fg warning error < <(
    jq -r '[.bg, .surface, .fg, .selected_bg, .selected_fg, .warning, .error] | @tsv' <<<"$json"
)

# blend_hex <base> <overlay> <overlay-percent>
# Prints the opaque #RRGGBB result of mixing overlay into base.
blend_hex() {
    local base=$1 overlay=$2 percent=$3
    local br bg bb or og ob r g b

    br=$((16#${base:1:2}))
    bg=$((16#${base:3:2}))
    bb=$((16#${base:5:2}))
    or=$((16#${overlay:1:2}))
    og=$((16#${overlay:3:2}))
    ob=$((16#${overlay:5:2}))

    r=$(((br * (100 - percent) + or * percent + 50) / 100))
    g=$(((bg * (100 - percent) + og * percent + 50) / 100))
    b=$(((bb * (100 - percent) + ob * percent + 50) / 100))

    printf '#%02x%02x%02x\n' "$r" "$g" "$b"
}

# Opaque derived SwayNC colors. They are precomputed so the stylesheet never
# needs alpha() for hover or secondary text; alpha would make the cards
# translucent over the desktop.
surface_hover=$(blend_hex "$surface" "$fg" 10)
border_color=$(blend_hex "$surface" "$fg" 22)
muted_color=$(blend_hex "$fg" "$bg" 35)

# Writes $2 to $1 atomically.
# Returns 0 when the file changed, 1 when it was already up to date, 2 on error.
# The temporary file is dot-prefixed and stays in the target directory, so the
# final rename is atomic and the monitor ignores it. Errors are logged with the
# failing step to make a write failure diagnosable.
write_atomic() {
    local target="$1" content="$2" tmp dir
    dir=$(dirname -- "$target")
    mkdir -p "$dir" || { log ERROR "cannot create directory $dir"; return 2; }
    tmp=$(mktemp "$dir/.kayra-tmp.XXXXXX") ||
        { log ERROR "cannot create a temporary file in $dir"; return 2; }
    printf '%s' "$content" >"$tmp" ||
        { log ERROR "cannot write the temporary file $tmp"; rm -f "$tmp"; return 2; }
    chmod 0644 "$tmp" ||
        { log ERROR "cannot set permissions on $tmp"; rm -f "$tmp"; return 2; }
    if [ -f "$target" ] && cmp -s "$tmp" "$target"; then
        rm -f "$tmp"
        return 1
    fi
    mv -f "$tmp" "$target" ||
        { log ERROR "cannot replace $target"; rm -f "$tmp"; return 2; }
    return 0
}

# Prints the active GTK theme name. The user settings are checked before
# gsettings because nwg-look and the desktop session write the theme there.
active_gtk_theme() {
    local theme
    local -a candidates=()

    if [ -f "$CONFIG_HOME/gtk-3.0/settings.ini" ]; then
        theme=$(sed -n 's/^gtk-theme-name=//p' "$CONFIG_HOME/gtk-3.0/settings.ini" |
            head -n1)
        [ -n "$theme" ] && candidates+=("$theme")
    fi
    if command -v gsettings >/dev/null 2>&1; then
        theme=$(gsettings get org.gnome.desktop.interface gtk-theme 2>/dev/null || true)
        theme=${theme#\'}
        theme=${theme%\'}
        [ -n "$theme" ] && candidates+=("$theme")
    fi

    for theme in "${candidates[@]}"; do
        if [ -f "/usr/share/themes/$theme/libadwaita/gtk.css" ]; then
            printf '%s' "$theme"
            return 0
        fi
    done

    printf '%s' "${candidates[0]:-Kayra}"
}

# Copies the libadwaita stylesheet of the active theme to the GTK4 user
# stylesheet. Returns 0 when the file changed, 1 when it is up to date or the
# theme has no libadwaita stylesheet, 2 on error.
sync_libadwaita() {
    local theme source tmp dir

    theme=$(active_gtk_theme)
    source="/usr/share/themes/$theme/libadwaita/gtk.css"
    if [ ! -f "$source" ]; then
        log DEBUG "theme $theme has no libadwaita stylesheet"
        return 1
    fi

    dir=$(dirname -- "$GTK4_CSS")
    mkdir -p "$dir" || { log ERROR "cannot create directory $dir"; return 2; }
    tmp=$(mktemp "$dir/.kayra-tmp.XXXXXX") ||
        { log ERROR "cannot create a temporary file in $dir"; return 2; }
    cp "$source" "$tmp" ||
        { log ERROR "cannot copy $source to $tmp"; rm -f "$tmp"; return 2; }
    chmod 0644 "$tmp" ||
        { log ERROR "cannot set permissions on $tmp"; rm -f "$tmp"; return 2; }
    if [ -f "$GTK4_CSS" ] && cmp -s "$tmp" "$GTK4_CSS"; then
        rm -f "$tmp"
        return 1
    fi
    mv -f "$tmp" "$GTK4_CSS" ||
        { log ERROR "cannot replace $GTK4_CSS"; rm -f "$tmp"; return 2; }
    return 0
}

printf -v swaync_content '%s\n' \
    '/*' \
    ' * Kayra OS - SwayNotificationCenter color theme' \
    ' * Generated by kayra-change-theme.sh - do not edit.' \
    ' * The font is configured in style.css.' \
    ' */' \
    "@define-color color-bg         $bg;" \
    "@define-color color-surface    $surface;" \
    "@define-color color-fg         $fg;" \
    "@define-color color-fg-hover   $selected_bg;" \
    "@define-color color-warning    $warning;" \
    "@define-color color-error      $error;" \
    "@define-color color-surface-hover $surface_hover;" \
    "@define-color color-border     $border_color;" \
    "@define-color color-muted      $muted_color;"

printf -v sway_content '%s\n' \
    '# Generated by kayra-change-theme.sh - do not edit.' \
    "client.focused           $selected_bg $bg $fg $selected_bg $selected_bg" \
    "client.focused_inactive  $surface $bg $fg $surface $surface" \
    "client.focused_tab_title $surface $bg $fg" \
    "client.unfocused         $surface $bg $fg $surface $surface" \
    "client.urgent            $error $bg $fg $error $error"

bg_hex=${bg#\#}
fg_hex=${fg#\#}
selected_bg_hex=${selected_bg#\#}
selected_fg_hex=${selected_fg#\#}

printf -v fuzzel_content '%s\n' \
    '# Generated by kayra-change-theme.sh - do not edit.' \
    '[colors]' \
    "background=${bg_hex}ff" \
    "text=${fg_hex}ff" \
    "match=${selected_fg_hex}ff" \
    "selection=${selected_bg_hex}ff" \
    "selection-text=${selected_fg_hex}ff" \
    "selection-match=${fg_hex}ff" \
    "border=${fg_hex}ff"

changed=0

if write_atomic "$SWAYNC_COLORS" "$swaync_content"; then
    changed=1
else
    rc=$?
    if [ "$rc" -ne 1 ]; then
        exit 1
    fi
fi

if write_atomic "$SWAY_COLORS" "$sway_content"; then
    changed=1
else
    rc=$?
    if [ "$rc" -ne 1 ]; then
        exit 1
    fi
fi

if write_atomic "$FUZZEL_COLORS" "$fuzzel_content"; then
    changed=1
else
    rc=$?
    if [ "$rc" -ne 1 ]; then
        exit 1
    fi
fi

if sync_libadwaita; then
    changed=1
else
    rc=$?
    if [ "$rc" -ne 1 ]; then
        exit 1
    fi
fi

# Alacritty colors are independent from its font. The sync script is a no-op
# when auto_theme or alacritty_auto_theme is disabled.
if "$ALACRITTY_SYNC" colors "$json"; then
    changed=1
else
    rc=$?
    if [ "$rc" -ne 1 ]; then
        log ERROR "failed to apply the Alacritty colors (exit $rc)"
        exit 1
    fi
fi

if [ "$changed" -eq 0 ]; then
    log DEBUG "theme colors are already up to date"
    exit 0
fi

# Apply the window border colors to the running Sway session. The generated
# file is used on the next session start.
if command -v swaymsg >/dev/null 2>&1 && [ -n "${SWAYSOCK:-}" ]; then
    swaymsg "client.focused $selected_bg $bg $fg $selected_bg $selected_bg" >/dev/null 2>&1 || true
    swaymsg "client.focused_inactive $surface $bg $fg $surface $surface" >/dev/null 2>&1 || true
    swaymsg "client.focused_tab_title $surface $bg $fg" >/dev/null 2>&1 || true
    swaymsg "client.unfocused $surface $bg $fg $surface $surface" >/dev/null 2>&1 || true
    swaymsg "client.urgent $error $bg $fg $error $error" >/dev/null 2>&1 || true
fi

# GTK applications read the colors directly from the GTK theme; reload their
# CSS so the new palette is picked up.
waybar_reload
if command -v swaync-client >/dev/null 2>&1; then
    swaync-client -rs >/dev/null 2>&1 || true
fi

# Exit 10 tells the monitor that the palette really changed; it is not an error.
exit 10
