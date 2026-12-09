#!/usr/bin/env bash
#
# kayra-clipboard-autopaste.sh - Send the paste shortcut to the focused window.
#
# The caller must have copied the selection already. This script only waits
# for the focus to return from fuzzel and sends Ctrl+V (Ctrl+Shift+V in
# terminal emulators). It never reads or writes the clipboard and never
# copies anything.
#
# It is called by kayra-clipboard-menu.sh only when the user enabled
# clipboard_paste_on_select. Running it directly always performs the paste
# attempt.
#
# Usage: kayra-clipboard-autopaste.sh
#
# Used commands: swaymsg, jq, wtype, head, sleep
# Used libraries: klog.sh

set -uo pipefail
export LC_ALL=C.UTF-8

source /usr/local/lib/kayra/klog.sh

# wtype is the package dependency that provides the virtual keyboard. Fail
# with a clear log line instead of the generic "command not found" message.
if ! command -v wtype >/dev/null 2>&1; then
    log ERROR "Auto-paste failed: wtype is not installed (install the wtype package)" >&2
    exit 1
fi

# Prints the app_id (Wayland) or class (XWayland) of the focused window.
focused_app() {
    swaymsg -t get_tree 2>/dev/null |
        jq -r '.. | objects | select(.focused == true) | (.app_id // .window_properties.class // "")' |
        head -n1
}

app=""

# Wait briefly for fuzzel to close and the previous window to regain focus.
for _ in {1..20}; do
    app=$(focused_app)
    [[ -n $app && $app != fuzzel ]] && break
    sleep 0.02
done

if [[ -z $app || $app == fuzzel ]]; then
    log WARN "Auto-paste skipped: the focused window could not be determined" >&2
    exit 1
fi

case "${app,,}" in
    waybar)
        log WARN "Auto-paste skipped: the focused window is $app" >&2
        exit 1
        ;;
    # Terminal emulators expect Ctrl+Shift+V by default.
    alacritty|foot|kitty|ghostty|com.mitchellh.ghostty|wezterm|org.wezfurlong.wezterm|xterm|urxvt|rxvt|gnome-terminal|gnome-terminal-server|org.gnome.terminal|org.gnome.console|kgx|konsole|org.kde.konsole|xfce4-terminal|tilix|com.gexperts.tilix|terminator|qterminal|sakura|lxterminal|mate-terminal)
        # The short delay lets wl-copy finish offering the selection.
        wtype -s 100 -M ctrl -M shift -k v -m shift -m ctrl || {
            log WARN "Auto-paste failed for $app: wtype could not send Ctrl+Shift+V" >&2
            exit 1
        }
        ;;
    *)
        wtype -s 100 -M ctrl -k v -m ctrl || {
            log WARN "Auto-paste failed for $app: wtype could not send Ctrl+V" >&2
            exit 1
        }
        ;;
esac

exit 0
