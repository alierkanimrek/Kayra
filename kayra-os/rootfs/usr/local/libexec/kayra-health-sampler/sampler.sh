#!/bin/bash
#
# sampler.sh - Kayra system health sampler (kayra-health-sampler).
#
# Runs as root under the kayra-health-sampler runit service. It samples CPU,
# memory/swap, temperatures, network, GPU and disk usage at a fixed interval,
# evaluates the configured thresholds and publishes one JSON document to
# /run/kayra-health/state.json on every tick. The file is replaced with an
# atomic rename, so readers never see a partial document and can use its
# timestamp to detect a stalled sampler.
#
# The sampler takes no lock and writes no other runtime file: runit guarantees
# a single instance. Threshold transitions are logged to syslog (socklog) once
# per transition; no history is kept.
#
# Configuration comes from /etc/default/kayra.conf and the administrator
# override /etc/kayra/kayra.conf. It is reloaded on SIGHUP (sent by
# kayra-health-services after a threshold change) and every 12 ticks.
#
# The sampling loop avoids forks: /proc and /sys are read with bash builtins.
# Only jq (one per tick), sleep (one per tick), df and nvidia-smi (on their
# own slower cadence) are executed. There is no awk, sed, grep, ps or du in
# the loop.
#
# Usage: sampler.sh              (started by the runit service)
#
# Environment (testing only):
#   KAYRA_HEALTH_RUN_DIR        runtime directory (default: /run/kayra-health)
#   KAYRA_HEALTH_DEFAULTS_FILE  shipped defaults file
#   KAYRA_HEALTH_OVERRIDE_FILE  administrator override file
#   KAYRA_HEALTH_PROC_ROOT      /proc replacement
#   KAYRA_HEALTH_SYS_ROOT       /sys replacement
#   KAYRA_HEALTH_LOGGER         logger replacement (default: logger)
#   KAYRA_HEALTH_ONCE           run one tick and exit
#
# Used libraries: schema.sh (same directory).
# Used commands: jq, df, timeout, sleep, logger, mv
#

set -uo pipefail
export LC_ALL=C.UTF-8
export TZ=UTC0

PATH=/usr/bin:/usr/sbin:/bin:/sbin
export PATH
umask 027

SELF_DIR=$(dirname -- "$0")
# shellcheck source=/dev/null
. "$SELF_DIR/schema.sh"

TAG=kayra-health-sampler
LOGGER=${KAYRA_HEALTH_LOGGER:-logger}
RUN_DIR=${KAYRA_HEALTH_RUN_DIR:-/run/kayra-health}
STATE_FILE=$RUN_DIR/state.json
TMP_FILE=$RUN_DIR/.state.json.tmp
PROC_ROOT=${KAYRA_HEALTH_PROC_ROOT:-/proc}
SYS_ROOT=${KAYRA_HEALTH_SYS_ROOT:-/sys}
DEFAULTS_FILE=${KAYRA_HEALTH_DEFAULTS_FILE:-/etc/default/kayra.conf}
OVERRIDE_FILE=${KAYRA_HEALTH_OVERRIDE_FILE:-/etc/kayra/kayra.conf}
ONCE=${KAYRA_HEALTH_ONCE:-0}

log_svc() {  # log_svc <debug|info|notice|warn|err> <message>
    "$LOGGER" -t "$TAG" -p "user.$1" -- "$2" 2>/dev/null || true
}

# now_cs sets NOW_CS to /proc/uptime in centiseconds. No subshell, so the
# scheduling and delta arithmetic stay fork free.
now_cs() {
    local up=0
    read -r up _ <"$PROC_ROOT/uptime" 2>/dev/null || up=0
    up=${up//./}
    [[ $up =~ ^[0-9]+$ ]] || up=0
    NOW_CS=$up
}

# ------------------------------------------------------------------
# Sampled values. Every optional value is a JSON literal: an integer or the
# four characters "null". They are passed to jq with --argjson.
# ------------------------------------------------------------------
CPU_USAGE=null
LOAD1=null LOAD5=null LOAD15=null
CORES=null FREQ=null
MEM_TOTAL=null MEM_AVAIL=null MEM_PCT=null SWAP_PCT=null
TEMP_CPU=null TEMP_GPU=null TEMP_DISK=null TEMP_MAX=null
GPU_VENDOR=null GPU_BUSY=null GPU_VRAM_USED=null GPU_VRAM_TOTAL=null
NET_RX=null NET_TX=null NET_ERR=0 NET_DROP=0
DISK_WORST=null
MOUNTS_RAW=""

PREV_CPU_ACTIVE=""
PREV_CPU_TOTAL=""
PREV_RX=""
PREV_TX=""
PREV_CS=""

declare -A LAST_PCT=()
declare -A LAST_FREE=()
declare -A DISK_PCT=()
DISK_ORDER=()

GPU_SRC=none
NVSMI=""
GPU_TEMP_NVIDIA=null

INTERVAL=5
RELOG=0
DF_PERIOD=12
NV_PERIOD=3
RELOAD=0
MISSED=0
OVERRUN_NOTIFIED=0

# Threshold alert state, kept in memory across ticks.
declare -A AL_LVL=()
declare -A AL_SINCE=()
declare -A AL_LASTLOG=()
declare -A AL_VALUE=()
declare -A AL_THRESHOLD=()
declare -A AL_ID=()
declare -A AL_MOUNT=()
declare -A AL_SEEN=()
AL_KEYS=()
HEALTH_LEVEL=ok
HEALTH_COUNT=0
HEALTH_SINCE=0
ALERTS_RAW=""

load_config() {
    hs_load_config "$DEFAULTS_FILE" "$OVERRIDE_FILE"
    if (( ${#HS_INVALID[@]} > 0 )); then
        log_svc warn "invalid health setting(s) ignored: ${HS_INVALID[*]}"
    fi

    INTERVAL=${HS_CFG[health_interval_seconds]}
    RELOG=${HS_CFG[health_relog_seconds]}
    DF_PERIOD=$(( 60 / INTERVAL ))
    (( DF_PERIOD < 1 )) && DF_PERIOD=1
    NV_PERIOD=$(( 15 / INTERVAL ))
    (( NV_PERIOD < 1 )) && NV_PERIOD=1

    OVERRUN_BUDGET=$(( INTERVAL * 100 ))
    (( OVERRUN_BUDGET < 25 )) && OVERRUN_BUDGET=25
}

detect_gpu() {
    local file

    for file in "$SYS_ROOT"/class/drm/card*/device/gpu_busy_percent; do
        if [[ -r $file ]]; then
            GPU_SRC=amdgpu
            GPU_VENDOR='"amdgpu"'
            return
        fi
    done

    if command -v nvidia-smi >/dev/null 2>&1; then
        GPU_SRC=nvidia
        GPU_VENDOR='"nvidia"'
        NVSMI=$(command -v nvidia-smi)
    fi
}

collect_cpu() {
    local _ u n s i w irq sirq steal
    local total active delta_active delta_total
    local l1 l5 l15

    if read -r _ u n s i w irq sirq steal _ <"$PROC_ROOT/stat" 2>/dev/null &&
        [[ $u =~ ^[0-9]+$ ]]; then
        active=$((u + n + s + irq + sirq + steal))
        total=$((active + i + w))
        if [[ -n $PREV_CPU_ACTIVE ]]; then
            delta_active=$((active - PREV_CPU_ACTIVE))
            delta_total=$((total - PREV_CPU_TOTAL))
            if (( delta_total > 0 && delta_active >= 0 )); then
                CPU_USAGE=$(( delta_active * 100 / delta_total ))
            else
                CPU_USAGE=null
            fi
        else
            CPU_USAGE=null
        fi
        PREV_CPU_ACTIVE=$active
        PREV_CPU_TOTAL=$total
    else
        CPU_USAGE=null
    fi

    if read -r l1 l5 l15 _ <"$PROC_ROOT/loadavg" 2>/dev/null; then
        [[ $l1 =~ ^[0-9]+(\.[0-9]+)?$ ]] && LOAD1=$l1 || LOAD1=null
        [[ $l5 =~ ^[0-9]+(\.[0-9]+)?$ ]] && LOAD5=$l5 || LOAD5=null
        [[ $l15 =~ ^[0-9]+(\.[0-9]+)?$ ]] && LOAD15=$l15 || LOAD15=null
    else
        LOAD1=null LOAD5=null LOAD15=null
    fi
}

collect_cpu_count() {
    local spec part low high count=0
    local -a parts

    CORES=null
    read -r spec <"$SYS_ROOT/devices/system/cpu/online" 2>/dev/null || return
    IFS=',' read -r -a parts <<<"$spec"
    for part in "${parts[@]}"; do
        if [[ $part == *-* ]]; then
            low=${part%-*}
            high=${part#*-}
            [[ $low =~ ^[0-9]+$ && $high =~ ^[0-9]+$ ]] || continue
            count=$((count + high - low + 1))
        elif [[ $part =~ ^[0-9]+$ ]]; then
            count=$((count + 1))
        fi
    done
    (( count > 0 )) && CORES=$count
}

collect_freq() {
    local file value sum=0 count=0

    FREQ=null
    for file in "$SYS_ROOT"/devices/system/cpu/cpu*/cpufreq/scaling_cur_freq; do
        [[ -r $file ]] || continue
        read -r value <"$file" 2>/dev/null || continue
        [[ $value =~ ^[0-9]+$ ]] || continue
        sum=$((sum + value))
        count=$((count + 1))
    done
    (( count > 0 )) && FREQ=$(( sum / count / 1000 ))
}

collect_mem() {
    local -a lines
    local line key value total=0 avail=0 swap_total=0 swap_free=0 found=0

    if mapfile -t lines <"$PROC_ROOT/meminfo" 2>/dev/null; then :; else
        MEM_TOTAL=null MEM_AVAIL=null MEM_PCT=null SWAP_PCT=null
        return
    fi

    for line in "${lines[@]}"; do
        key=${line%%:*}
        value=${line#*:}
        # Strip the leading run of spaces, then keep the number.
        value=${value#"${value%%[![:space:]]*}"}
        value=${value%%[[:space:]]*}
        [[ $value =~ ^[0-9]+$ ]] || continue
        case $key in
            MemTotal) total=$value found=1 ;;
            MemAvailable) avail=$value ;;
            SwapTotal) swap_total=$value ;;
            SwapFree) swap_free=$value ;;
        esac
    done

    if (( found && total > 0 )); then
        MEM_TOTAL=$(( total / 1024 ))
        MEM_AVAIL=$(( avail / 1024 ))
        MEM_PCT=$(( avail * 100 / total ))
    else
        MEM_TOTAL=null MEM_AVAIL=null MEM_PCT=null
    fi

    if (( swap_total > 0 )); then
        SWAP_PCT=$(( (swap_total - swap_free) * 100 / swap_total ))
    else
        SWAP_PCT=0
    fi
}

collect_temps() {
    local dir name file value cls
    local -A chip_max=()

    for dir in "$SYS_ROOT"/class/hwmon/hwmon*; do
        [[ -d $dir ]] || continue
        read -r name <"$dir/name" 2>/dev/null || continue
        case $name in
            coretemp|k10temp|zenpower|x86_pkg_temp|cpu_thermal|soc_thermal|exynos_tmu|arm_thermal)
                cls=cpu ;;
            amdgpu|nouveau|nvidia)
                cls=gpu ;;
            nvme)
                cls=disk ;;
            *)
                continue ;;
        esac
        for file in "$dir"/temp*_input; do
            [[ -r $file ]] || continue
            read -r value <"$file" 2>/dev/null || continue
            [[ $value =~ ^[0-9]+$ ]] || continue
            (( value >= 1000 && value <= 150000 )) || continue
            [[ -z ${chip_max[$cls]:-} ]] && chip_max[$cls]=0
            (( value > chip_max[$cls] )) && chip_max[$cls]=$value
        done
    done

    # Thermal zones are a CPU fallback when no hwmon CPU chip is present.
    if [[ -z ${chip_max[cpu]:-} ]]; then
        for file in "$SYS_ROOT"/class/thermal/thermal_zone*/type; do
            [[ -r $file ]] || continue
            read -r name <"$file" 2>/dev/null || continue
            case $name in
                x86_pkg_temp|cpu-thermal|cpu_thermal|soc_thermal|exynos-tmu|acpitz) ;;
                *) continue ;;
            esac
            file=${file%/type}/temp
            [[ -r $file ]] || continue
            read -r value <"$file" 2>/dev/null || continue
            [[ $value =~ ^[0-9]+$ ]] || continue
            (( value >= 1000 && value <= 150000 )) || continue
            [[ -z ${chip_max[cpu]:-} ]] && chip_max[cpu]=0
            (( value > chip_max[cpu] )) && chip_max[cpu]=$value
        done
    fi

    # nvidia-smi is polled on its own cadence; reuse the last temperature
    # reading between polls so the module does not flicker.
    if [[ -z ${chip_max[gpu]:-} && $GPU_SRC == nvidia && $GPU_TEMP_NVIDIA != null ]]; then
        chip_max[gpu]=$(( GPU_TEMP_NVIDIA * 1000 ))
    fi

    TEMP_CPU=null TEMP_GPU=null TEMP_DISK=null TEMP_MAX=null
    if [[ -n ${chip_max[cpu]:-} ]]; then
        TEMP_CPU=$(( chip_max[cpu] / 1000 ))
        TEMP_MAX=$TEMP_CPU
    fi
    if [[ -n ${chip_max[gpu]:-} ]]; then
        TEMP_GPU=$(( chip_max[gpu] / 1000 ))
        [[ $TEMP_MAX == null ]] && TEMP_MAX=$TEMP_GPU
        (( TEMP_GPU > TEMP_MAX )) && TEMP_MAX=$TEMP_GPU
    fi
    if [[ -n ${chip_max[disk]:-} ]]; then
        TEMP_DISK=$(( chip_max[disk] / 1000 ))
        [[ $TEMP_MAX == null ]] && TEMP_MAX=$TEMP_DISK
        (( TEMP_DISK > TEMP_MAX )) && TEMP_MAX=$TEMP_DISK
    fi
}

collect_net() {
    local file iface value rx=0 tx=0 err=0 drop=0 delta_cs

    for file in "$SYS_ROOT"/class/net/*/statistics; do
        [[ -d $file ]] || continue
        iface=${file%/statistics}
        iface=${iface##*/}
        [[ $iface == lo ]] && continue
        read -r value <"$file/rx_bytes" 2>/dev/null && [[ $value =~ ^[0-9]+$ ]] &&
            rx=$((rx + value))
        read -r value <"$file/tx_bytes" 2>/dev/null && [[ $value =~ ^[0-9]+$ ]] &&
            tx=$((tx + value))
        read -r value <"$file/rx_errors" 2>/dev/null && [[ $value =~ ^[0-9]+$ ]] &&
            err=$((err + value))
        read -r value <"$file/rx_dropped" 2>/dev/null && [[ $value =~ ^[0-9]+$ ]] &&
            drop=$((drop + value))
        read -r value <"$file/tx_errors" 2>/dev/null && [[ $value =~ ^[0-9]+$ ]] &&
            err=$((err + value))
        read -r value <"$file/tx_dropped" 2>/dev/null && [[ $value =~ ^[0-9]+$ ]] &&
            drop=$((drop + value))
    done

    NET_ERR=$err
    NET_DROP=$drop

    if [[ -n $PREV_RX && -n $PREV_CS && $NOW_CS -gt $PREV_CS ]]; then
        delta_cs=$(( NOW_CS - PREV_CS ))
        if (( rx >= PREV_RX && tx >= PREV_TX )); then
            NET_RX=$(( (rx - PREV_RX) * 100 / delta_cs ))
            NET_TX=$(( (tx - PREV_TX) * 100 / delta_cs ))
        else
            NET_RX=null
            NET_TX=null
        fi
    else
        NET_RX=null
        NET_TX=null
    fi

    PREV_RX=$rx
    PREV_TX=$tx
    PREV_CS=$NOW_CS
}

collect_gpu_amd() {
    local file dir value busy=0 used=0 total=0 any=0

    for file in "$SYS_ROOT"/class/drm/card*/device/gpu_busy_percent; do
        [[ -r $file ]] || continue
        dir=${file%/gpu_busy_percent}
        read -r value <"$file" 2>/dev/null || continue
        [[ $value =~ ^[0-9]+$ ]] || continue
        any=1
        (( value > busy )) && busy=$value
        if [[ -r $dir/mem_info_vram_used ]]; then
            read -r value <"$dir/mem_info_vram_used" 2>/dev/null &&
                [[ $value =~ ^[0-9]+$ ]] && used=$((used + value))
        fi
        if [[ -r $dir/mem_info_vram_total ]]; then
            read -r value <"$dir/mem_info_vram_total" 2>/dev/null &&
                [[ $value =~ ^[0-9]+$ ]] && total=$((total + value))
        fi
    done

    if (( any )); then
        GPU_BUSY=$busy
        GPU_VRAM_USED=$(( used / 1048576 ))
        GPU_VRAM_TOTAL=$(( total / 1048576 ))
    else
        GPU_BUSY=null GPU_VRAM_USED=null GPU_VRAM_TOTAL=null
    fi
}

collect_gpu_nvidia() {
    local output usage used total temp
    local busy=0 sum_used=0 sum_total=0 any=0 max_temp=-1

    [[ -n $NVSMI ]] || return
    output=$(timeout 3 "$NVSMI" \
        --query-gpu=utilization.gpu,memory.used,memory.total,temperature.gpu \
        --format=csv,noheader,nounits 2>/dev/null) || return

    while IFS=',' read -r usage used total temp; do
        usage=${usage// /}
        used=${used// /}
        total=${total// /}
        temp=${temp// /}
        [[ $usage =~ ^[0-9]+$ && $used =~ ^[0-9]+$ && $total =~ ^[0-9]+$ ]] ||
            continue
        any=1
        (( usage > busy )) && busy=$usage
        sum_used=$((sum_used + used))
        sum_total=$((sum_total + total))
        if [[ $temp =~ ^[0-9]+$ ]] && (( temp > max_temp )); then
            max_temp=$temp
        fi
    done <<<"$output"

    if (( any )); then
        GPU_BUSY=$busy
        GPU_VRAM_USED=$sum_used
        GPU_VRAM_TOTAL=$sum_total
    fi
    (( max_temp >= 0 )) && GPU_TEMP_NVIDIA=$max_temp
}

collect_disk() {
    local mount output last line avail pct free worst=0
    local -a mounts
    local -A seen=()
    local new_raw="" new_worst=null

    read -r -a mounts <<<"${HS_CFG[health_disk_mounts]}"

    for mount in "${mounts[@]}"; do
        [[ -d $mount ]] || continue

        if ! output=$(timeout 2 df -Pk -- "$mount" 2>/dev/null); then
            if [[ -n ${LAST_PCT[$mount]:-} ]]; then
                seen[$mount]=1
                pct=${LAST_PCT[$mount]}
                free=${LAST_FREE[$mount]}
            else
                log_svc warn "disk sample failed: mount=$mount"
                continue
            fi
        else
            last=""
            while IFS= read -r line; do
                last=$line
            done <<<"$output"
            read -r _ _ _ avail pct _ <<<"$last"
            pct=${pct%\%}
            if [[ ! $pct =~ ^[0-9]+$ || ! $avail =~ ^[0-9]+$ ]]; then
                log_svc warn "disk sample unparsable: mount=$mount"
                continue
            fi
            free=$(( avail / 1048576 ))
            LAST_PCT[$mount]=$pct
            LAST_FREE[$mount]=$free
            seen[$mount]=1
        fi

        new_raw+="$mount"$'\t'"$pct"$'\t'"$free"$'\n'
        [[ $new_worst == null ]] && new_worst=0
        (( pct > new_worst )) && new_worst=$pct
    done

    MOUNTS_RAW=$new_raw
    DISK_WORST=$new_worst
    DISK_PCT=()
    DISK_ORDER=()
    for mount in "${mounts[@]}"; do
        [[ -n ${seen[$mount]:-} ]] || continue
        DISK_PCT[$mount]=${LAST_PCT[$mount]}
        DISK_ORDER+=("$mount")
    done
}

# next_level <previous> <value> <warn> <crit> <higher|lower>
# Sets NEXT_LVL to none, warning or critical. A two unit recovery margin
# prevents flapping at the threshold.
next_level() {
    local previous=${1:-none} value=${2:-0} warn=${3:-0} crit=${4:-0}
    local direction=${5:-higher} margin=2 floor ceil

    if [[ $direction == higher ]]; then
        if (( value >= crit )); then
            NEXT_LVL=critical
        elif (( value >= warn )); then
            NEXT_LVL=warning
        elif [[ $previous == critical ]] && (( value >= crit - margin )); then
            NEXT_LVL=critical
        elif [[ $previous != none ]] && (( value >= warn - margin )); then
            NEXT_LVL=warning
        else
            NEXT_LVL=none
        fi
    else
        floor=$(( crit + margin ))
        ceil=$(( warn + margin ))
        (( floor > 100 )) && floor=100
        (( ceil > 100 )) && ceil=100
        if (( value <= crit )); then
            NEXT_LVL=critical
        elif (( value <= warn )); then
            NEXT_LVL=warning
        elif [[ $previous == critical ]] && (( value <= floor )); then
            NEXT_LVL=critical
        elif [[ $previous != none ]] && (( value <= ceil )); then
            NEXT_LVL=warning
        else
            NEXT_LVL=none
        fi
    fi
}

# consider <key> <id> <mount> <value> <warn> <crit> <direction> <unit>
consider() {
    local key=$1 id=$2 mount=$3 value=$4 warn=$5 crit=$6 direction=$7 unit=$8
    local previous new threshold recovery

    [[ $value == null || -z $value ]] && return

    previous=${AL_LVL[$key]:-none}
    next_level "$previous" "$value" "$warn" "$crit" "$direction"
    new=$NEXT_LVL

    if [[ -z ${AL_ID[$key]:-} ]]; then
        AL_KEYS+=("$key")
        AL_ID[$key]=$id
        AL_MOUNT[$key]=$mount
    fi
    AL_SEEN[$key]=1
    AL_VALUE[$key]=$value

    if [[ $direction == higher ]]; then
        recovery=$(( warn - 2 ))
        (( recovery < 0 )) && recovery=0
    else
        recovery=$(( warn + 2 ))
        (( recovery > 100 )) && recovery=100
    fi

    if [[ $new == none ]]; then
        if [[ $previous != none ]]; then
            log_svc notice "alert cleared id=$id value=$value$unit recover=$recovery$unit${mount:+ mount=$mount}"
            unset "AL_LVL[$key]" "AL_SINCE[$key]" "AL_LASTLOG[$key]" \
                "AL_VALUE[$key]" "AL_THRESHOLD[$key]"
        fi
        return
    fi

    if [[ $new == critical ]]; then threshold=$crit; else threshold=$warn; fi
    AL_THRESHOLD[$key]=$threshold

    if [[ $previous == none ]]; then
        AL_SINCE[$key]=$NOW_SEC
        AL_LASTLOG[$key]=$NOW_SEC
        if [[ $new == critical ]]; then
            log_svc err "alert raised id=$id level=critical value=$value$unit threshold=$threshold$unit${mount:+ mount=$mount}"
        else
            log_svc warn "alert raised id=$id level=warning value=$value$unit threshold=$threshold$unit${mount:+ mount=$mount}"
        fi
    elif [[ $previous != "$new" ]]; then
        AL_LASTLOG[$key]=$NOW_SEC
        if [[ $new == critical ]]; then
            log_svc err "alert escalated id=$id level=critical value=$value$unit threshold=$threshold$unit${mount:+ mount=$mount}"
        else
            log_svc notice "alert downgraded id=$id level=warning value=$value$unit threshold=$threshold$unit${mount:+ mount=$mount}"
        fi
    elif (( RELOG > 0 )) && (( NOW_SEC - ${AL_LASTLOG[$key]:-$NOW_SEC} >= RELOG )); then
        AL_LASTLOG[$key]=$NOW_SEC
        if [[ $new == critical ]]; then
            log_svc err "alert ongoing id=$id level=critical value=$value$unit threshold=$threshold$unit${mount:+ mount=$mount}"
        else
            log_svc warn "alert ongoing id=$id level=warning value=$value$unit threshold=$threshold$unit${mount:+ mount=$mount}"
        fi
    fi

    AL_LVL[$key]=$new
}

evaluate_alerts() {
    local key level max=ok count=0 mount

    AL_SEEN=()
    consider cpu cpu "" "$CPU_USAGE" \
        "${HS_CFG[health_proc_warn_percent]}" "${HS_CFG[health_proc_crit_percent]}" \
        higher "%"
    consider gpu gpu "" "$GPU_BUSY" \
        "${HS_CFG[health_proc_warn_percent]}" "${HS_CFG[health_proc_crit_percent]}" \
        higher "%"
    consider mem mem "" "$MEM_PCT" \
        "${HS_CFG[health_mem_avail_warn_percent]}" "${HS_CFG[health_mem_avail_crit_percent]}" \
        lower "%"
    consider temp_cpu temp_cpu "" "$TEMP_CPU" \
        "${HS_CFG[health_temp_cpu_warn_c]}" "${HS_CFG[health_temp_cpu_crit_c]}" \
        higher "C"
    consider temp_gpu temp_gpu "" "$TEMP_GPU" \
        "${HS_CFG[health_temp_gpu_warn_c]}" "${HS_CFG[health_temp_gpu_crit_c]}" \
        higher "C"
    for mount in "${DISK_ORDER[@]}"; do
        consider "disk@$mount" disk "$mount" "${DISK_PCT[$mount]}" \
            "${HS_CFG[health_disk_warn_percent]}" "${HS_CFG[health_disk_crit_percent]}" \
            higher "%"
    done

    # A metric that disappeared this tick (for example a removed mount) ends
    # its alert instead of keeping a stale entry forever.
    for key in "${AL_KEYS[@]}"; do
        [[ -n ${AL_LVL[$key]:-} ]] || continue
        [[ -n ${AL_SEEN[$key]:-} ]] && continue
        log_svc notice "alert cleared id=${AL_ID[$key]} reason=unavailable"
        unset "AL_LVL[$key]" "AL_SINCE[$key]" "AL_LASTLOG[$key]" \
            "AL_VALUE[$key]" "AL_THRESHOLD[$key]"
    done

    for key in "${AL_KEYS[@]}"; do
        level=${AL_LVL[$key]:-}
        [[ -n $level ]] || continue
        count=$((count + 1))
        if [[ $level == critical || ( $level == warning && $max != critical ) ]]; then
            max=$level
        fi
    done

    if [[ $max != "$HEALTH_LEVEL" ]]; then
        HEALTH_SINCE=$NOW_SEC
    fi
    HEALTH_LEVEL=$max
    HEALTH_COUNT=$count

    ALERTS_RAW=""
    for key in "${AL_KEYS[@]}"; do
        [[ -n ${AL_LVL[$key]:-} ]] || continue
        ALERTS_RAW+="${AL_ID[$key]}"$'\t'"${AL_MOUNT[$key]:-}"$'\t'"${AL_LVL[$key]}"$'\t'"${AL_VALUE[$key]}"$'\t'"${AL_THRESHOLD[$key]}"$'\t'"${AL_SINCE[$key]}"$'\n'
    done
}

write_state() {
    local json

    json=$(jq -cn \
        --arg ts "$TS" \
        --argjson ts_epoch "$NOW_SEC" \
        --argjson interval_ms "$((INTERVAL * 1000))" \
        --argjson th_relog "$RELOG" \
        --arg th_mounts "${HS_CFG[health_disk_mounts]}" \
        --argjson th_proc_warn "${HS_CFG[health_proc_warn_percent]}" \
        --argjson th_proc_crit "${HS_CFG[health_proc_crit_percent]}" \
        --argjson th_mem_warn "${HS_CFG[health_mem_avail_warn_percent]}" \
        --argjson th_mem_crit "${HS_CFG[health_mem_avail_crit_percent]}" \
        --argjson th_tcpu_warn "${HS_CFG[health_temp_cpu_warn_c]}" \
        --argjson th_tcpu_crit "${HS_CFG[health_temp_cpu_crit_c]}" \
        --argjson th_tgpu_warn "${HS_CFG[health_temp_gpu_warn_c]}" \
        --argjson th_tgpu_crit "${HS_CFG[health_temp_gpu_crit_c]}" \
        --argjson th_disk_warn "${HS_CFG[health_disk_warn_percent]}" \
        --argjson th_disk_crit "${HS_CFG[health_disk_crit_percent]}" \
        --argjson cpu_usage "$CPU_USAGE" \
        --argjson load1 "$LOAD1" --argjson load5 "$LOAD5" --argjson load15 "$LOAD15" \
        --argjson cores "$CORES" --argjson freq "$FREQ" \
        --argjson mem_total "$MEM_TOTAL" --argjson mem_avail "$MEM_AVAIL" \
        --argjson mem_pct "$MEM_PCT" --argjson swap_pct "$SWAP_PCT" \
        --argjson temp_cpu "$TEMP_CPU" --argjson temp_gpu "$TEMP_GPU" \
        --argjson temp_disk "$TEMP_DISK" --argjson temp_max "$TEMP_MAX" \
        --argjson gpu_vendor "$GPU_VENDOR" --argjson gpu_busy "$GPU_BUSY" \
        --argjson vram_used "$GPU_VRAM_USED" --argjson vram_total "$GPU_VRAM_TOTAL" \
        --argjson disk_worst "$DISK_WORST" --arg mounts_raw "$MOUNTS_RAW" \
        --argjson net_rx "$NET_RX" --argjson net_tx "$NET_TX" \
        --argjson net_err "$NET_ERR" --argjson net_drop "$NET_DROP" \
        --arg alerts_raw "$ALERTS_RAW" \
        --arg health_level "$HEALTH_LEVEL" \
        --argjson health_count "$HEALTH_COUNT" \
        --argjson health_since "$HEALTH_SINCE" '
        {
            v: 1,
            ts: $ts,
            ts_epoch: $ts_epoch,
            interval_ms: $interval_ms,
            thresholds: {
                interval_seconds: ($interval_ms / 1000 | floor),
                relog_seconds: $th_relog,
                disk_mounts: $th_mounts,
                proc_warn_percent: $th_proc_warn,
                proc_crit_percent: $th_proc_crit,
                mem_avail_warn_percent: $th_mem_warn,
                mem_avail_crit_percent: $th_mem_crit,
                temp_cpu_warn_c: $th_tcpu_warn,
                temp_cpu_crit_c: $th_tcpu_crit,
                temp_gpu_warn_c: $th_tgpu_warn,
                temp_gpu_crit_c: $th_tgpu_crit,
                disk_warn_percent: $th_disk_warn,
                disk_crit_percent: $th_disk_crit
            },
            cpu: {
                usage: $cpu_usage,
                load1: $load1,
                load5: $load5,
                load15: $load15,
                cores: $cores,
                freq_mhz: $freq
            },
            mem: {
                total_mb: $mem_total,
                avail_mb: $mem_avail,
                avail_pct: $mem_pct,
                swap_used_pct: $swap_pct
            },
            temp: {
                cpu_c: $temp_cpu,
                gpu_c: $temp_gpu,
                disk_c: $temp_disk,
                max_c: $temp_max
            },
            gpu: {
                vendor: $gpu_vendor,
                busy_pct: $gpu_busy,
                vram_used_mb: $vram_used,
                vram_total_mb: $vram_total
            },
            disk: {
                worst_pct: $disk_worst,
                mounts: ($mounts_raw
                    | split("\n")
                    | map(select(length > 0) | split("\t"))
                    | map({
                        path: .[0],
                        used_pct: (.[1] | tonumber),
                        free_gb: (.[2] | tonumber)
                    }))
            },
            net: {
                rx_bps: $net_rx,
                tx_bps: $net_tx,
                errs: $net_err,
                drops: $net_drop
            },
            alerts: ($alerts_raw
                | split("\n")
                | map(select(length > 0) | split("\t"))
                | map({
                    id: .[0],
                    level: .[2],
                    value: (.[3] | tonumber),
                    threshold: (.[4] | tonumber),
                    since: (.[5] | tonumber)
                } + (if .[1] == "" then {} else {mount: .[1]} end))),
            health: {
                level: $health_level,
                count: $health_count,
                since: $health_since
            }
        }') || {
        log_svc err "cannot build the health state JSON"
        return 1
    }

    # Write through a temporary file in the same directory and rename it, so a
    # reader never sees a partial document. The state file is world readable.
    (
        umask 022
        printf '%s\n' "$json" >"$TMP_FILE"
    ) || {
        log_svc err "cannot write $TMP_FILE"
        return 1
    }
    mv -f -- "$TMP_FILE" "$STATE_FILE" || {
        log_svc err "cannot replace $STATE_FILE"
        return 1
    }
}

cleanup() {
    rm -f -- "$TMP_FILE" 2>/dev/null || true
    log_svc info "monitor stopped"
    exit 0
}

on_tick() {
    local t0 overrun

    now_cs
    t0=$NOW_CS

    if (( RELOAD )); then
        load_config
        RELOAD=0
        FIRST_TICK=1
    fi

    printf -v NOW_SEC '%(%s)T' -1
    printf -v TS '%(%FT%TZ)T' -1

    collect_cpu
    collect_cpu_count
    collect_freq
    collect_mem
    collect_temps
    collect_net

    case $GPU_SRC in
        amdgpu) collect_gpu_amd ;;
        nvidia)
            if (( TICK % NV_PERIOD == 1 )); then
                collect_gpu_nvidia
            fi
            ;;
    esac

    if (( TICK % DF_PERIOD == 0 )); then
        collect_disk
    fi

    evaluate_alerts
    write_state

    now_cs
    overrun=$(( (NOW_CS - t0) * 10 ))
    if (( overrun > OVERRUN_BUDGET )); then
        if (( OVERRUN_NOTIFIED == 0 )); then
            log_svc warn "slow tick: ${overrun}ms (budget ${OVERRUN_BUDGET}ms)"
            OVERRUN_NOTIFIED=1
        fi
    else
        OVERRUN_NOTIFIED=0
    fi
}

# ------------------------------------------------------------------
# Initialize
# ------------------------------------------------------------------
[[ -d $RUN_DIR ]] || {
    echo "sampler: runtime directory is missing: $RUN_DIR" >&2
    exit 1
}
command -v jq >/dev/null 2>&1 || {
    log_svc err "jq is not installed"
    exit 1
}

trap cleanup TERM INT
trap 'RELOAD=1' HUP

load_config
detect_gpu

log_svc info "monitor started interval=${INTERVAL}s mounts=${HS_CFG[health_disk_mounts]}"

TICK=0
FIRST_TICK=1
OVERRUN_BUDGET=$(( INTERVAL * 100 ))
(( OVERRUN_BUDGET < 25 )) && OVERRUN_BUDGET=25

while :; do
    on_tick

    if (( ONCE == 1 )); then
        break
    fi

    TICK=$((TICK + 1))
    if (( TICK % 12 == 0 )); then
        RELOAD_INTERVAL=$INTERVAL
        load_config
        (( INTERVAL != RELOAD_INTERVAL )) && FIRST_TICK=1
    fi

    if (( FIRST_TICK )); then
        now_cs
        NEXT_CS=$(( NOW_CS + INTERVAL * 100 ))
        FIRST_TICK=0
    else
        NEXT_CS=$(( NEXT_CS + INTERVAL * 100 ))
    fi

    now_cs
    if (( NEXT_CS <= NOW_CS )); then
        MISSED=$((MISSED + 1))
        if (( MISSED % 12 == 1 )); then
            log_svc warn "tick overran; rescheduling (missed=${MISSED})"
        fi
        NEXT_CS=$(( NOW_CS + INTERVAL * 100 ))
    fi

    REMAIN=$(( NEXT_CS - NOW_CS ))
    printf -v SLEEP_FOR '%d.%02d' $((REMAIN / 100)) $((REMAIN % 100))
    sleep "$SLEEP_FOR" || true
done
