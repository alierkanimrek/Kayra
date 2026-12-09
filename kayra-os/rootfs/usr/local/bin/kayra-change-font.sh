#!/usr/bin/env bash
#
# kayra-change-font.sh - Replace font names in configuration files.
#
# Usage: kayra-change-font.sh "new font name"
#
# Replaces the old shell font name (stored in ~/.config/kayra/settings.conf)
# with the new one in the Waybar, Fuzzel and SwayNC configuration files. GTK
# fonts are managed by nwg-look. When Alacritty automatic theming is enabled,
# kayra-alacritty-sync.sh applies the same font to Alacritty after the setting
# is saved.
#
# Used libraries: i18n.sh, klog.sh, notify.sh, settings-conf.sh
# Used commands: awk, grep, cat, mktemp, mkdir, pkill, swaync-client,
#                kayra-alacritty-sync.sh
#
set -euo pipefail
export LC_ALL=C.UTF-8

source /usr/local/lib/kayra/i18n.sh
declare -n MSG=i18n_FONT_SETTINGS
source /usr/local/lib/kayra/klog.sh
source /usr/local/lib/kayra/notify.sh
source /usr/local/lib/kayra/settings-conf.sh

# Shell configuration files. Alacritty and the GTK settings are separate
# consumers: Alacritty is updated by kayra-alacritty-sync.sh and GTK by
# nwg-look.
FILES=(
    "$HOME/.config/waybar/theme.css"
    "$HOME/.config/fuzzel/fuzzel.ini"
    "$HOME/.config/swaync/style.css"
)

ALACRITTY_SYNC=/usr/local/bin/kayra-alacritty-sync.sh

# Parameter check
if [[ $# -ne 1 ]]; then
    log ERROR "usage: kayra-change-font.sh \"new font name\""
    exit 1
fi

NEW_TEXT="$1"

# Check that settings.conf exists
if [[ ! -f "$CONFIG_FILE" ]]; then
    log ERROR "settings file not found: $CONFIG_FILE"
    notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_NO_SETTINGS]}"
    exit 1
fi

# Get the current font value from settings.conf
OLD_TEXT="$(conf_get font)"

if [[ -z "$OLD_TEXT" ]]; then
    log ERROR "no font value found in $CONFIG_FILE"
    notify_error "${MSG[NOTIFY_TITLE]}" \
        "$(i18n_template "${MSG[MSG_FONT_FAILED]}" FONT="$NEW_TEXT")"
    exit 1
fi

if [[ "$OLD_TEXT" == "$NEW_TEXT" ]]; then
    log INFO "font is already $NEW_TEXT"
    exit 0
fi

# Literal replacement: the font names are plain text, never regular expressions.
# awk receives the values through ENVIRON, because -v would interpret backslashes.
# The new content is written to a temporary file first and then copied over the
# original, so the inode and the file mode are kept.
CACHE_DIR="$HOME/.cache/kayra"
mkdir -p "$CACHE_DIR"
TMP_FILE="$(mktemp "$CACHE_DIR/font-change.XXXXXX")"
trap 'rm -f "$TMP_FILE"' EXIT

FAILED=0
CHANGED=0

for file in "${FILES[@]}"; do
    if [[ ! -f "$file" ]]; then
        log WARN "$file not found, skipping"
        continue
    fi

    if ! grep -qF -- "$OLD_TEXT" "$file"; then
        log INFO "font '$OLD_TEXT' not found in '$file', skipping"
        continue
    fi

    if OLD="$OLD_TEXT" NEW="$NEW_TEXT" awk '
        BEGIN { old = ENVIRON["OLD"]; new = ENVIRON["NEW"] }
        {
            out = ""; line = $0
            while ((p = index(line, old)) > 0) {
                out = out substr(line, 1, p - 1) new
                line = substr(line, p + length(old))
            }
            print out line
        }' "$file" > "$TMP_FILE" && cat "$TMP_FILE" > "$file"; then
        log DEBUG "updated $file"
        CHANGED=$((CHANGED + 1))
    else
        log ERROR "failed to update $file"
        FAILED=1
    fi
done

# Save the setting only when at least one file changed and no file failed.
if [[ "$FAILED" -eq 0 && "$CHANGED" -gt 0 ]]; then
    conf_set font "$NEW_TEXT"
    log INFO "font changed to $NEW_TEXT"

    # Alacritty is a separate consumer: the sync script checks the
    # auto_theme/alacritty_auto_theme switches and never touches the colors.
    if "$ALACRITTY_SYNC" font; then
        :
    else
        rc=$?
        [ "$rc" -eq 1 ] ||
            log WARN "Alacritty font sync failed (exit $rc)"
    fi

    # Reload the GTK applications that read their stylesheet at runtime.
    pkill -SIGUSR2 -x waybar 2>/dev/null || true
    if command -v swaync-client >/dev/null 2>&1; then
        swaync-client -rs >/dev/null 2>&1 || true
    fi

    notify_ok "${MSG[NOTIFY_TITLE]}" \
        "$(i18n_template "${MSG[MSG_FONT_CHANGED]}" FONT="$NEW_TEXT")"
else
    log ERROR "no file updated (changed=$CHANGED, failed=$FAILED), $CONFIG_FILE was not changed"
    notify_error "${MSG[NOTIFY_TITLE]}" \
        "$(i18n_template "${MSG[MSG_FONT_FAILED]}" FONT="$NEW_TEXT")"
    exit 1
fi
