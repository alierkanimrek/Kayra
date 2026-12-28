#!/usr/bin/env bash
#
# kayra-animations-apply.sh - Apply the "animations" setting of Kayra OS.
#
# Reads the animations key of ~/.config/kayra/settings.conf and writes the
# generated motion stylesheets:
#   ~/.config/waybar/motion.css     Waybar hover and state transitions
#   ~/.config/swaync/motion.css     SwayNC notification and button motion
# The Waybar drawer transition is handled by kayra-waybar-config-builder.sh
# through the {{ANIM_DURATION}} placeholder of config.template, so the apply
# script rebuilds the Waybar config as well.
#
# The GTK setting gtk-enable-animations is updated in the gtk-3.0 and gtk-4.0
# settings.ini files and, when the schema is available, with gsettings.
#
# A false value writes empty motion files, so the imported rules disappear
# without touching the hand written style.css files. The running Waybar and
# SwayNC are reloaded only when a generated file actually changed.
#
# Usage: kayra-animations-apply.sh [--no-reload]
#
# --no-reload writes the generated files but does not signal Waybar or
# SwayNC. Use it during session startup while Waybar may still be initializing.
#
# Used libraries: klog.sh, settings-conf.sh, kayra-lib.sh
# Used commands: awk, cat, cmp, mktemp, mv, chmod, mkdir,
#                swaync-client, gsettings, stat,
#                kayra-waybar-config-builder.sh
#

set -uo pipefail
export LC_ALL=C.UTF-8

source /usr/lib/kayra/klog.sh
source /usr/lib/kayra/settings-conf.sh
source /usr/lib/kayra/kayra-lib.sh

if (( $# > 1 )); then
    printf 'Usage: %s [--no-reload]\n' "${0##*/}" >&2
    exit 2
fi
no_reload=0
case "${1:-}" in
    "") ;;
    --no-reload) no_reload=1 ;;
    *)
        printf 'Usage: %s [--no-reload]\n' "${0##*/}" >&2
        exit 2
        ;;
esac

CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
WAYBAR_DIR="$CONFIG_HOME/waybar"
SWAYNC_DIR="$CONFIG_HOME/swaync"
WAYBAR_MOTION="$WAYBAR_DIR/motion.css"
SWAYNC_MOTION="$SWAYNC_DIR/motion.css"
GTK3_INI="$CONFIG_HOME/gtk-3.0/settings.ini"
GTK4_INI="$CONFIG_HOME/gtk-4.0/settings.ini"
BUILDER="/usr/bin/kayra-waybar-config-builder.sh"

# Animations are enabled by default. Only an explicit false disables them, so
# an older settings file without the key keeps the default behaviour.
animations=$(conf_get animations || true)
animations=${animations%%$'\n'*}

case "$animations" in
    false) enabled=0 ;;
    *) enabled=1 ;;
esac

# Set to 1 when any generated file changes; controls the running shell reload.
changed=0

# write_atomic <target>
# Replaces the target with the standard input when the content changed.
write_atomic() {
    local target="$1" tmp
    mkdir -p "$(dirname -- "$target")" || return 1
    tmp=$(mktemp "${target}.XXXXXX") || {
        log ERROR "cannot create a temporary file for $target"
        return 1
    }
    cat > "$tmp" || {
        rm -f "$tmp"
        log ERROR "cannot write the temporary file for $target"
        return 1
    }
    chmod 0644 "$tmp" || {
        rm -f "$tmp"
        return 1
    }
    if [ -f "$target" ] && cmp -s "$tmp" "$target"; then
        rm -f "$tmp"
        return 0
    fi
    mv -f "$tmp" "$target" || {
        rm -f "$tmp"
        log ERROR "cannot replace $target"
        return 1
    }
    changed=1
    return 0
}

# update_gtk_ini <file> <0|1>
# Removes every gtk-enable-animations line and inserts the new value once
# after the [Settings] header. Other keys and sections stay unchanged.
update_gtk_ini() {
    local file="$1" value="$2" tmp
    mkdir -p "$(dirname -- "$file")" || return 1

    if [ ! -f "$file" ]; then
        printf '[Settings]\ngtk-enable-animations=%s\n' "$value" > "$file" || return 1
        changed=1
        return 0
    fi

    tmp=$(mktemp "${file}.XXXXXX") || {
        log ERROR "cannot create a temporary file for $file"
        return 1
    }
    awk -v value="$value" '
        BEGIN { inserted = 0 }
        /^\[Settings\][[:space:]]*$/ {
            print
            if (!inserted) {
                printf "gtk-enable-animations=%s\n", value
                inserted = 1
            }
            next
        }
        /^[[:space:]]*gtk-enable-animations[[:space:]]*=/ { next }
        { print }
        END {
            if (!inserted) {
                printf "\n[Settings]\ngtk-enable-animations=%s\n", value
            }
        }
    ' "$file" > "$tmp" || {
        rm -f "$tmp"
        log ERROR "cannot update $file"
        return 1
    }

    if [ -f "$file" ] && cmp -s "$tmp" "$file"; then
        rm -f "$tmp"
        return 0
    fi
    chmod --reference="$file" "$tmp" 2>/dev/null || chmod 0644 "$tmp"
    mv -f "$tmp" "$file" || {
        rm -f "$tmp"
        log ERROR "cannot replace $file"
        return 1
    }
    changed=1
    return 0
}

# Set when a generated file could not be written; the caller reverts the
# setting in that case.
status=0

# --- Generated Waybar motion ---------------------------------------------
if [ "$enabled" -eq 1 ]; then
    write_atomic "$WAYBAR_MOTION" <<'EOF'
/*
 * Kayra OS - Waybar motion (generated by kayra-animations-apply.sh)
 * Short transitions for hover and state colors. No looping animations.
 */
#workspaces button,
#mode,
#scratchpad,
#idle_inhibitor,
#battery,
#wireplumber,
#wireplumber.mic,
#custom-notification,
#custom-record,
#custom-network,
#custom-bluetooth,
#custom-wifi,
#custom-airplane,
#custom-game-mode,
#custom-removable-monitor,
#custom-xbps-updates-monitor {
    transition: color 120ms ease-out, background-color 120ms ease-out;
}

#image-power-trigger {
    transition: opacity 120ms ease-out;
}
EOF
    [ $? -eq 0 ] || status=1
else
    write_atomic "$WAYBAR_MOTION" <<'EOF'
/* Kayra OS - Waybar motion (generated by kayra-animations-apply.sh)
 * Animations are disabled in settings.conf. */
EOF
    [ $? -eq 0 ] || status=1
fi

# --- Generated SwayNC motion ---------------------------------------------
if [ "$enabled" -eq 1 ]; then
    write_atomic "$SWAYNC_MOTION" <<'EOF'
/*
 * Kayra OS - SwayNC motion (generated by kayra-animations-apply.sh)
 * A short fade for new notifications and hover transitions for buttons.
 * Only opacity is animated, so the layout does not shift.
 */
.notification-row {
    animation: kayra-notification-in 160ms ease-out;
}

@keyframes kayra-notification-in {
    from { opacity: 0; }
    to   { opacity: 1; }
}

button,
.notification,
.notification-action,
.close-button {
    transition: background-color 120ms ease-out, color 120ms ease-out;
}
EOF
    [ $? -eq 0 ] || status=1
else
    write_atomic "$SWAYNC_MOTION" <<'EOF'
/* Kayra OS - SwayNC motion (generated by kayra-animations-apply.sh)
 * Animations are disabled in settings.conf. */
EOF
    [ $? -eq 0 ] || status=1
fi

# --- Waybar drawer duration ----------------------------------------------
# The duration is part of the generated Waybar config, not of the stylesheet,
# so the config has to be rebuilt before the bar is reloaded.
waybar_config="$WAYBAR_DIR/config.jsonc"
waybar_before=$(stat -c '%i:%y:%s' "$waybar_config" 2>/dev/null || true)
if [ -x "$BUILDER" ]; then
    if ! "$BUILDER"; then
        log WARN "could not rebuild the Waybar config"
        status=1
    fi
else
    log WARN "Waybar config builder not found: $BUILDER"
    status=1
fi
waybar_after=$(stat -c '%i:%y:%s' "$waybar_config" 2>/dev/null || true)
if [ "$waybar_before" != "$waybar_after" ]; then
    changed=1
fi

# --- GTK animations ------------------------------------------------------
if [ "$enabled" -eq 1 ]; then
    gtk_value=1
else
    gtk_value=0
fi

if ! update_gtk_ini "$GTK3_INI" "$gtk_value"; then
    log WARN "could not update $GTK3_INI"
    status=1
fi
if ! update_gtk_ini "$GTK4_INI" "$gtk_value"; then
    log WARN "could not update $GTK4_INI"
    status=1
fi

if command -v gsettings >/dev/null 2>&1; then
    if [ "$enabled" -eq 1 ]; then
        gsettings set org.gnome.desktop.interface enable-animations true \
            >/dev/null 2>&1 ||
            log WARN "gsettings enable-animations could not be set"
    else
        gsettings set org.gnome.desktop.interface enable-animations false \
            >/dev/null 2>&1 ||
            log WARN "gsettings enable-animations could not be set"
    fi
fi

# --- Reload the running shell --------------------------------------------
if [ "$changed" -eq 1 ] && [ "$no_reload" -eq 0 ]; then
    waybar_reload
    swaync-client -rs >/dev/null 2>&1 || true
fi

log INFO "animations applied: enabled=$enabled"

exit "$status"
