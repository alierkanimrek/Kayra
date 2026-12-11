#!/bin/bash
#
# schema.sh - health threshold schema shared by the Kayra health service.
#
# Source this file; do not execute it.
#
# The sampler and the job handler both source this file, so the
# set-thresholds command can never accept a key that the sampler does not
# understand. The keys are prefixed with "health_" and are stored in
# /etc/default/kayra.conf (shipped defaults) and /etc/kayra/kayra.conf
# (administrator override, written through system_conf_set_many).
#
# Keys and ranges:
#   health_interval_seconds        1..60     sample interval
#   health_relog_seconds           0..86400  repeat an active alert (0 = off)
#   health_disk_mounts             text      space separated absolute paths
#   health_proc_warn_percent       1..100    processor utilization (CPU/GPU)
#   health_proc_crit_percent       1..100
#   health_mem_avail_warn_percent  1..99
#   health_mem_avail_crit_percent  1..99
#   health_temp_cpu_warn_c         1..150
#   health_temp_cpu_crit_c         1..150
#   health_temp_gpu_warn_c         1..150
#   health_temp_gpu_crit_c         1..150
#   health_disk_warn_percent       1..100
#   health_disk_crit_percent       1..100
#   health_net_err_delta           1..1000000  error counter increase
#   health_net_drop_delta          1..1000000  drop counter increase
#   health_net_hold_seconds        0..3600     keep net critical after event
#   health_net_cooldown_seconds    0..86400    minimum seconds between net notifications
#
# The processor thresholds are shared by the CPU usage sample and the GPU busy
# percentage. The memory threshold uses the available-memory percentage, so a
# lower value is worse. Every other numeric threshold treats a higher value as
# worse. The net_* keys are event limits, not sampled thresholds: a counter
# increase of at least the delta triggers the net event, the hold keeps the
# module critical, and the cooldown limits notifications.
#
# GLOBALS
#   HS_KEYS        ordered numeric/interval key list
#   HS_TEXT_KEYS   text valued keys
#   HS_PAIRS       warn keys; the crit key is derived by replacing "warn"
#                  with "crit"
#   HS_DEFAULT     shipped default value per key
#   HS_MIN/HS_MAX  allowed integer range per numeric key
#   HS_DIR         "higher" or "lower" per paired warn key
#   HS_CFG         effective values, filled by hs_load_config
#   HS_INVALID     keys that fell back to their default during the last load
#
# Used commands: none (pure bash)

HS_KEYS=(
    health_interval_seconds
    health_relog_seconds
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
    health_net_err_delta
    health_net_drop_delta
    health_net_hold_seconds
    health_net_cooldown_seconds
)

HS_TEXT_KEYS=(health_disk_mounts)

HS_PAIRS=(
    health_proc_warn_percent
    health_mem_avail_warn_percent
    health_temp_cpu_warn_c
    health_temp_gpu_warn_c
    health_disk_warn_percent
)

declare -A HS_DEFAULT=(
    [health_interval_seconds]=5
    [health_relog_seconds]=0
    [health_disk_mounts]="/ /home /var /boot"
    [health_proc_warn_percent]=85
    [health_proc_crit_percent]=95
    [health_mem_avail_warn_percent]=15
    [health_mem_avail_crit_percent]=7
    [health_temp_cpu_warn_c]=85
    [health_temp_cpu_crit_c]=90
    [health_temp_gpu_warn_c]=95
    [health_temp_gpu_crit_c]=100
    [health_disk_warn_percent]=80
    [health_disk_crit_percent]=90
    [health_net_err_delta]=1
    [health_net_drop_delta]=1
    [health_net_hold_seconds]=30
    [health_net_cooldown_seconds]=300
)

declare -A HS_MIN=(
    [health_interval_seconds]=1
    [health_relog_seconds]=0
    [health_proc_warn_percent]=1
    [health_proc_crit_percent]=1
    [health_mem_avail_warn_percent]=1
    [health_mem_avail_crit_percent]=1
    [health_temp_cpu_warn_c]=1
    [health_temp_cpu_crit_c]=1
    [health_temp_gpu_warn_c]=1
    [health_temp_gpu_crit_c]=1
    [health_disk_warn_percent]=1
    [health_disk_crit_percent]=1
    [health_net_err_delta]=1
    [health_net_drop_delta]=1
    [health_net_hold_seconds]=0
    [health_net_cooldown_seconds]=0
)

declare -A HS_MAX=(
    [health_interval_seconds]=60
    [health_relog_seconds]=86400
    [health_proc_warn_percent]=100
    [health_proc_crit_percent]=100
    [health_mem_avail_warn_percent]=99
    [health_mem_avail_crit_percent]=99
    [health_temp_cpu_warn_c]=150
    [health_temp_cpu_crit_c]=150
    [health_temp_gpu_warn_c]=150
    [health_temp_gpu_crit_c]=150
    [health_disk_warn_percent]=100
    [health_disk_crit_percent]=100
    [health_net_err_delta]=1000000
    [health_net_drop_delta]=1000000
    [health_net_hold_seconds]=3600
    [health_net_cooldown_seconds]=86400
)

declare -A HS_DIR=(
    [health_proc_warn_percent]=higher
    [health_mem_avail_warn_percent]=lower
    [health_temp_cpu_warn_c]=higher
    [health_temp_gpu_warn_c]=higher
    [health_disk_warn_percent]=higher
)

declare -A HS_CFG=()
HS_INVALID=()

# hs_known_key <key>
hs_known_key() {
    local key=${1:-}
    [[ -n ${HS_DEFAULT[$key]+x} || $key == health_disk_mounts ]]
}

# hs_valid_value <key> <value>
# Returns 0 when the value is a valid integer in range, or a valid mount list
# for health_disk_mounts.
hs_valid_value() {
    local key=${1:-} value=${2:-}

    if [[ $key == health_disk_mounts ]]; then
        [[ $value =~ ^/[^[:space:]]*( /[^[:space:]]*)*$ ]]
        return
    fi
    [[ -n ${HS_DEFAULT[$key]+x} ]] || return 1
    [[ $value =~ ^(0|[1-9][0-9]*)$ ]] || return 1
    (( value >= HS_MIN[$key] && value <= HS_MAX[$key] ))
}

# hs_pair_ok <warn> <crit> <higher|lower>
hs_pair_ok() {
    local warn=${1:-0} crit=${2:-0} dir=${3:-higher}

    if [[ $dir == lower ]]; then
        (( crit <= warn ))
    else
        (( crit >= warn ))
    fi
}

# hs_fix_pairs
# Restores both members of a pair to their defaults when the pair is
# inconsistent, and records the keys in HS_INVALID.
hs_fix_pairs() {
    local warn crit

    for warn in "${HS_PAIRS[@]}"; do
        crit=${warn/warn/crit}
        hs_pair_ok "${HS_CFG[$warn]}" "${HS_CFG[$crit]}" "${HS_DIR[$warn]}" &&
            continue
        HS_CFG[$warn]=${HS_DEFAULT[$warn]}
        HS_CFG[$crit]=${HS_DEFAULT[$crit]}
        HS_INVALID+=("$warn" "$crit")
    done
}

# hs_load_config <defaults-file> <override-file>
# Fills HS_CFG with the effective values. The override file wins per key.
# Invalid or out of range values keep the shipped default and are listed in
# HS_INVALID. The files are data, not shell scripts; nothing is evaluated.
hs_load_config() {
    local defaults=${1:-} override=${2:-} file line key value

    HS_CFG=()
    HS_INVALID=()

    for key in "${HS_KEYS[@]}"; do
        HS_CFG[$key]=${HS_DEFAULT[$key]}
    done
    HS_CFG[health_disk_mounts]=${HS_DEFAULT[health_disk_mounts]}

    for file in "$defaults" "$override"; do
        [[ -r $file ]] || continue
        while IFS= read -r line || [[ -n $line ]]; do
            [[ $line =~ ^[[:space:]]*# ]] && continue
            [[ $line =~ ^([A-Za-z_][A-Za-z0-9_]*)=(.*)$ ]] || continue
            key=${BASH_REMATCH[1]}
            value=${BASH_REMATCH[2]}
            [[ $value == \"*\" ]] && value=${value:1:${#value}-2}
            hs_known_key "$key" || continue
            if hs_valid_value "$key" "$value"; then
                HS_CFG[$key]=$value
            else
                HS_INVALID+=("$key")
            fi
        done <"$file"
    done

    hs_fix_pairs
}
