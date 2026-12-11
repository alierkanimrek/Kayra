#!/usr/bin/env bash
#
# Change Font Size - Updates the shell font size in settings and applies it to
# Waybar (including the power-drawer and app-pin icons), Fuzzel and SwayNC.
# When Alacritty automatic theming is enabled, the same size is applied to
# Alacritty through kayra-alacritty-sync.sh.
# Usage: kayra-change-font-size.sh <size>
# Size: integer between 8 and 48 (pixels)
#
# Used libraries: klog.sh, settings-conf.sh
# Used commands: sed, swaync-client, kayra-waybar-sync-size.sh,
#                kayra-alacritty-sync.sh

set -euo pipefail
export LC_ALL=C.UTF-8

source /usr/local/lib/kayra/klog.sh
source /usr/local/lib/kayra/settings-conf.sh

readonly FONT_MIN=8
readonly FONT_MAX=48

if [[ $# -ne 1 ]]; then
    echo "Usage: kayra-change-font-size.sh <size $FONT_MIN...$FONT_MAX>" >&2
    exit 1
fi

SIZE="$1"

# Validate size is a number between FONT_MIN and FONT_MAX
if ! [[ "$SIZE" =~ ^[0-9]+$ ]] || (( SIZE < FONT_MIN || SIZE > FONT_MAX )); then
    echo "Invalid font size: $SIZE (expected $FONT_MIN...$FONT_MAX)" >&2
    exit 1
fi

SETTINGS_FILE="$HOME/.config/kayra/settings.conf"
FUZZEL_CONFIG="$HOME/.config/fuzzel/fuzzel.ini"
SWAYNC_THEME="$HOME/.config/swaync/style.css"
ALACRITTY_SYNC=/usr/local/bin/kayra-alacritty-sync.sh

# Update settings.conf
if [[ -f "$SETTINGS_FILE" ]]; then
    conf_set font_size "$SIZE"
    log "DEBUG" "Font size changed to $SIZE in $SETTINGS_FILE"
else
    log "ERROR" "Settings file not found: $SETTINGS_FILE"
    exit 1
fi

# Update every Waybar size that is not font based: the theme font size, the
# image modules, the tray and the app-pin slots. The helper reads font_size
# from settings.conf and keeps the values in one place.
if ! /usr/local/bin/kayra-waybar-sync-size.sh; then
    log "ERROR" "Waybar size sync failed"
    exit 1
fi

# Update Fuzzel config. The font line may hold a comma separated fallback
# list, and every entry carries its own ":pixelsize=" value. Replace all of
# them, not only the last one.
if [[ -f "$FUZZEL_CONFIG" ]]; then
    if grep -q "^font=" "$FUZZEL_CONFIG"; then
        sed -i "/^font=/ s/:pixelsize=[0-9]*/:pixelsize=$SIZE/g" "$FUZZEL_CONFIG"
        log "DEBUG" "Font size changed to $SIZE in $FUZZEL_CONFIG"
    fi
fi

# Update Swaync theme (add font-size to * selector if not present, or update existing)
if [[ -f "$SWAYNC_THEME" ]]; then
    if grep -q "^\* {" "$SWAYNC_THEME"; then
        # Check if font-size already exists in * selector
        if grep -q "font-size:" <<<"$(sed -n '/^\* {/,/^}/p' "$SWAYNC_THEME")"; then
            sed -i "/^\* {/,/^}/{s/font-size: [0-9]*px;/font-size: ${SIZE}px;/}" "$SWAYNC_THEME"
        else
            # Add font-size after font-family line in * selector
            sed -i "/^\* {/,/^}/{/font-family:/a\    font-size: ${SIZE}px;
}" "$SWAYNC_THEME"
        fi
        log "DEBUG" "Font size changed to $SIZE in swaync $SWAYNC_THEME"
    fi
fi

# Alacritty is a separate consumer and only updates its font when the
# auto_theme/alacritty_auto_theme switches allow it. The sync script converts
# pixels to points and leaves the color file untouched.
if "$ALACRITTY_SYNC" font; then
    :
else
    rc=$?
    [ "$rc" -eq 1 ] ||
        log WARN "Alacritty font sync failed (exit $rc)"
fi

log "INFO" "Font size changed to $SIZE"

# Reload SwayNC
if command -v swaync-client >/dev/null 2>&1; then
    swaync-client -rs >/dev/null 2>&1 || true
fi
