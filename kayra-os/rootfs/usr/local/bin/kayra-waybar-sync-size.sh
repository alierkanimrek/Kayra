#!/usr/bin/env bash
#
# kayra-waybar-sync-size.sh - Apply settings.conf font_size to Waybar sizes.
#
# Derives the Waybar text and image sizes from the "font_size" key of
# ~/.config/kayra/settings.conf and writes them to:
#   ~/.config/waybar/theme.css          (text font size)
#   ~/.config/waybar/config.template    (image module and tray sizes)
#   ~/.config/waybar/config.jsonc       (regenerated from the template)
#   ~/.config/waybar/app-pins.conf      (app-pin image sizes)
# The running Waybar is reloaded with SIGUSR2 afterwards.
#
# Size model:
#   font size = font_size
#   icon size = round(font_size * 5 / 6)
# Image modules, tray icons and app-pin icons are square pixel boxes, so they
# do not follow a font size. The 5/6 ratio keeps them close to the glyph ink
# height at the same font size (18 px text -> 15 px icon).
#
# Usage: kayra-waybar-sync-size.sh
#
# Used libraries: klog.sh, settings-conf.sh
# Used commands: sed, jq, mktemp, cat, rm, pkill
#
set -euo pipefail
export LC_ALL=C.UTF-8

source /usr/local/lib/kayra/klog.sh
source /usr/local/lib/kayra/settings-conf.sh

readonly FONT_MIN=8
readonly FONT_MAX=48

WAYBAR_DIR="$HOME/.config/waybar"
THEME="$WAYBAR_DIR/theme.css"
TEMPLATE="$WAYBAR_DIR/config.template"
APP_PINS="$WAYBAR_DIR/app-pins.conf"
BUILDER="/usr/local/bin/kayra-waybar-config-builder.sh"

# The settings helper prints the value without quotes. Use the first line in
# case an old file contains duplicate keys. Do not pipe to head: with the
# caller's "set -o pipefail" a closed pipe would abort the script.
SIZE=$(conf_get font_size || true)
SIZE=${SIZE%%$'\n'*}
if ! [[ "$SIZE" =~ ^[0-9]+$ ]] || (( SIZE < FONT_MIN || SIZE > FONT_MAX )); then
    log "WARN" "Invalid font_size '${SIZE}', using 14"
    SIZE=14
fi

ICON_SIZE=$(( (SIZE * 5 + 3) / 6 ))
TRAY_ICON_SIZE=$ICON_SIZE

if [[ ! -f "$THEME" || ! -f "$TEMPLATE" ]]; then
    log "ERROR" "Waybar theme or template not found in $WAYBAR_DIR"
    exit 1
fi

# 1. Text font size. Only the root * block is changed so per-module rules
#    (colors, padding, weight) stay intact.
sed -i "/^\* {/,/^}/ s/font-size: [0-9][0-9]*px;/font-size: ${SIZE}px;/" "$THEME"
log "DEBUG" "theme.css font-size=${SIZE}px"

# 2. Image and tray sizes in the template. The tray block must already carry
#    an "icon-size" key; the shipped template does.
sed -i '/"image#power-trigger"[[:space:]]*:[[:space:]]*{/,/}/ s/"size"[[:space:]]*:[[:space:]]*[0-9][0-9]*/"size": '"$ICON_SIZE"'/' "$TEMPLATE"
sed -i '/"tray"[[:space:]]*:[[:space:]]*{/,/}/ s/"icon-size"[[:space:]]*:[[:space:]]*[0-9][0-9]*/"icon-size": '"$TRAY_ICON_SIZE"'/' "$TEMPLATE"
log "DEBUG" "config.template image#power-trigger=${ICON_SIZE}, tray=${TRAY_ICON_SIZE}"

# 3. Regenerate the live config from the template. The builder also resolves
#    the translation placeholders, so the sizes and the UI language stay in
#    sync.
if [[ ! -x "$BUILDER" ]]; then
    log "ERROR" "Waybar config builder not found: $BUILDER"
    exit 1
fi
"$BUILDER" || {
    log "ERROR" "Waybar config builder failed"
    exit 1
}

# 4. Pinned-application image slots. Only the image#app-pin-N objects are
#    touched; the group definition stays as it is.
if [[ -f "$APP_PINS" ]] && grep -q '"image#app-pin-' "$APP_PINS"; then
    tmp=$(mktemp "${APP_PINS}.XXXXXX") || {
        log "ERROR" "Cannot create a temporary file next to app-pins.conf"
        exit 1
    }
    if jq --argjson size "$ICON_SIZE" '
        with_entries(
            if (.key | test("^image#app-pin-[0-9]+$")) and (.value | type == "object")
            then .value.size = $size
            else .
            end
        )' "$APP_PINS" > "$tmp"; then
        cat "$tmp" > "$APP_PINS"
        rm -f "$tmp"
        log "DEBUG" "app-pins.conf icon size=${ICON_SIZE}"
    else
        rm -f "$tmp"
        log "ERROR" "Cannot update app-pins.conf"
        exit 1
    fi
fi

# 5. Reload the running bar. No Waybar is not an error: this helper can run
#    before the bar starts.
pkill -SIGUSR2 -x waybar 2>/dev/null || true

log "INFO" "Waybar sizes synced: font=${SIZE}, icon=${ICON_SIZE}"
