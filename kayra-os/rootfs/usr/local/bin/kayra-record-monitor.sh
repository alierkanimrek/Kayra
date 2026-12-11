#!/usr/bin/env bash
#
# kayra-record-monitor.sh - Waybar status producer for "custom/record".
#
# Event-driven monitor for the screen recording state. It blocks on
# inotifywait and only produces a new Waybar JSON line when a watched file
# changes; there is no polling loop and no sleep-based fallback.
#
# Watched state:
#   ${XDG_RUNTIME_DIR:-...}/kayra-record/pid
#   ${XDG_RUNTIME_DIR:-...}/kayra-record/path
#   ~/.config/kayra/settings.conf       (record_icon)
#   ~/.config/kayra/keybindings.json    (shortcut tooltip)
#   /usr/local/share/kayra/data/keybindings-catalog.json
#
# Output:
#   record_icon=true, no recording  -> normal icon, class "idle"
#   record_icon=false, no recording -> empty text, class "hidden"
#   recording                       -> icon, class "recording", tooltip path
#
# inotifywait is the only state source. If it exits, the monitor logs an error
# and exits; the Waybar module restart-interval starts it again.
#
# Usage: kayra-record-monitor.sh   (executed by the Waybar module)
#
# Commands used: inotifywait, jq, head
# Used libraries: single-instance.sh, klog.sh, i18n.sh, settings-conf.sh,
#                 keybindings.sh, record-state.sh
#

set -uo pipefail
export LC_ALL=C.UTF-8

source /usr/local/lib/kayra/single-instance.sh
single_instance

source /usr/local/lib/kayra/record-state.sh
source /usr/local/lib/kayra/klog.sh
source /usr/local/lib/kayra/i18n.sh
source /usr/local/lib/kayra/settings-conf.sh
source /usr/local/lib/kayra/keybindings.sh
declare -n MSG=i18n_RECORD_MONITOR

# Symbols Nerd Font Mono (md-record_circle) glyph.
ICON=$(printf '%b' '\U000F0EC2')

CONF_DIR="${XDG_CONFIG_HOME:-${HOME:-}/.config}/kayra"
CATALOG_DIR=${KEYBINDINGS_CATALOG%/*}

last_json=""
last_class=""

mkdir -p -- "$RECORD_RUN_DIR" "$CONF_DIR" 2>/dev/null || true
chmod 0700 -- "$RECORD_RUN_DIR" 2>/dev/null || true

if ! command -v inotifywait >/dev/null 2>&1; then
    log ERROR "inotifywait not found (inotify-tools)" >&2
    exit 1
fi

for dir in "$RECORD_RUN_DIR" "$CONF_DIR" "$CATALOG_DIR"; do
    if [[ ! -d $dir ]]; then
        log ERROR "Watch directory not found: $dir" >&2
        exit 1
    fi
done

# The setting is enabled by default for older profiles that do not have the
# key yet, matching SETTING_DEFAULTS in kayra-settings-menu.sh.
record_icon_enabled() {
    local value

    value=$(conf_get record_icon 2>/dev/null | head -n1)
    [[ -z $value || $value == "true" ]]
}

# Current localized shortcut line. The monitor is event-driven, so the small
# jq cost only occurs when the state, settings or keybindings change.
shortcut_tooltip() {
    keybind_tooltip SCREEN_RECORD 2>/dev/null || true
}

emit() {
    local state pid path text tooltip class json shortcut

    state=$(record_read_state 2>/dev/null) || state=""
    shortcut=$(shortcut_tooltip)

    if [[ -z $state ]]; then
        if ! record_icon_enabled; then
            text=""
            tooltip=""
            class="hidden"
        else
            text="$ICON"
            tooltip="${MSG[TOOLTIP_IDLE]}"
            [[ -n $shortcut ]] && tooltip+=$'\n'"$shortcut"
            class="idle"
        fi
    else
        IFS=$'\t' read -r pid path <<<"$state"
        text="$ICON"
        tooltip=$(i18n_template "${MSG[TOOLTIP_RECORDING]}" "PATH=$path")
        tooltip+=$'\n'"${MSG[TOOLTIP_STOP]}"
        [[ -n $shortcut ]] && tooltip+=$'\n'"$shortcut"
        class="recording"
    fi

    json=$(jq -nc --arg text "$text" --arg tooltip "$tooltip" \
        --arg class "$class" \
        '{text: $text, tooltip: $tooltip, class: $class}') || return 1

    [[ $json == "$last_json" ]] && return 0

    printf '%s\n' "$json"
    last_json=$json

    if [[ $class != "$last_class" ]]; then
        log INFO "Recording icon state: $class" >&2
        last_class=$class
    fi
}

# Watch directories, not files: settings.conf and keybindings.json are replaced
# atomically with a temporary file and a rename. The event stream blocks in
# read; no polling is involved.
coproc WATCH {
    exec inotifywait -m -q --format '%w%f' \
        -e close_write,create,moved_to,moved_from,delete \
        "$RECORD_RUN_DIR" "$CONF_DIR" "$CATALOG_DIR" 2>/dev/null
}
WATCH_FD=${WATCH[0]}

emit

while IFS= read -r changed <&"$WATCH_FD"; do
    case "$changed" in
        "$RECORD_RUN_DIR"/pid|"$RECORD_RUN_DIR"/path|\
        "$CONF_DIR"/settings.conf|"$CONF_DIR"/keybindings.json|\
        "$CATALOG_DIR"/keybindings-catalog.json)
            # Coalesce a create/close/rename burst into one update.
            while IFS= read -r -t 0.2 _ <&"$WATCH_FD"; do :; done
            emit
            ;;
    esac
done

wait "$WATCH_PID" 2>/dev/null
log ERROR "inotifywait ended; monitor stopping" >&2
exit 1
