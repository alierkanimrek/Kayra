#!/usr/bin/env bash
#
# kayra-health-settings.sh - Kayra system health settings menu.
#
# Opens the system health front-end. Without arguments it lists the seven
# health modules. Selecting a module opens its submenu:
#
#   <module>                    visibility toggle
#   Critical notifications      per-module notification toggle
#   Detailed view               summary/detail toggle
#   Monitoring limits           admin only; opens the limits menu
#
# With --filter module:<id> the module submenu is opened directly for a Waybar
# click:
#
#   --filter module:cpu-load
#   --filter module:cpu-temp
#   --filter module:gpu-load
#   --filter module:gpu-temp
#   --filter module:mem
#   --filter module:disk
#   --filter module:net
#
# The limits menu keeps its own admin-only filters (proc, cpu-temp, gpu-temp,
# memory, disk, net, general, all). It is only reachable through the admin
# "Monitoring limits" row. The script never writes a threshold itself: every
# change is sent to the kayra-health-services job socket, which validates the
# value, writes /etc/kayra/kayra.conf and signals the sampler.
#
# Normal users can change their own visibility, notification and detail
# settings. They cannot open the limits menu; the service socket remains the
# authorization boundary. No direct file write and no pkexec are used.
#
# The menu labels and messages come from i18n_HEALTH_SETTINGS in the language
# file. Log messages are English.
#
# Usage: kayra-health-settings.sh [--filter module:<id>]
#
# Used commands: fuzzel, pkill, awk, jq (via health-client.sh), socat and
#                flock (via socat-link.sh), log (via klog.sh), notify_*
#                (via notify.sh), health_* (via health-client.sh)
#

set -uo pipefail
export LC_ALL=C.UTF-8

source /usr/local/lib/kayra/admin.sh

# Keep a missing language array harmless on a partial deployment.
declare -A i18n_HEALTH_SETTINGS=()

source /usr/local/lib/kayra/i18n.sh
declare -n MSG=i18n_HEALTH_SETTINGS

source /usr/local/lib/kayra/klog.sh
source /usr/local/lib/kayra/notify.sh
source /usr/local/lib/kayra/settings-conf.sh
source /usr/local/lib/kayra/health-client.sh

# Return a message from the active language array; the fallback is used when
# the key is missing from an older language file.
msg_text() {  # msg_text <key> [fallback]
    local value="${MSG[$1]-}"
    [ -n "$value" ] || value="${2:-}"
    printf '%s' "$value"
}

trim() {
    local value=${1:-}
    value="${value#"${value%%[![:space:]]*}"}"
    value="${value%"${value##*[![:space:]]}"}"
    printf '%s' "$value"
}

setting_get() {  # setting_get <key> <default>
    local key=$1 default=$2 value
    value=$(conf_get "$key" 2>/dev/null | head -n1)
    [ -n "$value" ] || value=$default
    printf '%s' "$value"
}

setting_set() {  # setting_set <key> <value>
    local key=$1 value=$2
    mkdir -p "$(dirname "$CONFIG_FILE")" 2>/dev/null || return 1
    [ -f "$CONFIG_FILE" ] || : >"$CONFIG_FILE" || return 1
    if grep -q "^${key}=" "$CONFIG_FILE"; then
        conf_set "$key" "$value" || return 1
    else
        printf '%s="%s"\n' "$key" "$value" >>"$CONFIG_FILE" || return 1
    fi
}

setting_toggle() {  # setting_toggle <key> <default> -> prints new value
    local key=$1 default=$2 current new_value
    current=$(setting_get "$key" "$default")
    if [ "$current" = "true" ]; then
        new_value=false
    else
        new_value=true
    fi
    setting_set "$key" "$new_value" || return 1
    printf '%s' "$new_value"
}

setting_is_true() {  # setting_is_true <key> <default>
    [ "$(setting_get "$1" "$2")" = "true" ]
}

module_label() {  # module_label <id>
    msg_text "${MODULE_LABEL_KEYS[$1]:-}" "$1"
}

module_visible() {  # module_visible <id>
    setting_is_true show_health_info false || return 1
    setting_is_true "${MODULE_SETTING_KEYS[$1]:-}" true
}

module_notify() {  # module_notify <id>
    local default=false
    [ "$1" = "disk" ] && default=true
    setting_is_true "${MODULE_NOTIFY_KEYS[$1]:-}" "$default"
}

module_detailed() {  # module_detailed <id>
    setting_is_true "${MODULE_DETAIL_KEYS[$1]:-}" false
}

toggle_icon() {  # toggle_icon <0|1>
    if [ "${1:-0}" -eq 1 ]; then
        printf '%s' "$ICON_TRUE"
    else
        printf '%s' "$ICON_FALSE"
    fi
}

# Stable display order, matching the schema used by the sampler and the
# service handler. The service remains the authority for the allowed keys.
declare -a KEY_ORDER=(
    health_interval_seconds
    health_relog_seconds
    health_disk_mounts
    health_proc_warn_percent
    health_proc_crit_percent
    health_mem_avail_warn_percent
    health_mem_avail_crit_percent
    health_temp_cpu_warn_c
    health_temp_cpu_crit_c
    health_temp_gpu_warn_c
    health_temp_gpu_crit_c
    health_disk_warn_percent
    health_disk_crit_percent
)

# The limit menu filter names are stable command-line ids used by the module
# submenu. The visible labels are not used for matching.
declare -A FILTER_KEYS=(
    [proc]="health_proc_warn_percent health_proc_crit_percent"
    [cpu-temp]="health_temp_cpu_warn_c health_temp_cpu_crit_c"
    [gpu-temp]="health_temp_gpu_warn_c health_temp_gpu_crit_c"
    [memory]="health_mem_avail_warn_percent health_mem_avail_crit_percent"
    [disk]="health_disk_warn_percent health_disk_crit_percent health_disk_mounts"
    [general]="health_interval_seconds health_relog_seconds"
    [all]="${KEY_ORDER[*]}"
)

# Module registry. The order is the main-menu order.
declare -a MODULE_IDS=(
    cpu-load
    cpu-temp
    gpu-load
    gpu-temp
    mem
    disk
    net
)

declare -A MODULE_LABEL_KEYS=(
    [cpu-load]=MODULE_CPU_LOAD
    [cpu-temp]=MODULE_CPU_TEMP
    [gpu-load]=MODULE_GPU_LOAD
    [gpu-temp]=MODULE_GPU_TEMP
    [mem]=MODULE_MEM
    [disk]=MODULE_DISK
    [net]=MODULE_NET
)

declare -A MODULE_SETTING_KEYS=(
    [cpu-load]=health_module_cpu_load
    [cpu-temp]=health_module_cpu_temp
    [gpu-load]=health_module_gpu_load
    [gpu-temp]=health_module_gpu_temp
    [mem]=health_module_mem
    [disk]=health_module_disk
    [net]=health_module_net
)

declare -A MODULE_NOTIFY_KEYS=(
    [cpu-load]=health_notify_cpu_load
    [cpu-temp]=health_notify_cpu_temp
    [gpu-load]=health_notify_gpu_load
    [gpu-temp]=health_notify_gpu_temp
    [mem]=health_notify_mem
    [disk]=health_notify_disk
    [net]=health_notify_net
)

declare -A MODULE_DETAIL_KEYS=(
    [cpu-load]=health_module_cpu_load_detailed
    [cpu-temp]=health_module_cpu_temp_detailed
    [gpu-load]=health_module_gpu_load_detailed
    [gpu-temp]=health_module_gpu_temp_detailed
    [mem]=health_module_mem_detailed
    [disk]=health_module_disk_detailed
    [net]=health_module_net_detailed
)

declare -A MODULE_LIMIT_FILTERS=(
    [cpu-load]=proc
    [cpu-temp]=cpu-temp
    [gpu-load]=proc
    [gpu-temp]=gpu-temp
    [mem]=memory
    [disk]=disk
    [net]=net
)

declare -A MODULE_ICONS=(
    [cpu-load]=$(printf '%b' '\U0000E9E4')
    [cpu-temp]=$(printf '%b' '\U000F15D')
    [gpu-load]=$(printf '%b' '\U0000E30C')
    [gpu-temp]=$(printf '%b' '\U0000E1FF')
    [mem]=$(printf '%b' '\U000F7A3')
    [disk]=$(printf '%b' '\U0000E1DB')
    [net]=$(printf '%b' '\U0000E9F4')
)

# State icons (Material Icons, same as kayra-settings-menu.sh)
ICON_TRUE=$(printf '%b' '\U0000E837')      # radio_button_checked
ICON_FALSE=$(printf '%b' '\U0000E836')     # radio_button_unchecked
ICON_LIMITS=$(printf '%b' '\U0000E429')    # tune

# Language keys for the variable labels and units.
declare -A LABEL_KEYS=(
    [health_interval_seconds]=LABEL_INTERVAL
    [health_relog_seconds]=LABEL_RELOG
    [health_disk_mounts]=LABEL_MOUNTS
    [health_proc_warn_percent]=LABEL_PROC_WARN
    [health_proc_crit_percent]=LABEL_PROC_CRIT
    [health_mem_avail_warn_percent]=LABEL_MEM_WARN
    [health_mem_avail_crit_percent]=LABEL_MEM_CRIT
    [health_temp_cpu_warn_c]=LABEL_TEMP_CPU_WARN
    [health_temp_cpu_crit_c]=LABEL_TEMP_CPU_CRIT
    [health_temp_gpu_warn_c]=LABEL_TEMP_GPU_WARN
    [health_temp_gpu_crit_c]=LABEL_TEMP_GPU_CRIT
    [health_disk_warn_percent]=LABEL_DISK_WARN
    [health_disk_crit_percent]=LABEL_DISK_CRIT
)

declare -A UNIT_KEYS=(
    [health_interval_seconds]=UNIT_SECONDS
    [health_relog_seconds]=UNIT_SECONDS
    [health_proc_warn_percent]=UNIT_PERCENT
    [health_proc_crit_percent]=UNIT_PERCENT
    [health_mem_avail_warn_percent]=UNIT_PERCENT
    [health_mem_avail_crit_percent]=UNIT_PERCENT
    [health_temp_cpu_warn_c]=UNIT_CELSIUS
    [health_temp_cpu_crit_c]=UNIT_CELSIUS
    [health_temp_gpu_warn_c]=UNIT_CELSIUS
    [health_temp_gpu_crit_c]=UNIT_CELSIUS
    [health_disk_warn_percent]=UNIT_PERCENT
    [health_disk_crit_percent]=UNIT_PERCENT
)

declare -A VALUES=()
declare -A DEFAULTS=()
declare -A RANGE_MIN=()
declare -A RANGE_MAX=()
declare -A IS_TEXT=()
LOAD_ERROR=""
PAIR_ERROR=""

key_label() {  # key_label <key>
    msg_text "${LABEL_KEYS[$1]:-}" "$1"
}

unit_text() {  # unit_text <key>
    msg_text "${UNIT_KEYS[$1]:-}" ""
}

format_value() {  # format_value <key> <value>
    local key=$1 value=${2:-}

    if [[ ${IS_TEXT[$key]:-0} -eq 1 ]]; then
        printf '%s' "$value"
        return 0
    fi

    if [[ $key == health_relog_seconds && $value == 0 ]]; then
        printf '%s' "$(msg_text VALUE_OFF 'off')"
        return 0
    fi

    i18n_template "$(msg_text FORMAT_VALUE '{VALUE}{UNIT}')" \
        VALUE="$value" UNIT="$(unit_text "$key")"
}

service_unavailable() {
    log ERROR "kayra-health-services is not reachable" >&2
    notify_error "$(msg_text NOTIFY_TITLE 'System Health')" \
        "$(msg_text MSG_SERVICE_UNAVAILABLE 'Health service is not running')"
}

report_load_error() {
    case "${LOAD_ERROR:-read}" in
        service) service_unavailable ;;
        *)
            log ERROR "health threshold document is not readable" >&2
            notify_error "$(msg_text NOTIFY_TITLE 'System Health')" \
                "$(msg_text MSG_READ_FAILED 'Could not read the health settings')"
            ;;
    esac
}

load_thresholds() {  # load_thresholds -> 0 ok, 1 error
    local key value min max

    LOAD_ERROR=""

    if ! health_thresholds; then
        LOAD_ERROR=service
        return 1
    fi

    if ! health_result_ok ||
        ! "$HEALTH_JQ" -e '.data.values | type == "object"' \
            <<<"$HEALTH_RES" >/dev/null 2>&1; then
        log ERROR "health thresholds request failed: code=$(health_result_code) msg=$(health_result_msg)" >&2
        LOAD_ERROR=read
        return 1
    fi

    VALUES=()
    DEFAULTS=()
    RANGE_MIN=()
    RANGE_MAX=()
    IS_TEXT=()
    IS_TEXT[health_disk_mounts]=1

    while IFS=$'\t' read -r key value; do
        [ -n "$key" ] || continue
        VALUES[$key]=$value
    done < <("$HEALTH_JQ" -r '
        .data.values | to_entries[]
        | [.key, (.value | tostring)] | @tsv
    ' <<<"$HEALTH_RES")

    while IFS=$'\t' read -r key value; do
        [ -n "$key" ] || continue
        DEFAULTS[$key]=$value
    done < <("$HEALTH_JQ" -r '
        .data.defaults | to_entries[]
        | [.key, (.value | tostring)] | @tsv
    ' <<<"$HEALTH_RES")

    while IFS=$'\t' read -r key min max; do
        [ -n "$key" ] || continue
        RANGE_MIN[$key]=$min
        RANGE_MAX[$key]=$max
    done < <("$HEALTH_JQ" -r '
        .data.ranges | to_entries[]
        | [.key, (.value.min | tostring), (.value.max | tostring)] | @tsv
    ' <<<"$HEALTH_RES")

    while IFS= read -r key; do
        [ -n "$key" ] || continue
        IS_TEXT[$key]=1
    done < <("$HEALTH_JQ" -r '.data.text_keys[]?' <<<"$HEALTH_RES")

    for key in "${KEY_ORDER[@]}"; do
        if [[ -z ${VALUES[$key]+x} || -z ${DEFAULTS[$key]+x} ]]; then
            log ERROR "health threshold document is missing key: $key" >&2
            LOAD_ERROR=read
            return 1
        fi
        if [[ ${IS_TEXT[$key]:-0} -eq 0 ]] &&
            { [[ -z ${RANGE_MIN[$key]+x} || -z ${RANGE_MAX[$key]+x} ]] ||
              [[ ! ${RANGE_MIN[$key]:-} =~ ^[0-9]+$ ||
                 ! ${RANGE_MAX[$key]:-} =~ ^[0-9]+$ ]]; }; then
            log ERROR "health threshold document has an invalid range: $key" >&2
            LOAD_ERROR=read
            return 1
        fi
    done

    return 0
}

pair_partner() {  # pair_partner <key> -> partner key or empty
    local key=$1

    case $key in
        health_*_warn_percent) printf '%s' "${key/warn/crit}" ;;
        health_*_warn_c) printf '%s' "${key/warn/crit}" ;;
        health_*_crit_percent) printf '%s' "${key/crit/warn}" ;;
        health_*_crit_c) printf '%s' "${key/crit/warn}" ;;
        *) printf '' ;;
    esac
}

pair_direction() {  # pair_direction <key> -> higher|lower
    case $1 in
        health_mem_avail_warn_percent|health_mem_avail_crit_percent)
            printf 'lower'
            ;;
        *)
            printf 'higher'
            ;;
    esac
}

pair_check() {  # pair_check <key> <new-value> -> 0 ok, 1 inconsistent
    local key=$1 value=$2 partner partner_value direction

    PAIR_ERROR=""
    partner=$(pair_partner "$key")
    [ -n "$partner" ] || return 0
    partner_value=${VALUES[$partner]:-}
    [[ $partner_value =~ ^[0-9]+$ ]] || return 0
    direction=$(pair_direction "$key")

    if [[ $key == *warn* ]]; then
        if [[ $direction == lower ]]; then
            (( value >= partner_value )) && return 0
            PAIR_ERROR=MSG_PAIR_LOWER_WARN
        else
            (( value <= partner_value )) && return 0
            PAIR_ERROR=MSG_PAIR_HIGHER_WARN
        fi
    else
        if [[ $direction == lower ]]; then
            (( value <= partner_value )) && return 0
            PAIR_ERROR=MSG_PAIR_LOWER_CRIT
        else
            (( value >= partner_value )) && return 0
            PAIR_ERROR=MSG_PAIR_HIGHER_CRIT
        fi
    fi

    return 1
}

show_short_menu() {  # show_short_menu <line...> -> prints selection
    local -a lines=("$@")
    local width selection

    (( ${#lines[@]} > 0 )) || return 1

    width=$(printf '%s\n' "${lines[@]}" |
        awk '{ n = length($0); if (n > m) m = n } END { print m+0 }')
    (( width < 20 )) && width=20
    (( width += 4 ))

    pkill -x fuzzel 2>/dev/null || true
    selection=$(printf '%s\n' "${lines[@]}" | fuzzel --dmenu \
        --anchor=top-right --log-no-syslog --minimal-lines \
        --lines="${#lines[@]}" --hide-prompt --width="$width")

    [ -n "$selection" ] || return 1
    printf '%s\n' "$selection"
}

show_long_menu() {  # show_long_menu <prompt> <line...> -> prints selection
    local prompt=$1
    shift
    local -a lines=("$@")
    local width selection prompt_width

    (( ${#lines[@]} > 0 )) || return 1

    width=$(printf '%s\n' "${lines[@]}" |
        awk '{ n = length($0); if (n > m) m = n } END { print m+0 }')
    prompt_width=${#prompt}
    (( prompt_width > width )) && width=$prompt_width
    (( width < 20 )) && width=20
    (( width += 4 ))

    pkill -x fuzzel 2>/dev/null || true
    selection=$(printf '%s\n' "${lines[@]}" | fuzzel --dmenu \
        --anchor=top-right --log-no-syslog --prompt="$prompt" --width="$width")

    [ -n "$selection" ] || return 1
    printf '%s\n' "$selection"
}

line_index() {  # line_index <needle> <line...> -> prints zero based index
    local needle=$1
    shift
    local -a lines=("$@")
    local i

    for i in "${!lines[@]}"; do
        if [[ ${lines[$i]} == "$needle" ]]; then
            printf '%s\n' "$i"
            return 0
        fi
    done
    return 1
}

input_width() {  # input_width <prompt> <current>
    local prompt=$1 current=$2 width

    width=$(printf '%s\n' "$prompt" "$current" |
        awk '{ n = length($0) + 6; if (n > m) m = n } END { if (m < 40) m = 40; print m }')
    (( width > 100 )) && width=100
    printf '%s' "$width"
}

ask_number() {  # ask_number <key> <label> <current> <min> <max> <default>
    local key=$1 label=$2 current=$3 min=$4 max=$5 default=$6
    local unit prompt answer rc error=""

    unit=$(unit_text "$key")

    while :; do
        prompt=$(i18n_template \
            "$(msg_text PROMPT_NUMBER '{LABEL} ({MIN}-{MAX}{UNIT}, default {DEFAULT}): ')" \
            LABEL="$label" MIN="$min" MAX="$max" UNIT="$unit" DEFAULT="$default")
        [ -n "$error" ] && prompt="$error $prompt"

        # prompt-only has no stdin entries, so Fuzzel returns the edited input
        # string instead of matching the old value as a list entry.
        pkill -x fuzzel 2>/dev/null || true
        answer=$(fuzzel --dmenu \
            --anchor=top-right --log-no-syslog --prompt-only="$prompt" \
            --search="$current" \
            --width="$(input_width "$prompt" "$current")")
        rc=$?

        (( rc != 0 )) && return 1

        answer=$(trim "$answer")
        if [[ $answer =~ ^(0|[1-9][0-9]*)$ ]] &&
            (( answer >= min && answer <= max )); then
            printf '%s\n' "$answer"
            return 0
        fi

        error=$(i18n_template \
            "$(msg_text MSG_RANGE 'Value must be {MIN}-{MAX}.')" \
            MIN="$min" MAX="$max")
        current=$answer
    done
}

ask_mounts() {  # ask_mounts <current> <default> -> prints the mount list
    local current=$1 default=$2
    local prompt answer rc error=""

    while :; do
        prompt=$(i18n_template \
            "$(msg_text PROMPT_MOUNTS 'Mount points, space separated absolute paths (default: {DEFAULT}): ')" \
            DEFAULT="$default")
        [ -n "$error" ] && prompt="$error $prompt"

        # prompt-only has no stdin entries, so Fuzzel returns the edited input
        # string instead of matching the old value as a list entry.
        pkill -x fuzzel 2>/dev/null || true
        answer=$(fuzzel --dmenu \
            --anchor=top-right --log-no-syslog --prompt-only="$prompt" \
            --search="$current" \
            --width="$(input_width "$prompt" "$current")")
        rc=$?

        (( rc != 0 )) && return 1

        answer=$(trim "$answer")
        if [[ $answer =~ ^/[^[:space:]]*( /[^[:space:]]*)*$ ]]; then
            printf '%s\n' "$answer"
            return 0
        fi

        error=$(msg_text MSG_INVALID_MOUNTS 'Use absolute paths separated by spaces.')
        current=$answer
    done
}

apply_change() {  # apply_change <key> <value> <label> -> 0 saved, 1 failed
    local key=$1 value=$2 label=$3 data formatted code

    if [[ ${IS_TEXT[$key]:-0} -eq 1 ]]; then
        data=$("$HEALTH_JQ" -cn --arg k "$key" --arg v "$value" \
            '{($k): $v}') || return 1
    else
        data=$("$HEALTH_JQ" -cn --arg k "$key" --argjson v "$value" \
            '{($k): $v}') || return 1
    fi

    if ! health_set_thresholds "$data"; then
        log ERROR "kayra-health-services is not reachable while saving $key" >&2
        service_unavailable
        return 1
    fi

    if health_result_ok; then
        formatted=$(format_value "$key" "$value")
        log INFO "Health threshold updated: $key=$value" >&2
        notify_ok "$(msg_text NOTIFY_TITLE 'System Health')" \
            "$(i18n_template "$(msg_text MSG_SAVED '{LABEL}: {VALUE}')" \
                LABEL="$label" VALUE="$formatted")"
        return 0
    fi

    code=$(health_result_code)
    log ERROR "health set-thresholds failed: key=$key code=${code:-?} msg=$(health_result_msg)" >&2

    case $code in
        2)
            notify_error "$(msg_text NOTIFY_TITLE 'System Health')" \
                "$(msg_text MSG_INVALID_VALUE 'The health service rejected the value')"
            ;;
        *)
            notify_error "$(msg_text NOTIFY_TITLE 'System Health')" \
                "$(msg_text MSG_SAVE_FAILED 'Could not save the health setting')"
            ;;
    esac

    return 1
}

limits_menu() {  # limits_menu <filter> -> 0 cancelled/closed, 1 error
    local filter=${1:-all}
    local -a keys=() lines=()
    local selection index key label current value

    read -r -a keys <<<"${FILTER_KEYS[$filter]:-}"
    if (( ${#keys[@]} == 0 )); then
        log ERROR "health filter has no keys: $filter" >&2
        notify_error "$(msg_text NOTIFY_TITLE 'System Health')" \
            "$(i18n_template "$(msg_text MSG_UNKNOWN_FILTER 'Unknown health filter: {FILTER}')" \
                FILTER="$filter")"
        return 1
    fi

    if ! load_thresholds; then
        report_load_error
        return 1
    fi

    while :; do
        lines=()
        for key in "${keys[@]}"; do
            label=$(key_label "$key")
            lines+=("$label: $(format_value "$key" "${VALUES[$key]}")")
        done

        if (( ${#lines[@]} <= 5 )); then
            selection=$(show_short_menu "${lines[@]}") || return 0
        else
            selection=$(show_long_menu \
                "$(msg_text PROMPT_LIMIT 'Limit: ')" "${lines[@]}") || return 0
        fi

        [ -n "$selection" ] || continue

        index=$(line_index "$selection" "${lines[@]}") || continue
        key=${keys[$index]}
        label=$(key_label "$key")
        current=${VALUES[$key]}

        if [[ ${IS_TEXT[$key]:-0} -eq 1 ]]; then
            value=$(ask_mounts "$current" "${DEFAULTS[$key]}") || continue
        else
            value=$(ask_number "$key" "$label" "$current" \
                "${RANGE_MIN[$key]}" "${RANGE_MAX[$key]}" \
                "${DEFAULTS[$key]}") || continue
        fi

        [ -n "$value" ] || continue

        if ! pair_check "$key" "$value"; then
            notify_error "$(msg_text NOTIFY_TITLE 'System Health')" \
                "$(msg_text "${PAIR_ERROR:-MSG_INVALID_VALUE}" \
                    'The value is inconsistent with its paired threshold')"
            continue
        fi

        if apply_change "$key" "$value" "$label"; then
            if ! load_thresholds; then
                if [[ ${LOAD_ERROR:-} == service ]]; then
                    service_unavailable
                else
                    notify_warn "$(msg_text NOTIFY_TITLE 'System Health')" \
                        "$(msg_text MSG_RELOAD_FAILED 'The setting was saved, but the current values could not be reloaded')"
                fi
                return 1
            fi
        fi
    done
}

net_menu() {  # net_menu -> only admin reaches this
    local -a lines=()
    local selection
    local interval

    interval=$(msg_text MSG_NET_HOLD 'Alert hold: {SECONDS} s')
    interval=$(i18n_template "$interval" SECONDS=30)

    lines+=("$(msg_text MSG_NET_DROP_CRITICAL 'Drop increase: critical')")
    lines+=("$(msg_text MSG_NET_ERROR_CRITICAL 'Error increase: critical')")
    lines+=("$interval")
    lines+=("$(msg_text MSG_NET_SAMPLING 'Sampling interval')")

    while :; do
        selection=$(show_short_menu "${lines[@]}") || return 0
        case $selection in
            "$(msg_text MSG_NET_SAMPLING 'Sampling interval')")
                limits_menu general || return 1
                ;;
            *) ;;
        esac
    done
}

module_menu() {  # module_menu <id>
    local id=${1:-}
    local -a lines=()
    local selection index
    local label

    [[ -n ${MODULE_SETTING_KEYS[$id]+x} ]] || {
        log ERROR "unknown health module: $id" >&2
        notify_error "$(msg_text NOTIFY_TITLE 'System Health')" \
            "$(i18n_template "$(msg_text MSG_UNKNOWN_MODULE 'Unknown health module: {MODULE}')" \
                MODULE="$id")"
        return 1
    }

    label=$(module_label "$id")

    while :; do
        lines=()
        if module_visible "$id"; then
            lines+=("$(toggle_icon 1) $label")
        else
            lines+=("$(toggle_icon 0) $label")
        fi
        if module_notify "$id"; then
            lines+=("$(toggle_icon 1) $(msg_text ITEM_NOTIFICATIONS 'Critical notifications')")
        else
            lines+=("$(toggle_icon 0) $(msg_text ITEM_NOTIFICATIONS 'Critical notifications')")
        fi
        if module_detailed "$id"; then
            lines+=("$(toggle_icon 1) $(msg_text ITEM_DETAILED 'Detailed view')")
        else
            lines+=("$(toggle_icon 0) $(msg_text ITEM_DETAILED 'Detailed view')")
        fi
        if is_kayra_admin; then
            lines+=("$ICON_LIMITS $(msg_text ITEM_LIMITS 'Monitoring limits')")
        fi

        selection=$(show_short_menu "${lines[@]}") || return 0
        index=$(line_index "$selection" "${lines[@]}") || continue

        case $index in
            0)
                setting_toggle "${MODULE_SETTING_KEYS[$id]}" true >/dev/null ||
                    log ERROR "could not save visibility for $id" >&2
                ;;
            1)
                local default=false
                [ "$id" = "disk" ] && default=true
                setting_toggle "${MODULE_NOTIFY_KEYS[$id]}" "$default" >/dev/null ||
                    log ERROR "could not save notifications for $id" >&2
                ;;
            2)
                setting_toggle "${MODULE_DETAIL_KEYS[$id]}" false >/dev/null ||
                    log ERROR "could not save detail view for $id" >&2
                ;;
            3)
                if ! is_kayra_admin; then
                    notify_info "$(msg_text NOTIFY_TITLE 'System Health')" \
                        "$(msg_text MSG_ADMIN_ONLY 'This setting is managed by the system administrator')"
                    continue
                fi
                if [ "$id" = "net" ]; then
                    net_menu || return 1
                else
                    limits_menu "${MODULE_LIMIT_FILTERS[$id]}" || return 1
                fi
                ;;
            *) ;;
        esac
    done
}

main_menu() {  # main_menu -> 0 closed, 1 error
    local -a lines=()
    local selection index id

    for id in "${MODULE_IDS[@]}"; do
        lines+=("${MODULE_ICONS[$id]} $(module_label "$id")")
    done

    while :; do
        selection=$(show_short_menu "${lines[@]}") || return 0
        index=$(line_index "$selection" "${lines[@]}") || continue
        id=${MODULE_IDS[$index]}
        module_menu "$id" || return 1
    done
}

# ------------------------------------------------------------------
# Arguments
# ------------------------------------------------------------------
FILTER=""
MODULE_FILTER=""

while (( $# > 0 )); do
    case $1 in
        --filter)
            if (( $# < 2 )); then
                log ERROR "missing value for --filter" >&2
                notify_error "$(msg_text NOTIFY_TITLE 'System Health')" \
                    "$(msg_text MSG_USAGE 'Usage: kayra-health-settings.sh [--filter module:<id>]')"
                exit 2
            fi
            case $2 in
                module:*) MODULE_FILTER=${2#module:} ;;
                *) FILTER=$2 ;;
            esac
            shift 2
            ;;
        --filter=*)
            value=${1#*=}
            case $value in
                module:*) MODULE_FILTER=${value#module:} ;;
                *) FILTER=$value ;;
            esac
            shift
            ;;
        -h|--help)
            printf '%s\n' "$(msg_text MSG_USAGE 'Usage: kayra-health-settings.sh [--filter module:<id>]')"
            exit 0
            ;;
        *)
            log ERROR "unknown argument: $1" >&2
            notify_error "$(msg_text NOTIFY_TITLE 'System Health')" \
                "$(msg_text MSG_USAGE 'Usage: kayra-health-settings.sh [--filter module:<id>]')"
            exit 2
            ;;
    esac
done

if [ -n "$MODULE_FILTER" ]; then
    if [[ -z ${MODULE_SETTING_KEYS[$MODULE_FILTER]+x} ]]; then
        log ERROR "unknown health module: $MODULE_FILTER" >&2
        notify_error "$(msg_text NOTIFY_TITLE 'System Health')" \
            "$(i18n_template "$(msg_text MSG_UNKNOWN_MODULE 'Unknown health module: {MODULE}')" \
                MODULE="$MODULE_FILTER")"
        exit 2
    fi
    module_menu "$MODULE_FILTER" || exit 1
    exit 0
fi

if [ -n "$FILTER" ]; then
    if [ "$FILTER" = "net" ]; then
        if ! is_kayra_admin; then
            notify_info "$(msg_text NOTIFY_TITLE 'System Health')" \
                "$(msg_text MSG_ADMIN_ONLY 'This setting is managed by the system administrator')"
            exit 0
        fi
        net_menu || exit 1
        exit 0
    fi

    if [[ -z ${FILTER_KEYS[$FILTER]+x} ]]; then
        log ERROR "unknown health filter: $FILTER" >&2
        notify_error "$(msg_text NOTIFY_TITLE 'System Health')" \
            "$(i18n_template "$(msg_text MSG_UNKNOWN_FILTER 'Unknown health filter: {FILTER}')" \
                FILTER="$FILTER")"
        exit 2
    fi

    if ! is_kayra_admin; then
        notify_info "$(msg_text NOTIFY_TITLE 'System Health')" \
            "$(msg_text MSG_ADMIN_ONLY 'This setting is managed by the system administrator')"
        exit 0
    fi

    limits_menu "$FILTER" || exit 1
    exit 0
fi

main_menu || exit 1
exit 0
