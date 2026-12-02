#!/usr/bin/env bash
#
# Change Font Size - Updates font size in settings and applies it to Waybar
# (including the power-drawer and app-pin icons), Fuzzel and SwayNC.
# Usage: kayra-change-font-size.sh <size>
# Size: integer between 8 and 48 (pixels)
#
# Used libraries: klog.sh, settings-conf.sh
# Used commands: sed, pkill, swaync-client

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
WAYBAR_THEME="$HOME/.config/waybar/theme.css"
WAYBAR_TEMPLATE="$HOME/.config/waybar/config.template"
WAYBAR_CONFIG="$HOME/.config/waybar/config.jsonc"
WAYBAR_APP_PINS="$HOME/.config/waybar/app-pins.conf"
FUZZEL_CONFIG="$HOME/.config/fuzzel/fuzzel.ini"
SWAYNC_THEME="$HOME/.config/swaync/style.css"
ALACRITTY_CONFIG="$HOME/.config/alacritty/alacritty.toml"

# Update settings.conf
if [[ -f "$SETTINGS_FILE" ]]; then
    conf_set font_size "$SIZE"
    log "DEBUG" "Font size changed to $SIZE in $SETTINGS_FILE"
else
    log "ERROR" "Settings file not found: $SETTINGS_FILE"
    exit 1
fi

# Update Waybar theme.css
if [[ -f "$WAYBAR_THEME" ]]; then
    # Only change the root * block so future per-module font sizes stay intact.
    sed -i "/^\* {/,/^}/ s/font-size: [0-9][0-9]*px;/font-size: ${SIZE}px;/" "$WAYBAR_THEME"
    log "DEBUG" "Font size changed to $SIZE in waybar $WAYBAR_THEME"
fi

# Keep the power-drawer image in sync with the Waybar font size. The image
# module takes a fixed size in pixels, so update both the template (source)
# and the generated config (running session).
for f in "$WAYBAR_TEMPLATE" "$WAYBAR_CONFIG"; do
    [[ -f "$f" ]] || continue
    grep -q '"image#power-trigger"' "$f" || continue
    sed -i '/"image#power-trigger"[[:space:]]*:[[:space:]]*{/,/}/ s/"size"[[:space:]]*:[[:space:]]*[0-9][0-9]*/"size": '"$SIZE"'/' "$f"
    log "DEBUG" "Waybar power icon size changed to $SIZE in $f"
done

# The pinned-application icons use the same font-relative size.
if [[ -f "$WAYBAR_APP_PINS" ]] && grep -q '"image#app-pin-' "$WAYBAR_APP_PINS"; then
    sed -i '/"image#app-pin-[0-9][0-9]*"[[:space:]]*:[[:space:]]*{/,/}/ s/"size"[[:space:]]*:[[:space:]]*[0-9][0-9]*/"size": '"$SIZE"'/' "$WAYBAR_APP_PINS"
    log "DEBUG" "Waybar app-pin icon size changed to $SIZE in $WAYBAR_APP_PINS"
fi

# Update Fuzzel config (remove old size and add new one)
if [[ -f "$FUZZEL_CONFIG" ]]; then
    if grep -q "^font=" "$FUZZEL_CONFIG"; then
        sed -i "s/^font=\(.*\):pixelsize=[0-9]*/font=\1:pixelsize=$SIZE/" "$FUZZEL_CONFIG"
        log "DEBUG" "Font size changed to $SIZE in $FUZZEL_CONFIG"
    fi
fi

# Update Swaync theme (add font-size to * selector if not present, or update existing)
if [[ -f "$SWAYNC_THEME" ]]; then
    if grep -q "^\* {" "$SWAYNC_THEME"; then
        # Check if font-size already exists in * selector
        if sed -n '/^\* {/,/^}/p' "$SWAYNC_THEME" | grep -q "font-size:"; then
            sed -i "/^\* {/,/^}/{s/font-size: [0-9]*px;/font-size: ${SIZE}px;/}" "$SWAYNC_THEME"
        else
            # Add font-size after font-family line in * selector
            sed -i "/^\* {/,/^}/{/font-family:/a\    font-size: ${SIZE}px;
}" "$SWAYNC_THEME"
        fi
        log "DEBUG" "Font size changed to $SIZE in swaync $SWAYNC_THEME"
    fi
fi

# Update Alacritty config (TOML format: size = 12.0)
#if [[ -f "$ALACRITTY_CONFIG" ]]; then
#    sed -i "s/^size = [0-9.]*$/size = ${SIZE}.0/" "$ALACRITTY_CONFIG"
#    log "DEBUG" "Font size changed to $SIZE in $ALACRITTY_CONFIG"
#fi

log "INFO" "Font size changed to $SIZE"

# Reload Waybar
pkill -SIGUSR2 waybar 2>/dev/null || true

# Reload SwayNC
if command -v swaync-client >/dev/null 2>&1; then
    swaync-client -rs >/dev/null 2>&1 || true
fi
