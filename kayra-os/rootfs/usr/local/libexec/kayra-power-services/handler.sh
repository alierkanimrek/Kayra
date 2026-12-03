#!/bin/bash
#
# handler.sh - job handler of the Kayra power profile service
#              (kayra-power-services).
#
# socat-link.sh starts one handler per job socket connection, with the job
# lock already held. The handler reads one NDJSON request, validates the
# command and the profile, controls the TLP power profiles and answers with
# NDJSON event and result lines.
#
# Supported commands:
#   status                 report the active TLP profile, the known ids and
#                          the automatic suspend policy
#   profile <id>           set the TLP power profile
#   policy                 read the system-wide automatic suspend policy
#   policy-set <json>      write the policy to /etc/kayra/kayra.conf
#   policy-reset           remove the policy keys from the override file
#
# Profile ids:
#   performance|balanced|power-saver   "tlpctl set <id>"
#   auto                               "tlp start" (AC/battery automatic mode)
#
# Every mutating command emits one terminal event before the response:
#   profile_set      level 1 (info)
#   profile_invalid  level 3 (warn)
#   profile_failed   level 4 (err)
#   policy_set       level 1 (info)
#   policy_reset     level 1 (info)
#   policy_invalid   level 4 (err)
#   policy_failed    level 4 (err)
#
# status and policy are reads and are answered without an event. The event is
# appended to /run/kayra-power-services/events.ndjson and sent to the
# requesting client. The client is the user script (for example
# kayra-power-mode-menu.sh or kayra-lock-suspend-settings.sh), so it can show
# its own notification; no separate monitor process is required.
#
# Response codes:
#   0 success, 3 operation failed, 4 invalid request
#
# Used commands: jq, logger, tlpctl, tlp, settings-conf.sh (system_conf_get,
#                system_conf_set_many, system_conf_unset_many)
#

set -uo pipefail
trap '' PIPE

export LC_ALL=C.UTF-8
PATH=/usr/bin:/usr/sbin:/bin:/sbin
umask 027

EVENTS_FILE=${EVENTS_FILE:-/run/kayra-power-services/events.ndjson}

. /usr/local/lib/kayra/socat-link.sh
. /usr/local/lib/kayra/settings-conf.sh

if ! command -v jq >/dev/null 2>&1; then
    logger -t kayra-power-services -p user.err "jq is not installed" 2>/dev/null || true
    exit 1
fi

if ! command -v tlpctl >/dev/null 2>&1; then
    logger -t kayra-power-services -p user.err "tlpctl is not installed" 2>/dev/null || true
    exit 1
fi

log_svc() {  # log_svc <level> <message>
    logger -t kayra-power-services -p "user.$1" -- "$2" 2>/dev/null || true
}

profile_data() {  # profile_data <profile>
    jq -cn --arg profile "$1" '{profile: $profile}'
}

emit_event() {  # emit_event <level> <event> <message> <data-json>
    local level=$1 event=$2 message=$3 data=${4:-'{}'} line

    line=$(sl_msg evt id="$id" owner="$owner" cmd="$cmd" parm="$parm" \
        level="$level" event="$event" msg="$message" data="$data") || return 1

    # Write the event stream before the client socket; ignore socket errors.
    printf '%s\n' "$line" >> "$EVENTS_FILE" 2>/dev/null || true
    printf '%s\n' "$line" 2>/dev/null || true
}

respond() {  # respond <ok> <code> <message> [data-json]
    local ok=$1 code=$2 message=$3 data=${4:-'{}'} line

    line=$(sl_msg res id="$id" owner="$owner" cmd="$cmd" parm="$parm" \
        ok="$ok" code="$code" msg="$message" data="$data") || return 1
    printf '%s\n' "$line" 2>/dev/null || true
}

active_profile() {  # prints the active profile, empty when it can not be read
    tlpctl get 2>/dev/null | head -n1 | tr -d '[:space:]'
}

policy_int() {  # policy_int <key> <default> <min> <max>
    local key=$1 default=$2 min=$3 max=$4 value

    value=$(system_conf_get "$key" 2>/dev/null) || value=
    case "$value" in
        ''|*[!0-9]*) value=$default ;;
    esac
    value=$((10#$value))
    (( value < min )) && value=$min
    (( value > max )) && value=$max
    printf '%s\n' "$value"
}

policy_data() {
    local battery ac low critical

    battery=$(policy_int auto_suspend_battery_minutes 30 0 240)
    ac=$(policy_int auto_suspend_ac_minutes 0 0 240)
    low=$(policy_int battery_low_percent 20 5 50)
    critical=$(policy_int battery_critical_percent 10 1 49)
    if (( critical >= low )); then
        critical=$(( low > 1 ? low - 1 : 1 ))
    fi

    jq -cn --argjson battery "$battery" --argjson ac "$ac" \
        --argjson low "$low" --argjson critical "$critical" \
        '{auto_suspend_battery_minutes: $battery,
          auto_suspend_ac_minutes: $ac,
          battery_low_percent: $low,
          battery_critical_percent: $critical}'
}

handle_status() {
    local active data policy

    active=$(active_profile)
    policy=$(policy_data)
    data=$(jq -cn --arg profile "$active" --argjson policy "$policy" \
        '{profile: $profile,
          profiles: ["performance", "balanced", "power-saver", "auto"],
          policy: $policy}')

    # status is a read: it is answered without an event so a menu open does
    # not fill the event log.
    respond true 0 "Power profile status" "$data"
}

handle_policy() {
    local data

    data=$(policy_data)
    respond true 0 "Automatic suspend policy" "$data"
}

policy_invalid() {  # policy_invalid <message>
    local message=$1

    log_svc warn "$message"
    emit_event "$SL_LVL_WARN" policy_invalid "$message" "$(policy_data)"
    respond false 4 "$message" "$(policy_data)"
}

handle_policy_set() {
    local parm_obj battery ac low critical message

    parm_obj=$(jq -c 'if type == "object" then . else {} end' <<<"$parm" 2>/dev/null) ||
        parm_obj='{}'

    battery=$(jq -r '.auto_suspend_battery_minutes // empty' <<<"$parm_obj" 2>/dev/null) ||
        battery=
    ac=$(jq -r '.auto_suspend_ac_minutes // empty' <<<"$parm_obj" 2>/dev/null) ||
        ac=
    low=$(jq -r '.battery_low_percent // empty' <<<"$parm_obj" 2>/dev/null) ||
        low=
    critical=$(jq -r '.battery_critical_percent // empty' <<<"$parm_obj" 2>/dev/null) ||
        critical=

    case "$battery" in ''|*[!0-9]*) policy_invalid "Invalid suspend battery timeout"; return 0 ;; esac
    case "$ac" in ''|*[!0-9]*) policy_invalid "Invalid suspend AC timeout"; return 0 ;; esac
    case "$low" in ''|*[!0-9]*) policy_invalid "Invalid low battery percentage"; return 0 ;; esac
    case "$critical" in ''|*[!0-9]*) policy_invalid "Invalid critical battery percentage"; return 0 ;; esac

    (( battery <= 240 )) || { policy_invalid "Suspend battery timeout must be 0..240 minutes"; return 0; }
    (( ac <= 240 )) || { policy_invalid "Suspend AC timeout must be 0..240 minutes"; return 0; }
    (( low >= 5 && low <= 50 )) || { policy_invalid "Low battery percentage must be 5..50"; return 0; }
    (( critical >= 1 && critical < low )) || { policy_invalid "Critical battery percentage must be below the low battery warning"; return 0; }

    if ! system_conf_set_many \
        auto_suspend_battery_minutes="$battery" \
        auto_suspend_ac_minutes="$ac" \
        battery_low_percent="$low" \
        battery_critical_percent="$critical"; then
        message="Could not write the automatic suspend policy"
        log_svc err "$message"
        emit_event "$SL_LVL_ERR" policy_failed "$message" "$(policy_data)"
        respond false 3 "$message" "$(policy_data)"
        return 0
    fi

    message="Automatic suspend policy updated"
    log_svc info "$message"
    emit_event "$SL_LVL_INFO" policy_set "$message" "$(policy_data)"
    respond true 0 "$message" "$(policy_data)"
}

handle_policy_reset() {
    local message

    if ! system_conf_unset_many \
        auto_suspend_battery_minutes \
        auto_suspend_ac_minutes \
        battery_low_percent \
        battery_critical_percent; then
        message="Could not reset the automatic suspend policy"
        log_svc err "$message"
        emit_event "$SL_LVL_ERR" policy_failed "$message" "$(policy_data)"
        respond false 3 "$message" "$(policy_data)"
        return 0
    fi

    message="Automatic suspend policy reset to defaults"
    log_svc info "$message"
    emit_event "$SL_LVL_INFO" policy_reset "$message" "$(policy_data)"
    respond true 0 "$message" "$(policy_data)"
}

handle_profile() {  # handle_profile <profile>
    local profile=$1 rc=0 data

    case "$profile" in
        performance|balanced|power-saver)
            data=$(profile_data "$profile")
            tlpctl set "$profile" >/dev/null 2>&1
            rc=$?
            ;;
        auto)
            data=$(profile_data "$profile")
            tlp start >/dev/null 2>&1
            rc=$?
            ;;
        *)
            log_svc warn "Invalid profile: ${profile:-<empty>}"
            emit_event "$SL_LVL_WARN" profile_invalid \
                "Invalid profile" "$(profile_data "$profile")"
            respond false 4 "Invalid profile" "$(profile_data "$profile")"
            return 0
            ;;
    esac

    if [ "$rc" -eq 0 ]; then
        log_svc info "Power profile set: $profile"
        emit_event "$SL_LVL_INFO" profile_set "Power profile set: $profile" "$data"
        respond true 0 "Power profile set: $profile" "$data"
    else
        log_svc err "Failed to set power profile: $profile"
        emit_event "$SL_LVL_ERR" profile_failed \
            "Failed to set power profile: $profile" "$data"
        respond false 3 "Failed to set power profile: $profile" "$data"
    fi
}

# ------------------------------------------------------------------
# Read and validate one request
# ------------------------------------------------------------------
IFS= read -r -t 10 -n 4097 req || exit 0
(( ${#req} <= 4096 )) || {
    log_svc warn "Request is too large"
    exit 0
}

req_type=$(jq -r '.type // empty' <<<"$req" 2>/dev/null)
[ "$req_type" = "req" ] || exit 0

id=$(jq -r '.id // empty' <<<"$req" 2>/dev/null)
owner=$(jq -r '.owner // "unknown"' <<<"$req" 2>/dev/null)
cmd=$(jq -r '.cmd // empty' <<<"$req" 2>/dev/null)
parm=$(jq -c 'if ((.parm | type) == "array") or ((.parm | type) == "object")
              then .parm else [] end' <<<"$req" 2>/dev/null)
[ -n "$parm" ] || parm='[]'

case "$cmd" in
    status)
        handle_status
        exit 0
        ;;
    policy)
        handle_policy
        exit 0
        ;;
    policy-set)
        handle_policy_set
        exit 0
        ;;
    policy-reset)
        handle_policy_reset
        exit 0
        ;;
    profile)
        ;;
    *)
        log_svc warn "Invalid command: ${cmd:-<empty>}"
        respond false 4 "Invalid command" '{}'
        exit 0
        ;;
esac

profile=$(jq -r 'if (.parm | type) == "array" then (.parm[0] // "") else "" end' \
    <<<"$req" 2>/dev/null)

handle_profile "$profile"
exit 0
