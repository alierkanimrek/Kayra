#!/usr/bin/env bash
#
# kayra-theme-monitor.sh - Re-apply the Kayra theme when the GTK theme changes.
#
# Watches the GTK theme settings (gsettings, ~/.config/gtk-3.0 and
# ~/.config/kayra) and re-applies the palette when the active theme or color
# scheme changes. Only active when auto_theme is true in settings.conf.
#
# The generated files (~/.config/gtk-4.0, sway, swaync and fuzzel) are outputs
# of kayra-change-theme.sh. They are deliberately not watched, and only the
# settings files below are accepted, so applying the palette can never retrigger
# the monitor and create a feedback loop.
#
# The palette is read by kayra-theme-probe.gjs and applied by
# kayra-change-theme.sh. The monitor does not run at startup: the first
# palette update is triggered by the first settings change.
#
# Started by the sway session, guarded by single_instance.
#
# Used libraries: single-instance.sh, settings-conf.sh, klog.sh, kayra-lib.sh.
# Used commands: gsettings, inotifywait, mktemp, kayra-theme-probe.gjs,
#                kayra-change-theme.sh
#

set -uo pipefail
export LC_ALL=C.UTF-8

source /usr/lib/kayra/single-instance.sh
single_instance

source /usr/lib/kayra/klog.sh
source /usr/lib/kayra/settings-conf.sh
source /usr/lib/kayra/kayra-lib.sh

PROBE=/usr/bin/kayra-theme-probe.gjs
APPLY=/usr/bin/kayra-change-theme.sh

CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
# Source of truth only. gtk-4.0 holds generated output and must not be watched.
WATCH_DIRS=(
    "$CONFIG_HOME/gtk-3.0"
    "$CONFIG_HOME/kayra"
)

# Reads the active palette and hands it to the apply script.
# Returns non-zero when the probe or the apply script fails.
on_change() {
    local auto_theme probe_out probe_err rc apply_rc

    auto_theme=$(conf_get auto_theme)
    if [ "$auto_theme" != "true" ]; then
        log DEBUG "auto_theme is not true; theme not updated"
        return 0
    fi

    probe_err=$(mktemp "${TMPDIR:-/tmp}/kayra-theme-probe.XXXXXX") || {
        log ERROR "cannot create a temporary file for the probe output"
        return 1
    }

    probe_out=$("$PROBE" 2>"$probe_err")
    rc=$?

    if [ "$rc" -ne 0 ]; then
        log ERROR "theme probe failed: $(<"$probe_err")"
        rm -f "$probe_err"
        return 1
    fi
    rm -f "$probe_err"

    if [ -z "$probe_out" ]; then
        log ERROR "theme probe returned no output"
        return 1
    fi

    # kayra-change-theme.sh reports the outcome in its exit code:
    # 0 = nothing changed, 10 = palette applied, anything else = error.
    if "$APPLY" "$probe_out"; then
        apply_rc=0
    else
        apply_rc=$?
    fi

    case "$apply_rc" in
        0)  log DEBUG "theme colors are unchanged" ;;
        10) log INFO "theme colors updated" ;;
        *)
            log ERROR "failed to apply the theme colors (exit $apply_rc)"
            return 1
            ;;
    esac

    return 0
}

# Feeds gsettings and inotify events into the same stream. The loop below
# reads one line per event.
event_stream() {
    local dir

    if command -v gsettings >/dev/null 2>&1; then
        gsettings monitor org.gnome.desktop.interface 2>/dev/null \
            | grep --line-buffered -E 'gtk-theme|color-scheme' &
    fi

    if command -v inotifywait >/dev/null 2>&1; then
        for dir in "${WATCH_DIRS[@]}"; do
            [ -d "$dir" ] || continue
            # Accept only the settings files that are real inputs. Temporary
            # files (for example .kayra-tmp.XXXXXX) and generated files never
            # match, so they cannot feed the monitor back into itself.
            inotifywait -m -q --format '%w%f' \
                --include 'settings\.(ini|conf)$' \
                -e close_write,moved_to,create,delete,attrib "$dir" &
        done
    fi

    wait
}

while :; do
    if ! read -r -t 5 _; then
        wayland_available || break
        continue
    fi
    while read -r -t 0.5 _; do :; done   # coalesce rapid successive events
    on_change
done < <(event_stream)
