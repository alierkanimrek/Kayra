#!/bin/bash
#
# kayra-change-wallpaper.sh - Pick an image and set it as the sway wallpaper.
#
# Runs the gjs image picker; when an image is selected it is copied to
# ${XDG_DATA_HOME:-~/.local/share}/backgrounds and the sway background config
# is updated, then the wallpaper is applied to the running session with
# swaymsg. Sway owns the swaybg process for output backgrounds.
#
# Usage: kayra-change-wallpaper.sh
#
# Used commands: gjs, cp, mkdir, swaymsg
#

SELECTED=$(gjs -m "/usr/local/bin/kayra-image-picker.gjs" 2>/dev/null)

# Nothing (or only warning lines) selected: leave.
[ -z "$SELECTED" ] && exit 0

# Take the full path (trim leading/trailing whitespace)
FILE_PATH=$(echo "$SELECTED" | head -n1 | tr -d '\r\n')

# The selected file must exist
[ -f "$FILE_PATH" ] || exit 1

TARGET_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/backgrounds"
mkdir -p "$TARGET_DIR"

# Copy with a fixed name, keeping the original extension
EXT="${FILE_PATH##*.}"
TARGET_FILE="$TARGET_DIR/kayra_desktop.$EXT"
cp "$FILE_PATH" "$TARGET_FILE"

# Update the sway background configuration and apply it live.
CONFIG="$HOME/.config/sway/background.conf"
mkdir -p "$(dirname -- "$CONFIG")"
printf '# Sway owns the background process; do not start swaybg here.\n' > "$CONFIG"
printf 'output * bg "%s" fill\n' "$TARGET_FILE" >> "$CONFIG"

# Sway replaces its managed swaybg client; no separate swaybg process.
if [ -n "${SWAYSOCK:-}" ]; then
    swaymsg output "*" bg "$TARGET_FILE" fill >/dev/null 2>&1 || true
fi
