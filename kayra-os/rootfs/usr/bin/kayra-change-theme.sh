#!/usr/bin/env bash
#
# kayra-change-theme.sh - Apply the GTK palette to SwayNC, Waybar, Sway,
# Fuzzel and the libadwaita user stylesheet.
#
# The palette JSON is produced by kayra-theme-probe.gjs. Waybar and SwayNC
# receive explicit color definitions derived from that palette, so the
# generated colors do not depend on GTK theme lookup or reload timing. SwayNC
# is a GTK4 application, but the GTK4 theme's gresource is not available to it
# in this environment, so its colors are written directly. The script writes:
#
#   ~/.config/swaync/theme.css         SwayNC color definitions and solid
#                                      background/foreground/accent rules
#   ~/.config/waybar/colors.css        Waybar color definitions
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
WAYBAR_COLORS="$CONFIG_HOME/waybar/colors.css"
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

# Optional semantic accent color from the probe. It is chosen by the theme to
# contrast with the background in both light and dark palettes; fall back to
# the selection color when an older probe does not provide it.
accent=$(jq -r '.accent // ""' <<<"$json")
if [[ ! $accent =~ ^#[0-9a-fA-F]{6}$ ]]; then
    accent=$selected_bg
fi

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

swaync_content=$(cat <<EOF
/*
 * Kayra OS - SwayNotificationCenter color theme
 * Generated by kayra-change-theme.sh - do not edit.
 * Backgrounds use the theme background, text uses the theme foreground and
 * buttons use the theme accent with background-colored text. All colors are
 * opaque; no alpha or translucent hover/state effects are used.
 */
@define-color color-bg         $bg;
@define-color color-fg         $fg;
@define-color color-accent     $accent;
/* Compatibility aliases for older style.css files. */
@define-color color-surface    $bg;
@define-color color-fg-hover   $accent;
@define-color color-warning    $fg;
@define-color color-error      $fg;
@define-color color-surface-hover $bg;
@define-color color-border     $fg;
@define-color color-muted      $fg;
@define-color color-action-bg  $accent;
@define-color color-action-fg  $bg;
@define-color color-action-hover-bg $accent;
@define-color color-action-hover-fg $bg;
@define-color color-on-accent  $bg;

/* Remove dimming layers and translucent window backgrounds. */
.blank-window,
notificationwindow,
blankwindow {
    background: none;
}

/* Control center panel: solid theme background, solid theme foreground text. */
.control-center {
    background-color: @color-bg;
    color: @color-fg;
    border: 1px solid @color-fg;
}
.control-center .control-center-list,
.control-center .control-center-list-placeholder {
    background-color: @color-bg;
    color: @color-fg;
}

/* Notification cards: solid background, no translucent hover/focus. */
.notification-row,
.notification-row .notification-background {
    background-color: @color-bg;
}
.notification-row .notification-background .notification,
.notification {
    background-color: @color-bg;
    color: @color-fg;
    border: 1px solid @color-fg;
    box-shadow: none;
    opacity: 1;
}
.notification-row .notification-background .notification:hover,
.notification:hover,
.notification-row:focus,
.notification-group:focus {
    background-color: @color-bg;
    border-color: @color-fg;
    box-shadow: none;
    opacity: 1;
}
.notification-row .notification-background .notification .notification-default-action,
.notification-default-action,
.notification-row .notification-background .notification .notification-content,
.notification-row .notification-background .notification .notification-alt-actions {
    background-color: @color-bg;
    color: @color-fg;
    border: none;
    box-shadow: none;
    opacity: 1;
}
.notification-row .notification-background .notification .notification-default-action:hover,
.notification-default-action:hover {
    background-color: @color-bg;
    color: @color-fg;
}

/* All text inside the control center and notifications uses the theme fg. */
.control-center label,
.notification-row label,
.notification .summary,
.notification .body,
.notification .time,
.notification-group .notification-group-headers,
.notification-group .notification-group-header,
.notification-group .notification-group-icon,
.notification-group .notification-group-buttons {
    color: @color-fg;
    opacity: 1;
    text-shadow: none;
}

/* Buttons: accent background, theme background text, no translucency. */
.control-center button,
.notification-row button,
.control-center .notification-action,
.notification-row .notification-action,
.notification-row .notification-action > button,
.control-center .close-button,
.notification-row .close-button,
.control-center .inline-reply-button,
.notification-row .inline-reply-button,
.control-center .widget-title > button,
.control-center .widget-buttons-grid > flowbox > flowboxchild > button,
.control-center .widget-inhibitors > button {
    background-color: @color-accent;
    color: @color-bg;
    border: none;
    box-shadow: none;
    text-shadow: none;
    opacity: 1;
}
.control-center button:hover,
.notification-row button:hover,
.control-center .notification-action:hover,
.notification-row .notification-action:hover,
.notification-row .notification-action:active,
.control-center .close-button:hover,
.notification-row .close-button:hover,
.control-center .inline-reply-button:hover,
.notification-row .inline-reply-button:hover,
.control-center .widget-title > button:hover,
.control-center .widget-buttons-grid > flowbox > flowboxchild > button:hover,
.control-center .widget-inhibitors > button:hover,
.control-center button:checked,
.control-center button:active {
    background-color: @color-accent;
    color: @color-bg;
    border: none;
    box-shadow: none;
    opacity: 1;
}
.control-center button label,
.notification-row button label,
.control-center .notification-action label,
.notification-row .notification-action label {
    color: @color-bg;
    opacity: 1;
}

/* Widgets use the same solid background/foreground roles. */
.control-center .widget-title,
.control-center .widget-dnd,
.control-center .widget-mpris,
.control-center .widget-mpris .widget-mpris-player,
.control-center .widget-mpris .widget-mpris-player .mpris-overlay,
.control-center .widget-label,
.control-center .widget-inhibitors,
.control-center .widget-buttons-grid,
.control-center .widget-menubar {
    background-color: @color-bg;
    color: @color-fg;
}
.control-center .widget-dnd switch {
    background-color: @color-bg;
    border: 1px solid @color-fg;
    box-shadow: none;
}
.control-center .widget-dnd switch:checked {
    background-color: @color-accent;
}
.control-center .widget-dnd switch slider {
    background-color: @color-fg;
    border: none;
    box-shadow: none;
}
.control-center .widget-dnd switch:checked slider {
    background-color: @color-bg;
}
.inline-reply-entry {
    background-color: @color-bg;
    color: @color-fg;
    border: 1px solid @color-fg;
    box-shadow: none;
}
EOF
)

printf -v waybar_colors_content '%s\n' \
    '/*' \
    ' * Kayra OS - Waybar color theme' \
    ' * Generated by kayra-change-theme.sh - do not edit.' \
    ' */' \
    "@define-color color-bg         $bg;" \
    "@define-color color-surface    $surface;" \
    "@define-color color-fg         $fg;" \
    "@define-color color-fg-hover   $selected_bg;" \
    "@define-color color-accent     $selected_bg;" \
    "@define-color color-on-accent  $selected_fg;" \
    "@define-color color-warning    $warning;" \
    "@define-color color-error      $error;"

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
accent_hex=${accent#\#}

printf -v fuzzel_content '%s\n' \
    '# Generated by kayra-change-theme.sh - do not edit.' \
    '[colors]' \
    "background=${bg_hex}ff" \
    "text=${fg_hex}ff" \
    "match=${accent_hex}ff" \
    "selection=${selected_bg_hex}ff" \
    "selection-text=${selected_fg_hex}ff" \
    "selection-match=${selected_fg_hex}ff" \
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

if write_atomic "$WAYBAR_COLORS" "$waybar_colors_content"; then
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
