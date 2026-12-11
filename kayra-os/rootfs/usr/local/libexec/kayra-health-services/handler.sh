#!/bin/bash
#
# handler.sh - job handler of the Kayra system health service
#              (kayra-health-services).
#
# socat-link.sh starts one handler per job socket connection, with the job
# lock already held. The handler reads one NDJSON request, validates the
# command and answers with one NDJSON result line. State is read from
# /run/kayra-health/state.json, which the sampler rewrites on every tick.
#
# Commands:
#   snapshot          current state document plus its age in milliseconds
#   thresholds        effective values, shipped defaults and allowed ranges
#   set-thresholds    write threshold values to /etc/kayra/kayra.conf
#   top               top 5 processes by RSS (fresh ps sample)
#   disk              fresh df sample of the configured mount points
#   gpu               GPU block from the current state document
#
# set-thresholds is the only mutating command. Every key and value is
# validated against schema.sh before anything is written; an invalid request
# writes nothing. The sampler is signalled with SIGHUP so the new thresholds
# take effect on the next tick. A thresholds_changed event is appended to
# events.ndjson before the response and logged to syslog.
#
# Response codes:
#   0 success, 1 state not available, 2 invalid request or value,
#   3 write or sample failure, 4 unknown command
#
# Used libraries: socat-link.sh, settings-conf.sh, schema.sh.
# Used commands: jq, ps, df, timeout, sv, logger, socat (via socat-link.sh)
#

set -uo pipefail
trap '' PIPE

export LC_ALL=C.UTF-8
PATH=/usr/bin:/usr/sbin:/bin:/sbin
umask 027

# shellcheck source=/dev/null
. /usr/local/lib/kayra/socat-link.sh
# shellcheck source=/dev/null
. /usr/local/lib/kayra/settings-conf.sh
# shellcheck source=/dev/null
. "${KAYRA_HEALTH_SCHEMA:-/usr/local/libexec/kayra-health-sampler/schema.sh}"

RUN_DIR=${KAYRA_HEALTH_RUN_DIR:-/run/kayra-health}
STATE_FILE=$RUN_DIR/state.json
EVENTS_FILE=$RUN_DIR/events.ndjson
DEFAULTS_FILE=${KAYRA_HEALTH_DEFAULTS_FILE:-/etc/default/kayra.conf}
OVERRIDE_FILE=${KAYRA_HEALTH_OVERRIDE_FILE:-/etc/kayra/kayra.conf}
SAMPLER_SERVICE=kayra-health-sampler
TAG=kayra-health-services

hs_load_config "$DEFAULTS_FILE" "$OVERRIDE_FILE"

REQ=""
REQ_ID=""
REQ_OWNER=""
CMD=""

respond() {  # respond <ok> <code> <message> <data-json>
    local line

    line=$(sl_msg res id="$REQ_ID" owner="$REQ_OWNER" cmd="$CMD" \
        ok="$1" code="$2" msg="$3" data="$4") || return 1
    printf '%s\n' "$line" 2>/dev/null || true
}

emit_event() {  # emit_event <level> <event> <message> <data-json>
    local line

    line=$(sl_msg evt id="$REQ_ID" owner="$REQ_OWNER" cmd="$CMD" \
        level="$1" event="$2" msg="$3" data="$4") || return 1
    printf '%s\n' "$line" >>"$EVENTS_FILE" 2>/dev/null || true
    printf '%s\n' "$line" 2>/dev/null || true
}

log_svc() {  # log_svc <level> <message>
    logger -t "$TAG" -p "user.$1" -- "$2" 2>/dev/null || true
}

read_state() {
    [[ -r $STATE_FILE ]] || return 1
    jq -c . "$STATE_FILE" 2>/dev/null
}

state_age_ms() {  # state_age_ms <state-json>
    local ts_epoch now age

    ts_epoch=$(jq -r '.ts_epoch // 0' <<<"$1" 2>/dev/null) || ts_epoch=0
    [[ $ts_epoch =~ ^[0-9]+$ ]] || ts_epoch=0
    printf -v now '%(%s)T' -1
    age=$(( (now - ts_epoch) * 1000 ))
    (( age < 0 )) && age=0
    printf '%s\n' "$age"
}

cmd_snapshot() {
    local state age data

    state=$(read_state) || {
        respond false 1 "health state is not available" '{}'
        return
    }
    age=$(state_age_ms "$state")
    data=$(jq -cn --argjson state "$state" --argjson age "$age" \
        '{state: $state, age_ms: $age}') || {
        respond false 1 "health state is unreadable" '{}'
        return
    }
    respond true 0 "ok" "$data"
}

cmd_thresholds() {
    local key values="" defaults="" ranges="" data

    hs_load_config "$DEFAULTS_FILE" "$OVERRIDE_FILE"

    for key in "${HS_KEYS[@]}" "${HS_TEXT_KEYS[@]}"; do
        values+="$key"$'\t'"${HS_CFG[$key]}"$'\n'
        defaults+="$key"$'\t'"${HS_DEFAULT[$key]}"$'\n'
    done
    for key in "${HS_KEYS[@]}"; do
        ranges+="$key"$'\t'"${HS_MIN[$key]}"$'\t'"${HS_MAX[$key]}"$'\n'
    done

    # from_entries needs key/value entries; the allowed range is the value.
    data=$(jq -cn --arg values "$values" --arg defaults "$defaults" \
        --arg ranges "$ranges" --arg text_keys "${HS_TEXT_KEYS[*]}" '
        def parse($raw):
            $raw | split("\n") | map(select(length > 0) | split("\t"))
            | map({
                key: .[0],
                value: (if (.[1] | test("^[0-9]+$")) then (.[1] | tonumber) else .[1] end)
              })
            | from_entries;
        {
            values: parse($values),
            defaults: parse($defaults),
            ranges: ($ranges
                | split("\n") | map(select(length > 0) | split("\t"))
                | map({key: .[0],
                       value: {min: (.[1] | tonumber), max: (.[2] | tonumber)}})
                | from_entries),
            text_keys: ($text_keys | split(" ") | map(select(length > 0)))
        }') || {
        respond false 1 "cannot build the threshold document" '{}'
        return
    }

    respond true 0 "ok" "$data"
}

cmd_set_thresholds() {
    local data key value crit warn
    local -a write_args=() changed=()
    local -A proposed=() merged=()

    data=$(jq -c '.data // {}' <<<"$REQ" 2>/dev/null) || data=""
    if [[ -z $data ]] || ! jq -e 'type == "object"' <<<"$data" >/dev/null 2>&1; then
        respond false 2 "data must be a JSON object" '{}'
        return
    fi

    while IFS=$'\t' read -r key value; do
        [[ -n $key ]] || continue
        if ! hs_known_key "$key"; then
            respond false 2 "unknown threshold: $key" '{}'
            return
        fi
        if ! hs_valid_value "$key" "$value"; then
            respond false 2 "invalid value for $key" '{}'
            return
        fi
        proposed[$key]=$value
    done < <(jq -r 'to_entries[] | "\(.key)\t\(.value)"' <<<"$data" 2>/dev/null)

    if (( ${#proposed[@]} == 0 )); then
        respond false 2 "no threshold values given" '{}'
        return
    fi

    hs_load_config "$DEFAULTS_FILE" "$OVERRIDE_FILE"
    for key in "${HS_KEYS[@]}" "${HS_TEXT_KEYS[@]}"; do
        merged[$key]=${HS_CFG[$key]}
    done
    for key in "${!proposed[@]}"; do
        merged[$key]=${proposed[$key]}
    done

    for warn in "${HS_PAIRS[@]}"; do
        crit=${warn/warn/crit}
        if ! hs_pair_ok "${merged[$warn]}" "${merged[$crit]}" "${HS_DIR[$warn]}"; then
            respond false 2 "invalid thresholds: $crit is inconsistent with $warn" '{}'
            return
        fi
    done

    for key in "${HS_KEYS[@]}" "${HS_TEXT_KEYS[@]}"; do
        [[ -n ${proposed[$key]+x} ]] || continue
        [[ ${proposed[$key]} == "${HS_CFG[$key]}" ]] && continue
        write_args+=("$key=${proposed[$key]}")
        changed+=("$key")
    done

    if (( ${#write_args[@]} == 0 )); then
        respond true 0 "no changes" '{}'
        return
    fi

    if ! system_conf_set_many "${write_args[@]}" 2>/dev/null; then
        respond false 3 "cannot write the threshold settings" '{}'
        return
    fi

    log_svc notice "thresholds changed keys=$(IFS=,; printf '%s' "${changed[*]}")"
    emit_event "$SL_LVL_NOTICE" thresholds_changed "thresholds changed" \
        "$(jq -cn --arg keys "${changed[*]}" \
            '{keys: ($keys | split(" ") | map(select(length > 0)))}')"
    sv hup "$SAMPLER_SERVICE" >/dev/null 2>&1 || true
    respond true 0 "thresholds updated" '{}'
}

cmd_top() {
    local output line raw="" count=0 rss pcpu comm data

    output=$(timeout 3 ps -eo rss=,pcpu=,comm= --sort=-rss 2>/dev/null) || {
        respond false 3 "process list is not available" '{}'
        return
    }

    while IFS= read -r line; do
        (( count >= 5 )) && break
        read -r rss pcpu comm <<<"$line"
        [[ $rss =~ ^[0-9]+$ ]] || continue
        [[ $pcpu =~ ^[0-9]+(\.[0-9]+)?$ ]] || continue
        raw+="$rss"$'\t'"$pcpu"$'\t'"$comm"$'\n'
        count=$((count + 1))
    done <<<"$output"

    data=$(jq -cn --arg raw "$raw" '
        $raw | split("\n") | map(select(length > 0) | split("\t"))
        | map({
            rss_mb: ((.[0] | tonumber) / 1024 | floor),
            cpu_pct: (.[1] | tonumber),
            name: .[2]
          })') || {
        respond false 3 "cannot build the process list" '{}'
        return
    }
    respond true 0 "ok" "$data"
}

cmd_disk() {
    local mount output last line avail pct free
    local worst=null raw="" any=0
    local -a mounts

    read -r -a mounts <<<"${HS_CFG[health_disk_mounts]}"
    for mount in "${mounts[@]}"; do
        [[ -d $mount ]] || continue
        output=$(timeout 2 df -Pk -- "$mount" 2>/dev/null) || continue
        last=""
        while IFS= read -r line; do
            last=$line
        done <<<"$output"
        read -r _ _ _ avail pct _ <<<"$last"
        pct=${pct%\%}
        [[ $pct =~ ^[0-9]+$ && $avail =~ ^[0-9]+$ ]] || continue
        free=$(( avail / 1048576 ))
        raw+="$mount"$'\t'"$pct"$'\t'"$free"$'\n'
        any=1
        [[ $worst == null ]] && worst=0
        (( pct > worst )) && worst=$pct
    done

    if (( any == 0 )); then
        respond false 3 "no disk sample available" '{}'
        return
    fi

    respond true 0 "ok" "$(jq -cn --arg raw "$raw" --argjson worst "$worst" '
        {
            worst_pct: $worst,
            mounts: ($raw
                | split("\n") | map(select(length > 0) | split("\t"))
                | map({
                    path: .[0],
                    used_pct: (.[1] | tonumber),
                    free_gb: (.[2] | tonumber)
                  }))
        }')"
}

cmd_gpu() {
    local state age data

    state=$(read_state) || {
        respond false 1 "health state is not available" '{}'
        return
    }
    age=$(state_age_ms "$state")
    data=$(jq -cn --argjson gpu "$(jq -c '.gpu' <<<"$state")" \
        --argjson age "$age" '{gpu: $gpu, age_ms: $age}') || {
        respond false 1 "health state is unreadable" '{}'
        return
    }
    respond true 0 "ok" "$data"
}

# ------------------------------------------------------------------
# Read and dispatch one request
# ------------------------------------------------------------------
IFS= read -r -t 10 REQ || exit 0
if (( ${#REQ} > 4096 )); then
    respond false 2 "request too large" '{}'
    exit 0
fi

REQ_ID=$(jq -r '.id // ""' <<<"$REQ" 2>/dev/null) || REQ_ID=""
REQ_OWNER=$(jq -r '.owner // ""' <<<"$REQ" 2>/dev/null) || REQ_OWNER=""
CMD=$(jq -r '.cmd // ""' <<<"$REQ" 2>/dev/null) || CMD=""

(( ${#REQ_ID} <= 128 )) || REQ_ID="invalid"
(( ${#REQ_OWNER} <= 64 )) || REQ_OWNER=""

case $CMD in
    snapshot)
        cmd_snapshot
        ;;
    thresholds)
        cmd_thresholds
        ;;
    set-thresholds)
        cmd_set_thresholds
        ;;
    top)
        cmd_top
        ;;
    disk)
        cmd_disk
        ;;
    gpu)
        cmd_gpu
        ;;
    *)
        respond false 4 "unknown command" '{}'
        ;;
esac

exit 0
