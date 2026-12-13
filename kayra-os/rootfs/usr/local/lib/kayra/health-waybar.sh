#!/usr/bin/env bash
#
# health-waybar.sh - shared implementation of the Kayra health Waybar modules
#                    (source it; do not execute it).
#
# The seven kayra-health-*-monitor.sh wrappers call health_module_main() with
# one module id. This library reads the state document published by
# kayra-health-sampler, applies the user visibility/notification/detail
# settings and prints one Waybar JSON line when the output changes.
#
# Module ids:
#   cpu-load  cpu-temp  gpu-load  gpu-temp  mem  disk  net
#
# User settings in ~/.config/kayra/settings.conf:
#   show_health_info                 master visibility switch (default false)
#   health_module_<id>               per-module visibility (default true)
#   health_notify_<id>               per-module critical notifications
#                                    (default true only for disk)
#   health_module_<id>_detailed      detail view (default false)
#   health_notify_game_mode          mute notifications in game mode
#                                    (default true)
#
# The module text is a summary or a detail view. Limits are never shown in
# the detail view; they remain in the tooltip and in the admin limit menus.
# Bar text separates tokens (including the icon gap) with a Pango gap
# span; tooltips keep normal spaces.
#
# Load and temperature use three layers:
#   - the summary text and the Waybar class use a short average over the last
#     15 seconds of samples;
#   - the detail view shows the instantaneous value and its extra information;
#   - a critical notification is sent once the short average has stayed at or
#     above the critical threshold for 120 seconds (load) or 60 seconds
#     (temperature). One notification is sent per critical episode; the state
#     is re-armed only after the average falls one unit below the critical
#     threshold, so brief dips do not cause repeated notifications.
#   - the Waybar class uses a two unit recovery margin for the same reason.
#
# Samples are timestamped with the sampler's ts_epoch. Samples older than the
# window are dropped, and a repeated ts_epoch is not added twice.
#
# Network limits are read from the system settings on every sample:
#   health_net_err_delta, health_net_drop_delta, health_net_hold_seconds,
#   health_net_cooldown_seconds (defaults 1, 1, 30, 300).
#
# Used libraries: settings-conf.sh, i18n.sh, klog.sh, notify.sh,
#                 single-instance.sh, game-mode-conf.sh.
# Used commands: jq, awk, sed, date, sleep, printf.
#

set -uo pipefail
export LC_ALL=C.UTF-8

source /usr/local/lib/kayra/settings-conf.sh
source /usr/local/lib/kayra/single-instance.sh
source /usr/local/lib/kayra/klog.sh
source /usr/local/lib/kayra/notify.sh
source /usr/local/lib/kayra/game-mode-conf.sh

# Keep a missing language array harmless on a partial deployment.
declare -A i18n_HEALTH_MONITOR=()
source /usr/local/lib/kayra/i18n.sh
declare -n HEALTH_MSG=i18n_HEALTH_MONITOR

HEALTH_STATE_FILE=${HEALTH_STATE_FILE:-/run/kayra-health/state.json}

# Short display averages and critical notification persistence. Load and
# temperature have separate constants so they can be tuned independently.
HEALTH_LOAD_AVG_WINDOW_SECONDS=15
HEALTH_TEMP_AVG_WINDOW_SECONDS=15
HEALTH_LOAD_NOTIFY_PERSIST_SECONDS=120
HEALTH_TEMP_NOTIFY_PERSIST_SECONDS=60
HEALTH_LOAD_NOTIFY_REARM_MARGIN=1
HEALTH_TEMP_NOTIFY_REARM_MARGIN=1
HEALTH_AVG_CLASS_HYSTERESIS=2

HEALTH_MODULES=(cpu-load cpu-temp gpu-load gpu-temp mem disk net)

declare -A HEALTH_MODULE_SETTING=(
    [cpu-load]=health_module_cpu_load
    [cpu-temp]=health_module_cpu_temp
    [gpu-load]=health_module_gpu_load
    [gpu-temp]=health_module_gpu_temp
    [mem]=health_module_mem
    [disk]=health_module_disk
    [net]=health_module_net
)

declare -A HEALTH_NOTIFY_SETTING=(
    [cpu-load]=health_notify_cpu_load
    [cpu-temp]=health_notify_cpu_temp
    [gpu-load]=health_notify_gpu_load
    [gpu-temp]=health_notify_gpu_temp
    [mem]=health_notify_mem
    [disk]=health_notify_disk
    [net]=health_notify_net
)

declare -A HEALTH_DETAIL_SETTING=(
    [cpu-load]=health_module_cpu_load_detailed
    [cpu-temp]=health_module_cpu_temp_detailed
    [gpu-load]=health_module_gpu_load_detailed
    [gpu-temp]=health_module_gpu_temp_detailed
    [mem]=health_module_mem_detailed
    [disk]=health_module_disk_detailed
    [net]=health_module_net_detailed
)

# Symbols Nerd Font Mono (MDI) codepoints used by the Waybar modules.
ICON_CPU_LOAD=$(printf '%b' '\U000F09D1')   # md-brain
ICON_CPU_TEMP=$ICON_CPU_LOAD                # same glyph as the load module
ICON_GPU_LOAD=$(printf '%b' '\U000F08AE')   # md-expansion_card
ICON_GPU_TEMP=$ICON_GPU_LOAD                # same glyph as the load module
ICON_MEM=$(printf '%b' '\U000F035B')         # md-memory
ICON_DISK=$(printf '%b' '\U000F02CA')       # md-harddisk
ICON_NET=$(printf '%b' '\U000F0317')        # md-lan

# Narrow Pango gap used between tokens and after icons in the bar text. The
# relative span size keeps the gap at about 0.3em, independent of the primary
# monospace font metrics.
GAP='<span font_size="50%"> </span>'

# Symbols Nerd Font Mono (MDI) codepoints used by the notifications. notify.sh renders
# them with the same Nerd Font, keeping Waybar and notification glyphs aligned.
declare -A HEALTH_NOTIFY_ICON=(
    [cpu-load]=$ICON_CPU_LOAD
    [cpu-temp]=$ICON_CPU_TEMP
    [gpu-load]=$ICON_GPU_LOAD
    [gpu-temp]=$ICON_GPU_TEMP
    [mem]=$ICON_MEM
    [disk]=$ICON_DISK
    [net]=$ICON_NET
)

# Notification transition state. One process serves one module, so plain
# globals are safe.
HEALTH_LAST_CRITICAL=0
HEALTH_INITIALIZED=0
HEALTH_LAST_NOTIFY=0

# Short average history. The sampler timestamp is stored next to every value
# so the window is measured in seconds, not in samples.
HEALTH_HISTORY_VALUES=()
HEALTH_HISTORY_TS=()
HEALTH_HISTORY_LAST_TS=""
HEALTH_HISTORY_REWOUND=0
HEALTH_LAST_CLASS=""

# Critical notification persistence for the averaged modules.
HEALTH_CRIT_SINCE=0
HEALTH_NOTIFY_CRITICAL=0

# Network event state.
NET_PREV_ERR=""
NET_PREV_DROP=""
NET_LAST_ERR_TS=0
NET_LAST_DROP_TS=0
NET_LAST_NOTIFY_TS=0
NET_EVENT_ERR=0
NET_EVENT_DROP=0

# Evaluation result globals, filled by health_eval_*.
EVAL_TEXT=""
EVAL_TOOLTIP=""
EVAL_CLASS=""
EVAL_CRITICAL=0
EVAL_HIDE=0
EVAL_NOTIFY_TITLE=""
EVAL_NOTIFY_BODY=""
EVAL_NOTIFY_AVERAGE=0
EVAL_NOTIFY_CRITICAL=0
EVAL_NET_EVENT=0
EVAL_NET_EVENT_KIND=""

hmsg() {  # hmsg <key> [fallback]
    local value="${HEALTH_MSG[$1]-}"
    [ -n "$value" ] || value="${2:-}"
    printf '%s' "$value"
}

health_conf_bool() {  # health_conf_bool <key> <default>
    local key=$1 default=$2 value
    value=$(conf_get "$key" 2>/dev/null | head -n1)
    [ -n "$value" ] || value=$default
    [ "$value" = "true" ]
}

health_system_int() {  # health_system_int <key> <default>
    local key=$1 default=$2 value
    value=$(system_conf_get "$key" 2>/dev/null) || value=""
    [[ $value =~ ^[0-9]+$ ]] || value=$default
    printf '%s' "$value"
}

health_module_visible() {  # health_module_visible <id>
    local id=${1:-}
    health_conf_bool show_health_info false || return 1
    health_conf_bool "${HEALTH_MODULE_SETTING[$id]:-}" true
}

health_load_shown() {  # health_load_shown <cpu-load|gpu-load> <state>
    local id=${1:-} state=${2:-}
    health_module_visible "$id" || return 1
    case $id in
        cpu-load)
            jq -e '(.cpu.usage // null) | type == "number"' \
                <<<"$state" >/dev/null 2>&1
            ;;
        gpu-load)
            jq -e '(.gpu.busy_pct // null) | type == "number"' \
                <<<"$state" >/dev/null 2>&1
            ;;
        *) return 1 ;;
    esac
}

health_notify_enabled() {  # health_notify_enabled <id>
    local id=${1:-} default=false
    [ "$id" = "disk" ] && default=true
    health_conf_bool "${HEALTH_NOTIFY_SETTING[$id]:-}" "$default"
}

health_module_detailed() {  # health_module_detailed <id>
    local id=${1:-}
    health_conf_bool "${HEALTH_DETAIL_SETTING[$id]:-}" false
}


health_notifications_suppressed() {
    health_conf_bool health_notify_game_mode true || return 1
    gm_recover_stale_state
    gm_state_active
}

health_state_read() {
    [ -r "$HEALTH_STATE_FILE" ] || return 1
    jq -c . "$HEALTH_STATE_FILE" 2>/dev/null
}

health_state_fresh() {  # health_state_fresh <state-json>
    local state=${1:-} ts now interval max
    [ -n "$state" ] || return 1
    ts=$(jq -r '.ts_epoch // 0' <<<"$state" 2>/dev/null) || ts=0
    interval=$(jq -r '.interval_ms // 5000' <<<"$state" 2>/dev/null) || interval=5000
    [[ $ts =~ ^[0-9]+$ ]] || return 1
    [[ $interval =~ ^[0-9]+$ ]] || interval=5000
    printf -v now '%(%s)T' -1
    max=$(( interval / 1000 * 3 ))
    (( max < 15 )) && max=15
    (( now - ts <= max ))
}

health_interval_seconds() {  # health_interval_seconds <state-json>
    local state=${1:-} ms
    ms=$(jq -r '.interval_ms // 5000' <<<"$state" 2>/dev/null) || ms=5000
    [[ $ms =~ ^[0-9]+$ ]] || ms=5000
    ms=$(( ms / 1000 ))
    (( ms < 2 )) && ms=2
    (( ms > 10 )) && ms=10
    printf '%s' "$ms"
}

health_alert_level() {  # health_alert_level <state-json> <id...>
    local state=${1:-}
    shift
    local ids
    ids=$(jq -cn --args '$ARGS.positional' "$@" 2>/dev/null) || return 1
    jq -r --argjson ids "$ids" '
        ([.alerts[]? | select(.id as $id | $ids | index($id)) | .level]
         | if any(. == "critical") then "critical"
           elif any(. == "warning") then "warning"
           else "" end)
    ' <<<"$state" 2>/dev/null
}

health_disk_alert_level() {  # health_disk_alert_level <state-json>
    local state=${1:-}
    jq -r '
        ([.alerts[]?
          | select((.id == "disk") or (.id | startswith("disk@")))
          | .level]
         | if any(. == "critical") then "critical"
           elif any(. == "warning") then "warning"
           else "" end)
    ' <<<"$state" 2>/dev/null
}

health_disk_selected_mount() {  # health_disk_selected_mount <state-json>
    local state=${1:-}
    jq -r '
        . as $s
        | ($s.disk.mounts // []) as $mounts
        | (($mounts | to_entries
            | map({key: .value.path, value: .key}) | from_entries)) as $order
        | ([ $s.alerts[]?
             | select((.id == "disk") or (.id | startswith("disk@")))
           ]) as $alerts
        | if ($mounts | length) == 0 then empty
          else
            ($alerts
              | map(. + {mount: (.mount // (.id | sub("^disk@"; "")))})
              | map(select($order[.mount] != null))
              | sort_by(
                  (if .level == "critical" then 0 else 1 end),
                  (-(.value // 0)),
                  ($order[.mount] // 9999)
                )) as $sorted
            | if ($sorted | length) > 0 then $sorted[0].mount
              else $mounts[0].path
              end
          end
    ' <<<"$state" 2>/dev/null
}

health_disk_selected_pct() {  # health_disk_selected_pct <state-json> <mount>
    local state=${1:-} mount=${2:-}
    jq -r --arg p "$mount" '
        (.disk.mounts[]? | select(.path == $p) | .used_pct) // empty
    ' <<<"$state" 2>/dev/null
}

health_disk_critical_mounts() {  # health_disk_critical_mounts <state-json>
    local state=${1:-}
    jq -r '
        [.alerts[]?
         | select((.id == "disk") or (.id | startswith("disk@")))
         | select(.level == "critical")
         | (.mount // (.id | sub("^disk@"; "")))]
        | join(", ")
    ' <<<"$state" 2>/dev/null
}

health_state_ts() {  # health_state_ts <state-json>
    local state=${1:-} ts
    ts=$(jq -r '.ts_epoch // 0' <<<"$state" 2>/dev/null) || ts=0
    if [[ $ts =~ ^[0-9]+$ ]] && (( ts > 0 )); then
        printf '%s' "$ts"
    else
        printf '%(%s)T' -1
    fi
}

health_average_level() {  # health_average_level <avg> <warn> <crit> <previous>
    local avg=$1 warn=$2 crit=$3 previous=${4:-}
    local margin=$HEALTH_AVG_CLASS_HYSTERESIS

    if (( avg >= crit )); then
        printf 'critical'
    elif [[ $previous == critical ]] && (( avg >= crit - margin )); then
        printf 'critical'
    elif (( avg >= warn )); then
        printf 'warning'
    elif [[ $previous == warning ]] && (( avg >= warn - margin )); then
        printf 'warning'
    fi
}

health_history_clear() {
    HEALTH_HISTORY_VALUES=()
    HEALTH_HISTORY_TS=()
    HEALTH_HISTORY_LAST_TS=""
    HEALTH_HISTORY_REWOUND=0
}

health_history_add() {  # health_history_add <ts> <value> <window>
    local ts=$1 value=$2 window=$3
    local cutoff count i

    [[ $ts =~ ^[0-9]+$ && $value =~ ^[0-9]+$ ]] || return 1
    [[ $window =~ ^[0-9]+$ ]] && (( window > 0 )) || window=15

    HEALTH_HISTORY_REWOUND=0
    if [[ -n $HEALTH_HISTORY_LAST_TS ]]; then
        if (( ts < HEALTH_HISTORY_LAST_TS )); then
            health_history_clear
            HEALTH_HISTORY_REWOUND=1
        elif (( ts == HEALTH_HISTORY_LAST_TS )); then
            return 0
        fi
    fi

    HEALTH_HISTORY_VALUES+=("$value")
    HEALTH_HISTORY_TS+=("$ts")
    HEALTH_HISTORY_LAST_TS=$ts

    cutoff=$(( ts - window ))
    count=${#HEALTH_HISTORY_TS[@]}
    i=0
    while (( i + 1 < count )) && (( HEALTH_HISTORY_TS[i] < cutoff )); do
        i=$((i + 1))
    done
    if (( i > 0 )); then
        HEALTH_HISTORY_VALUES=("${HEALTH_HISTORY_VALUES[@]:i}")
        HEALTH_HISTORY_TS=("${HEALTH_HISTORY_TS[@]:i}")
    fi
}

# Fill the display window with the current value when the instantaneous value
# falls below the critical threshold. This deliberately lowers the average and
# gives the notification state a fresh start without waiting for the old high
# samples to age out.
health_history_fill_window() {  # health_history_fill_window <ts> <value> <window> <step>
    local ts=$1 value=$2 window=$3 step=$4
    local count i t

    [[ $ts =~ ^[0-9]+$ && $value =~ ^[0-9]+$ ]] || return 1
    [[ $window =~ ^[0-9]+$ ]] && (( window > 0 )) || window=15
    [[ $step =~ ^[0-9]+$ ]] && (( step > 0 )) || step=5

    HEALTH_HISTORY_REWOUND=0
    if [[ -n $HEALTH_HISTORY_LAST_TS ]]; then
        if (( ts < HEALTH_HISTORY_LAST_TS )); then
            HEALTH_HISTORY_REWOUND=1
        elif (( ts == HEALTH_HISTORY_LAST_TS )); then
            return 0
        fi
    fi

    count=$(( (window + step - 1) / step ))
    (( count < 1 )) && count=1
    HEALTH_HISTORY_VALUES=()
    HEALTH_HISTORY_TS=()
    for (( i = count - 1; i >= 0; i-- )); do
        t=$(( ts - i * step ))
        (( t < 0 )) && t=0
        HEALTH_HISTORY_VALUES+=("$value")
        HEALTH_HISTORY_TS+=("$t")
    done
    HEALTH_HISTORY_LAST_TS=$ts
}

health_history_avg() {
    local count=${#HEALTH_HISTORY_VALUES[@]}
    local sum=0 value

    (( count > 0 )) || return 1
    for value in "${HEALTH_HISTORY_VALUES[@]}"; do
        sum=$(( sum + value ))
    done
    printf '%s' "$(( sum / count ))"
}

health_metric_reset() {
    health_history_clear
    HEALTH_LAST_CLASS=""
    HEALTH_CRIT_SINCE=0
    HEALTH_NOTIFY_CRITICAL=0
}

health_update_notify_state() {  # <avg> <crit> <persist> <margin>
    local avg=$1 crit=$2 persist=$3 margin=$4 now

    [[ $avg =~ ^[0-9]+$ && $crit =~ ^[0-9]+$ ]] || return 1
    [[ $persist =~ ^[0-9]+$ ]] || persist=0
    [[ $margin =~ ^[0-9]+$ ]] || margin=0
    printf -v now '%(%s)T' -1

    if (( avg >= crit )); then
        if (( HEALTH_CRIT_SINCE == 0 || now < HEALTH_CRIT_SINCE )); then
            HEALTH_CRIT_SINCE=$now
        fi
        if (( now - HEALTH_CRIT_SINCE >= persist )); then
            HEALTH_NOTIFY_CRITICAL=1
        fi
    elif (( HEALTH_CRIT_SINCE > 0 && avg >= crit - margin )); then
        # A small dip keeps the timer and the current notification state.
        :
    else
        HEALTH_CRIT_SINCE=0
        HEALTH_NOTIFY_CRITICAL=0
    fi
}

health_format_freq() {  # health_format_freq <mhz>
    awk -v value="${1:-0}" 'BEGIN {
        if (value >= 1000) printf "%.1f GHz", value / 1000
        else printf "%d MHz", value
    }'
}

health_format_rate() {  # health_format_rate <bytes-per-second> [compact|full]
    local value=${1:-} style=${2:-full}
    if ! [[ $value =~ ^[0-9]+$ ]]; then
        printf 'N/A'
        return 0
    fi
    awk -v value="$value" -v style="$style" 'BEGIN {
        if (value < 1024) {
            if (style == "compact") printf "%dB", value
            else printf "%d B/s", value
        } else if (value < 1048576) {
            if (style == "compact") {
                if (value >= 102400) printf "%.0fK", value / 1024
                else printf "%.1fK", value / 1024
            } else {
                if (value >= 102400) printf "%.0f KB/s", value / 1024
                else printf "%.1f KB/s", value / 1024
            }
        } else if (value < 1073741824) {
            if (style == "compact") {
                if (value >= 104857600) printf "%.0fM", value / 1048576
                else printf "%.1fM", value / 1048576
            } else {
                if (value >= 104857600) printf "%.0f MB/s", value / 1048576
                else printf "%.1f MB/s", value / 1048576
            }
        } else {
            if (style == "compact") printf "%.1fG", value / 1073741824
            else printf "%.1f GB/s", value / 1073741824
        }
    }'
}

health_format_mb() {  # health_format_mb <megabytes>
    awk -v value="${1:-0}" 'BEGIN {
        if (value >= 1024) printf "%.1f GB", value / 1024
        else printf "%d MB", value
    }'
}

health_format_gb() {  # health_format_gb <megabytes>
    awk -v value="${1:-0}" 'BEGIN { printf "%.1fG", value / 1024 }'
}

health_format_vram_pair() {  # health_format_vram_pair <used-mb> <total-mb>
    local used=${1:-} total=${2:-}
    if ! [[ $used =~ ^[0-9]+$ && $total =~ ^[0-9]+$ ]]; then
        printf 'N/A'
        return 0
    fi
    awk -v u="$used" -v t="$total" 'BEGIN {
        if (t >= 1024) printf "%.1f/%.1f GB", u / 1024, t / 1024
        else printf "%d/%d MB", u, t
    }'
}

health_emit() {  # health_emit <text> <tooltip> <class>
    jq -cn --arg text "${1:-}" --arg tooltip "${2:-}" --arg class "${3:-}" \
        '{text: $text, tooltip: $tooltip, class: $class}'
}

health_markup_escape() {  # health_markup_escape <text>
    local text=${1:-}
    printf '%s' "$text" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g'
}

health_gapify() {  # health_gapify <plain-text>
    local text=${1:-}
    printf '%s' "${text// /$GAP}"
}

health_hidden() {
    health_emit "" "" "hidden"
}

health_eval_cpu_load() {  # health_eval_cpu_load <state> <detailed>
    local state=$1 detailed=$2
    local usage freq l1 l5 l15 cores warn crit class text
    local ts step window persist margin avg count

    read -r usage freq l1 l5 l15 cores warn crit < <(jq -r '
        [ (.cpu.usage // "null"), (.cpu.freq_mhz // "null"),
          (.cpu.load1 // "null"), (.cpu.load5 // "null"),
          (.cpu.load15 // "null"), (.cpu.cores // "null"),
          (.thresholds.proc_warn_percent // "null"),
          (.thresholds.proc_crit_percent // "null") ] | @tsv
    ' <<<"$state" 2>/dev/null)

    EVAL_HIDE=0
    [[ $usage =~ ^[0-9]+$ ]] || { EVAL_HIDE=1; return; }
    [[ $warn =~ ^[0-9]+$ && $crit =~ ^[0-9]+$ ]] || { EVAL_HIDE=1; return; }

    ts=$(health_state_ts "$state")
    step=$(health_interval_seconds "$state")
    window=$HEALTH_LOAD_AVG_WINDOW_SECONDS
    persist=$HEALTH_LOAD_NOTIFY_PERSIST_SECONDS
    margin=$HEALTH_LOAD_NOTIFY_REARM_MARGIN

    if (( usage < crit )); then
        health_history_fill_window "$ts" "$usage" "$window" "$step"
    else
        health_history_add "$ts" "$usage" "$window"
    fi
    if (( HEALTH_HISTORY_REWOUND )); then
        HEALTH_LAST_CLASS=""
        HEALTH_CRIT_SINCE=0
        HEALTH_NOTIFY_CRITICAL=0
    fi
    avg=$(health_history_avg) || avg=$usage
    count=${#HEALTH_HISTORY_VALUES[@]}

    class=$(health_average_level "$avg" "$warn" "$crit" "$HEALTH_LAST_CLASS")
    EVAL_CLASS=$class
    HEALTH_LAST_CLASS=$class
    [[ $class == critical ]] && EVAL_CRITICAL=1

    EVAL_NOTIFY_AVERAGE=1
    health_update_notify_state "$avg" "$crit" "$persist" "$margin"
    EVAL_NOTIFY_CRITICAL=$HEALTH_NOTIFY_CRITICAL

    if (( detailed )); then
        text="$ICON_CPU_LOAD$GAP$usage%"
        if [[ $freq =~ ^[0-9]+$ ]]; then
            text+="$GAP$(health_gapify "$(health_format_freq "$freq")")"
        fi
    else
        text="$ICON_CPU_LOAD$GAP~${avg}%"
    fi
    EVAL_TEXT=$text

    EVAL_TOOLTIP=$(i18n_template \
        "$(hmsg TOOLTIP_CPU_LOAD 'CPU usage: {VALUE}%\nAverage (last {WINDOW}s, {COUNT} samples): {AVG}%\nLoad: {L1} / {L5} / {L15}\nCores: {CORES}\nFrequency: {FREQ}\nWarning: {WARN}% · Critical: {CRIT}%')" \
        VALUE="$usage" WINDOW="$window" COUNT="$count" AVG="$avg" \
        L1="${l1/#null/N/A}" L5="${l5/#null/N/A}" L15="${l15/#null/N/A}" \
        CORES="${cores/#null/N/A}" \
        FREQ="$([[ $freq =~ ^[0-9]+$ ]] && health_format_freq "$freq" || printf 'N/A')" \
        WARN="${warn/#null/N/A}" CRIT="${crit/#null/N/A}")
    EVAL_NOTIFY_TITLE=$(hmsg NOTIFY_TITLE_CPU_LOAD 'CPU load')
    EVAL_NOTIFY_BODY=$(i18n_template \
        "$(hmsg NOTIFY_CPU_LOAD 'CPU usage critical for {DURATION}s: average {AVG}% (current {VALUE}%)')" \
        DURATION="$persist" AVG="$avg" VALUE="$usage")
}

health_eval_cpu_temp() {  # health_eval_cpu_temp <state> <detailed>
    local state=$1 detailed=$2
    local temp warn crit class avg count text
    local ts step window persist margin

    read -r temp warn crit < <(jq -r '
        [ (.temp.cpu_c // "null"),
          (.thresholds.temp_cpu_warn_c // "null"),
          (.thresholds.temp_cpu_crit_c // "null") ] | @tsv
    ' <<<"$state" 2>/dev/null)

    EVAL_HIDE=0
    [[ $temp =~ ^[0-9]+$ ]] || { EVAL_HIDE=1; return; }
    [[ $warn =~ ^[0-9]+$ && $crit =~ ^[0-9]+$ ]] || { EVAL_HIDE=1; return; }

    ts=$(health_state_ts "$state")
    step=$(health_interval_seconds "$state")
    window=$HEALTH_TEMP_AVG_WINDOW_SECONDS
    persist=$HEALTH_TEMP_NOTIFY_PERSIST_SECONDS
    margin=$HEALTH_TEMP_NOTIFY_REARM_MARGIN

    if (( temp < crit )); then
        health_history_fill_window "$ts" "$temp" "$window" "$step"
    else
        health_history_add "$ts" "$temp" "$window"
    fi
    if (( HEALTH_HISTORY_REWOUND )); then
        HEALTH_LAST_CLASS=""
        HEALTH_CRIT_SINCE=0
        HEALTH_NOTIFY_CRITICAL=0
    fi
    avg=$(health_history_avg) || avg=$temp
    count=${#HEALTH_HISTORY_VALUES[@]}

    class=$(health_average_level "$avg" "$warn" "$crit" "$HEALTH_LAST_CLASS")
    EVAL_CLASS=$class
    HEALTH_LAST_CLASS=$class
    [[ $class == critical ]] && EVAL_CRITICAL=1

    EVAL_NOTIFY_AVERAGE=1
    health_update_notify_state "$avg" "$crit" "$persist" "$margin"
    EVAL_NOTIFY_CRITICAL=$HEALTH_NOTIFY_CRITICAL

    if (( detailed )); then
        text="${temp}°C"
    else
        text="~${avg}°C"
    fi
    # The load module normally carries the icon; add one when it is hidden.
    health_load_shown cpu-load "$state" || text="$ICON_CPU_TEMP$GAP$text"
    EVAL_TEXT=$text

    EVAL_TOOLTIP=$(i18n_template \
        "$(hmsg TOOLTIP_CPU_TEMP 'CPU temperature: {VALUE}°C\nAverage (last {WINDOW}s, {COUNT} samples): {AVG}°C\nWarning: {WARN}°C · Critical: {CRIT}°C')" \
        VALUE="$temp" WINDOW="$window" COUNT="$count" AVG="$avg" \
        WARN="${warn/#null/N/A}" CRIT="${crit/#null/N/A}")
    EVAL_NOTIFY_TITLE=$(hmsg NOTIFY_TITLE_CPU_TEMP 'CPU temperature')
    EVAL_NOTIFY_BODY=$(i18n_template \
        "$(hmsg NOTIFY_CPU_TEMP 'CPU temperature critical for {DURATION}s: average {AVG}°C (current {VALUE}°C)')" \
        DURATION="$persist" AVG="$avg" VALUE="$temp")
}

health_eval_gpu_load() {  # health_eval_gpu_load <state> <detailed>
    local state=$1 detailed=$2
    local busy used total vendor warn crit class text
    local ts step window persist margin avg count

    read -r busy used total vendor warn crit < <(jq -r '
        [ (.gpu.busy_pct // "null"), (.gpu.vram_used_mb // "null"),
          (.gpu.vram_total_mb // "null"), (.gpu.vendor // "null"),
          (.thresholds.proc_warn_percent // "null"),
          (.thresholds.proc_crit_percent // "null") ] | @tsv
    ' <<<"$state" 2>/dev/null)

    EVAL_HIDE=0
    [[ $busy =~ ^[0-9]+$ ]] || { EVAL_HIDE=1; return; }
    [[ $warn =~ ^[0-9]+$ && $crit =~ ^[0-9]+$ ]] || { EVAL_HIDE=1; return; }

    ts=$(health_state_ts "$state")
    step=$(health_interval_seconds "$state")
    window=$HEALTH_LOAD_AVG_WINDOW_SECONDS
    persist=$HEALTH_LOAD_NOTIFY_PERSIST_SECONDS
    margin=$HEALTH_LOAD_NOTIFY_REARM_MARGIN

    if (( busy < crit )); then
        health_history_fill_window "$ts" "$busy" "$window" "$step"
    else
        health_history_add "$ts" "$busy" "$window"
    fi
    if (( HEALTH_HISTORY_REWOUND )); then
        HEALTH_LAST_CLASS=""
        HEALTH_CRIT_SINCE=0
        HEALTH_NOTIFY_CRITICAL=0
    fi
    avg=$(health_history_avg) || avg=$busy
    count=${#HEALTH_HISTORY_VALUES[@]}

    class=$(health_average_level "$avg" "$warn" "$crit" "$HEALTH_LAST_CLASS")
    EVAL_CLASS=$class
    HEALTH_LAST_CLASS=$class
    [[ $class == critical ]] && EVAL_CRITICAL=1

    EVAL_NOTIFY_AVERAGE=1
    health_update_notify_state "$avg" "$crit" "$persist" "$margin"
    EVAL_NOTIFY_CRITICAL=$HEALTH_NOTIFY_CRITICAL

    if (( detailed )); then
        text="$ICON_GPU_LOAD$GAP$busy%"
        text+="$GAP$(health_gapify "$(health_format_vram_pair "$used" "$total")")"
    else
        text="$ICON_GPU_LOAD$GAP~${avg}%"
    fi
    EVAL_TEXT=$text

    EVAL_TOOLTIP=$(i18n_template \
        "$(hmsg TOOLTIP_GPU_LOAD 'GPU usage: {VALUE}%\nAverage (last {WINDOW}s, {COUNT} samples): {AVG}%\nVRAM: {USED} / {TOTAL}\nVendor: {VENDOR}\nWarning: {WARN}% · Critical: {CRIT}%')" \
        VALUE="$busy" WINDOW="$window" COUNT="$count" AVG="$avg" \
        USED="$([[ $used =~ ^[0-9]+$ ]] && health_format_mb "$used" || printf 'N/A')" \
        TOTAL="$([[ $total =~ ^[0-9]+$ ]] && health_format_mb "$total" || printf 'N/A')" \
        VENDOR="${vendor/#null/N/A}" \
        WARN="${warn/#null/N/A}" CRIT="${crit/#null/N/A}")
    EVAL_NOTIFY_TITLE=$(hmsg NOTIFY_TITLE_GPU_LOAD 'GPU load')
    EVAL_NOTIFY_BODY=$(i18n_template \
        "$(hmsg NOTIFY_GPU_LOAD 'GPU usage critical for {DURATION}s: average {AVG}% (current {VALUE}%)')" \
        DURATION="$persist" AVG="$avg" VALUE="$busy")
}

health_eval_gpu_temp() {  # health_eval_gpu_temp <state> <detailed>
    local state=$1 detailed=$2
    local temp warn crit class avg count text
    local ts step window persist margin

    read -r temp warn crit < <(jq -r '
        [ (.temp.gpu_c // "null"),
          (.thresholds.temp_gpu_warn_c // "null"),
          (.thresholds.temp_gpu_crit_c // "null") ] | @tsv
    ' <<<"$state" 2>/dev/null)

    EVAL_HIDE=0
    [[ $temp =~ ^[0-9]+$ ]] || { EVAL_HIDE=1; return; }
    [[ $warn =~ ^[0-9]+$ && $crit =~ ^[0-9]+$ ]] || { EVAL_HIDE=1; return; }

    ts=$(health_state_ts "$state")
    step=$(health_interval_seconds "$state")
    window=$HEALTH_TEMP_AVG_WINDOW_SECONDS
    persist=$HEALTH_TEMP_NOTIFY_PERSIST_SECONDS
    margin=$HEALTH_TEMP_NOTIFY_REARM_MARGIN

    if (( temp < crit )); then
        health_history_fill_window "$ts" "$temp" "$window" "$step"
    else
        health_history_add "$ts" "$temp" "$window"
    fi
    if (( HEALTH_HISTORY_REWOUND )); then
        HEALTH_LAST_CLASS=""
        HEALTH_CRIT_SINCE=0
        HEALTH_NOTIFY_CRITICAL=0
    fi
    avg=$(health_history_avg) || avg=$temp
    count=${#HEALTH_HISTORY_VALUES[@]}

    class=$(health_average_level "$avg" "$warn" "$crit" "$HEALTH_LAST_CLASS")
    EVAL_CLASS=$class
    HEALTH_LAST_CLASS=$class
    [[ $class == critical ]] && EVAL_CRITICAL=1

    EVAL_NOTIFY_AVERAGE=1
    health_update_notify_state "$avg" "$crit" "$persist" "$margin"
    EVAL_NOTIFY_CRITICAL=$HEALTH_NOTIFY_CRITICAL

    if (( detailed )); then
        text="${temp}°C"
    else
        text="~${avg}°C"
    fi
    # The load module normally carries the icon; add one when it is hidden.
    health_load_shown gpu-load "$state" || text="$ICON_GPU_TEMP$GAP$text"
    EVAL_TEXT=$text

    EVAL_TOOLTIP=$(i18n_template \
        "$(hmsg TOOLTIP_GPU_TEMP 'GPU temperature: {VALUE}°C\nAverage (last {WINDOW}s, {COUNT} samples): {AVG}°C\nWarning: {WARN}°C · Critical: {CRIT}°C')" \
        VALUE="$temp" WINDOW="$window" COUNT="$count" AVG="$avg" \
        WARN="${warn/#null/N/A}" CRIT="${crit/#null/N/A}")
    EVAL_NOTIFY_TITLE=$(hmsg NOTIFY_TITLE_GPU_TEMP 'GPU temperature')
    EVAL_NOTIFY_BODY=$(i18n_template \
        "$(hmsg NOTIFY_GPU_TEMP 'GPU temperature critical for {DURATION}s: average {AVG}°C (current {VALUE}°C)')" \
        DURATION="$persist" AVG="$avg" VALUE="$temp")
}

health_eval_mem() {  # health_eval_mem <state> <detailed>
    local state=$1 detailed=$2
    local avail total avail_mb swap warn crit class used used_mb text

    read -r avail total avail_mb swap warn crit < <(jq -r '
        [ (.mem.avail_pct // "null"), (.mem.total_mb // "null"),
          (.mem.avail_mb // "null"), (.mem.swap_used_pct // "null"),
          (.thresholds.mem_avail_warn_percent // "null"),
          (.thresholds.mem_avail_crit_percent // "null") ] | @tsv
    ' <<<"$state" 2>/dev/null)

    EVAL_HIDE=0
    if [[ $avail =~ ^[0-9]+$ ]]; then
        used=$(( 100 - avail ))
        used_mb=""
        if [[ $total =~ ^[0-9]+$ && $avail_mb =~ ^[0-9]+$ ]]; then
            used_mb=$(( total - avail_mb ))
        fi
    elif [[ $total =~ ^[0-9]+$ && $avail_mb =~ ^[0-9]+$ ]] && (( total > 0 )); then
        used=$(( (total - avail_mb) * 100 / total ))
        used_mb=$(( total - avail_mb ))
    else
        EVAL_HIDE=1
        return
    fi

    class=$(health_alert_level "$state" mem)
    EVAL_CLASS=$class
    [[ $class == critical ]] && EVAL_CRITICAL=1

    text="$ICON_MEM$GAP${used}%"
    if (( detailed )) && [[ $avail_mb =~ ^[0-9]+$ ]]; then
        text+="$GAP$(health_gapify "$(health_format_gb "$avail_mb")")"
    fi
    EVAL_TEXT=$text

    EVAL_TOOLTIP=$(i18n_template \
        "$(hmsg TOOLTIP_MEM 'Memory usage: {USED}%\nUsed: {USED_MB}\nAvailable: {AVAIL_MB}\nTotal: {TOTAL_MB}\nSwap: {SWAP}%\nWarning: {WARN}% available · Critical: {CRIT}% available')" \
        USED="$used" \
        USED_MB="$([[ $used_mb =~ ^[0-9]+$ ]] && health_format_mb "$used_mb" || printf 'N/A')" \
        AVAIL_MB="$([[ $avail_mb =~ ^[0-9]+$ ]] && health_format_mb "$avail_mb" || printf 'N/A')" \
        TOTAL_MB="$([[ $total =~ ^[0-9]+$ ]] && health_format_mb "$total" || printf 'N/A')" \
        SWAP="${swap/#null/N/A}" \
        WARN="${warn/#null/N/A}" CRIT="${crit/#null/N/A}")
    EVAL_NOTIFY_TITLE=$(hmsg NOTIFY_TITLE_MEM 'Memory')
    EVAL_NOTIFY_BODY=$(i18n_template \
        "$(hmsg NOTIFY_MEM 'Available memory critical: {VALUE}%')" \
        VALUE="${avail/#null/N/A}")
}

health_eval_disk() {  # health_eval_disk <state> <detailed>
    local state=$1 detailed=$2
    local selected selected_text pct class text parts joined path used free level level_label
    local -a mount_parts=()

    selected=$(health_disk_selected_mount "$state")
    [ -n "$selected" ] || { EVAL_HIDE=1; return; }
    pct=$(health_disk_selected_pct "$state" "$selected")
    [ -n "$pct" ] || { EVAL_HIDE=1; return; }

    class=$(health_disk_alert_level "$state")
    EVAL_CLASS=$class
    [[ $class == critical ]] && EVAL_CRITICAL=1

    selected_text=$(health_gapify "$(health_markup_escape "$selected")")
    if [[ $class == warning || $class == critical ]]; then
        text="$ICON_DISK$GAP$selected_text$GAP${pct}%"
    else
        text="$ICON_DISK$GAP${pct}%"
    fi

    while IFS=$'\t' read -r path used free; do
        [ -n "$path" ] || continue
        path=$(health_gapify "$(health_markup_escape "$path")")
        mount_parts+=("$path$GAP${used}%")
    done < <(jq -r '
        (.disk.mounts // [])[] | [.path, (.used_pct | tostring)] | @tsv
    ' <<<"$state" 2>/dev/null)

    if (( detailed )) && (( ${#mount_parts[@]} > 0 )); then
        joined=""
        for parts in "${mount_parts[@]}"; do
            [ -z "$joined" ] && joined=$parts || joined+="$GAP$parts"
        done
        text="$ICON_DISK$GAP$joined"
    fi
    EVAL_TEXT=$text

    EVAL_TOOLTIP=$(hmsg TOOLTIP_DISK_HEADER 'Disk usage')
    while IFS=$'\t' read -r path used free level; do
        [ -n "$path" ] || continue
        case $level in
            critical) level_label=$(hmsg LEVEL_CRITICAL 'critical') ;;
            warning)  level_label=$(hmsg LEVEL_WARNING 'warning') ;;
            *)        level_label=$(hmsg LEVEL_NORMAL 'normal') ;;
        esac
        EVAL_TOOLTIP+=$'\n'"$(i18n_template \
            "$(hmsg TOOLTIP_DISK_LINE '{PATH}: {PCT}% ({LEVEL}) {FREE} GB free')" \
            PATH="$path" PCT="$used" LEVEL="$level_label" FREE="$free")"
    done < <(jq -r '
        (.alerts // []) as $alerts
        | (.disk.mounts // [])[] as $m
        | (($alerts
             | map(select(
                 (.id == "disk" and .mount == $m.path)
                 or (.id == ("disk@" + $m.path))
               ))
             | .[0].level) // "normal") as $lvl
        | [$m.path, ($m.used_pct | tostring), ($m.free_gb | tostring), $lvl] | @tsv
    ' <<<"$state" 2>/dev/null)

    EVAL_NOTIFY_TITLE=$(hmsg NOTIFY_TITLE_DISK 'Disk usage')
    level_label=$(health_disk_critical_mounts "$state")
    [ -n "$level_label" ] || level_label="$selected"
    EVAL_NOTIFY_BODY=$(i18n_template \
        "$(hmsg NOTIFY_DISK 'Disk usage critical: {MOUNTS}')" MOUNTS="$level_label")
}

health_eval_net() {  # health_eval_net <state> <detailed>
    local state=$1 detailed=$2
    local rx tx err drop now class text rx_compact tx_compact rx_full tx_full
    local err_delta drop_delta hold

    err_delta=$(health_system_int health_net_err_delta 1)
    drop_delta=$(health_system_int health_net_drop_delta 1)
    hold=$(health_system_int health_net_hold_seconds 30)

    read -r rx tx err drop < <(jq -r '
        [ (.net.rx_bps // "null"), (.net.tx_bps // "null"),
          (.net.errs // "null"), (.net.drops // "null") ] | @tsv
    ' <<<"$state" 2>/dev/null)

    EVAL_HIDE=0
    NET_EVENT_ERR=0
    NET_EVENT_DROP=0

    if [[ $err =~ ^[0-9]+$ && $drop =~ ^[0-9]+$ ]]; then
        if [ -n "$NET_PREV_ERR" ] && [ -n "$NET_PREV_DROP" ]; then
            if (( err < NET_PREV_ERR || drop < NET_PREV_DROP )); then
                NET_LAST_ERR_TS=0
                NET_LAST_DROP_TS=0
            fi
            if (( err > NET_PREV_ERR && err - NET_PREV_ERR >= err_delta )); then
                NET_EVENT_ERR=1
                printf -v NET_LAST_ERR_TS '%(%s)T' -1
            fi
            if (( drop > NET_PREV_DROP && drop - NET_PREV_DROP >= drop_delta )); then
                NET_EVENT_DROP=1
                printf -v NET_LAST_DROP_TS '%(%s)T' -1
            fi
        fi
        NET_PREV_ERR=$err
        NET_PREV_DROP=$drop
    fi

    printf -v now '%(%s)T' -1
    class=""
    if (( now - NET_LAST_ERR_TS <= hold ||
          now - NET_LAST_DROP_TS <= hold )); then
        class=critical
    fi
    EVAL_CLASS=$class
    [[ $class == critical ]] && EVAL_CRITICAL=1

    rx_compact=$([[ $rx =~ ^[0-9]+$ ]] && health_format_rate "$rx" compact || printf '--')
    tx_compact=$([[ $tx =~ ^[0-9]+$ ]] && health_format_rate "$tx" compact || printf '--')
    rx_full=$([[ $rx =~ ^[0-9]+$ ]] && health_format_rate "$rx" full || printf 'N/A')
    tx_full=$([[ $tx =~ ^[0-9]+$ ]] && health_format_rate "$tx" full || printf 'N/A')

    if (( detailed )); then
        text="$ICON_NET$GAP↓$(health_gapify "$rx_full")$GAP↑$(health_gapify "$tx_full")"
    else
        text="$ICON_NET$GAP↓${rx_compact}$GAP↑${tx_compact}"
    fi
    if [[ $class == critical ]]; then
        if [[ $err =~ ^[0-9]+$ && $drop =~ ^[0-9]+$ ]]; then
            text+="${GAP}e${err}${GAP}d${drop}"
        fi
    fi
    EVAL_TEXT=$text

    EVAL_TOOLTIP=$(i18n_template \
        "$(hmsg TOOLTIP_NET 'Download: {RX}\nUpload: {TX}\nErrors: {ERRS}\nDrops: {DROPS}')" \
        RX="$rx_full" TX="$tx_full" \
        ERRS="${err/#null/N/A}" DROPS="${drop/#null/N/A}")

    EVAL_NET_EVENT=$(( NET_EVENT_ERR || NET_EVENT_DROP ))
    if (( NET_EVENT_ERR && NET_EVENT_DROP )); then
        EVAL_NET_EVENT_KIND=$(hmsg NET_KIND_BOTH 'errors and drops')
    elif (( NET_EVENT_ERR )); then
        EVAL_NET_EVENT_KIND=$(hmsg NET_KIND_ERRORS 'errors')
    else
        EVAL_NET_EVENT_KIND=$(hmsg NET_KIND_DROPS 'drops')
    fi
    EVAL_NOTIFY_TITLE=$(hmsg NOTIFY_TITLE_NET 'Network')
    EVAL_NOTIFY_BODY=$(i18n_template \
        "$(hmsg NOTIFY_NET 'Network {KIND} detected')" KIND="$EVAL_NET_EVENT_KIND")
}

health_eval_reset() {
    EVAL_TEXT=""
    EVAL_TOOLTIP=""
    EVAL_CLASS=""
    EVAL_CRITICAL=0
    EVAL_HIDE=0
    EVAL_NOTIFY_TITLE=""
    EVAL_NOTIFY_BODY=""
    EVAL_NOTIFY_AVERAGE=0
    EVAL_NOTIFY_CRITICAL=0
    EVAL_NET_EVENT=0
    EVAL_NET_EVENT_KIND=""
}

health_eval_module() {  # health_eval_module <id> <state> <detailed>
    health_eval_reset
    case $1 in
        cpu-load) health_eval_cpu_load "$2" "$3" ;;
        cpu-temp) health_eval_cpu_temp "$2" "$3" ;;
        gpu-load) health_eval_gpu_load "$2" "$3" ;;
        gpu-temp) health_eval_gpu_temp "$2" "$3" ;;
        mem)      health_eval_mem "$2" "$3" ;;
        disk)     health_eval_disk "$2" "$3" ;;
        net)      health_eval_net "$2" "$3" ;;
        *) return 1 ;;
    esac
}

health_send_notify() {  # health_send_notify <id>
    local id=${1:-}
    [ -n "$EVAL_NOTIFY_TITLE" ] || return 0
    NOTIFY_ICON="${HEALTH_NOTIFY_ICON[$id]:-}" notify_error \
        "$EVAL_NOTIFY_TITLE" "$EVAL_NOTIFY_BODY"
}

health_threshold_notify() {  # health_threshold_notify <id> <notify-enabled>
    local id=$1 notify=$2 critical

    critical=$EVAL_CRITICAL
    (( EVAL_NOTIFY_AVERAGE )) && critical=$EVAL_NOTIFY_CRITICAL

    if (( HEALTH_INITIALIZED == 0 )); then
        HEALTH_LAST_CRITICAL=$critical
        HEALTH_INITIALIZED=1
        return 0
    fi

    if (( critical == 1 && HEALTH_LAST_CRITICAL == 0 )); then
        HEALTH_LAST_CRITICAL=1
        if (( notify )) && ! health_notifications_suppressed; then
            health_send_notify "$id"
        fi
    else
        HEALTH_LAST_CRITICAL=$critical
    fi
}

health_net_notify() {  # health_net_notify <notify-enabled>
    local notify=$1 now cooldown

    (( EVAL_NET_EVENT )) || return 0
    (( notify )) || return 0
    health_notifications_suppressed && return 0

    cooldown=$(health_system_int health_net_cooldown_seconds 300)
    printf -v now '%(%s)T' -1
    (( now - NET_LAST_NOTIFY_TS >= cooldown )) || return 0
    NET_LAST_NOTIFY_TS=$now
    health_send_notify net
}

health_module_valid() {
    local id=${1:-}
    [[ -n ${HEALTH_MODULE_SETTING[$id]+x} ]]
}

health_module_main() {  # health_module_main <id>
    local id=${1:-} state last_json="" visible notify detailed interval json hidden

    health_module_valid "$id" || {
        printf 'health-waybar: unknown module id: %s\n' "$id" >&2
        return 2
    }

    single_instance
    log INFO "health module started: $id" >&2

    while :; do
        visible=0
        notify=0
        detailed=0
        health_module_visible "$id" && visible=1
        health_notify_enabled "$id" && notify=1
        health_module_detailed "$id" && detailed=1

        # A newly enabled notification flag starts with a fresh baseline so an
        # already active critical state is not announced retroactively.
        if (( notify == 1 && HEALTH_LAST_NOTIFY == 0 )); then
            HEALTH_INITIALIZED=0
        fi
        HEALTH_LAST_NOTIFY=$notify

        if (( visible == 0 && notify == 0 )); then
            health_metric_reset
            NET_PREV_ERR=""
            NET_PREV_DROP=""
            NET_LAST_ERR_TS=0
            NET_LAST_DROP_TS=0
            json=$(health_hidden)
            if [ "$json" != "$last_json" ]; then
                printf '%s\n' "$json"
                last_json=$json
            fi
            sleep 2
            continue
        fi

        state=$(health_state_read) || state=""
        if [ -z "$state" ] || ! health_state_fresh "$state"; then
            health_metric_reset
            NET_PREV_ERR=""
            NET_PREV_DROP=""
            NET_LAST_ERR_TS=0
            NET_LAST_DROP_TS=0
            HEALTH_INITIALIZED=0
            if (( visible )); then
                hidden=$(health_hidden)
                if [ "$hidden" != "$last_json" ]; then
                    printf '%s\n' "$hidden"
                    last_json=$hidden
                fi
            fi
            sleep 3
            continue
        fi

        health_eval_module "$id" "$state" "$detailed"

        if (( EVAL_HIDE )); then
            health_metric_reset
            HEALTH_LAST_CRITICAL=0
            HEALTH_INITIALIZED=0
            if (( visible )); then
                hidden=$(health_hidden)
                if [ "$hidden" != "$last_json" ]; then
                    printf '%s\n' "$hidden"
                    last_json=$hidden
                fi
            fi
            sleep "$(health_interval_seconds "$state")"
            continue
        fi

        if [[ $id == net ]]; then
            health_net_notify "$notify"
        else
            health_threshold_notify "$id" "$notify"
        fi

        if (( visible )); then
            json=$(health_emit "$EVAL_TEXT" "$EVAL_TOOLTIP" "$EVAL_CLASS")
        else
            json=$(health_hidden)
        fi
        if [ "$json" != "$last_json" ]; then
            printf '%s\n' "$json"
            last_json=$json
        fi

        interval=$(health_interval_seconds "$state")
        sleep "$interval"
    done
}
