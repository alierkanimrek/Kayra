#!/bin/bash
# shellcheck disable=SC2154 # set by sv_handler_begin.
#
# handler.sh - job handler of the Kayra time service (kayra-time-services).
#
# socat-link.sh starts one handler per job socket connection, with the job
# lock already held. The handler reads one NDJSON request, validates the
# requested time zone and points /etc/localtime at the matching file below
# /usr/share/zoneinfo. Every other system time setting is left untouched:
# chronyd keeps running in UTC and the hardware clock is not rewritten.
#
# Supported commands:
#   timezone <zone>   set /etc/localtime to /usr/share/zoneinfo/<zone>
#
# The time zone is validated against the real file system. Only names made of
# safe path components are accepted and the resolved path must stay below
# /usr/share/zoneinfo. The new symlink is created next to /etc/localtime and
# moved into place, so there is no moment without a time zone file.
#
# Void documents /etc/localtime as the preferred time zone location, but an
# active TIMEZONE= line in /etc/rc.conf overrides it at boot. When such a line
# exists it is commented out after the symlink was changed. The response data
# reports this with rc_conf_updated.
#
# Events:
#   timezone_set      level 1  /etc/localtime was updated
#   timezone_invalid  level 3  the requested zone is not valid
#   timezone_failed   level 4  the symlink could not be updated
#
# Response codes:
#   0 success, 3 operation failed, 4 invalid request
#
# Used libraries: sv-lib.sh (handler skeleton)
# Used commands: jq, logger, realpath, ln, chown, mv, rm, sed, grep, printf
#

set -uo pipefail
trap '' PIPE

export LC_ALL=C.UTF-8
PATH=/usr/bin:/usr/sbin:/bin:/sbin
umask 027

RUN_DIR=${RUN_DIR:-/run/kayra-time-services}
EVENTS_FILE=${EVENTS_FILE:-$RUN_DIR/events.ndjson}
ZONEINFO=${ZONEINFO:-/usr/share/zoneinfo}
LOCALTIME=${LOCALTIME:-/etc/localtime}
RC_CONF=${RC_CONF:-/etc/rc.conf}

# shellcheck source=/dev/null
. /usr/local/lib/kayra/sv-lib.sh



timezone_data() {  # timezone_data <zone> <target> <rc-conf-updated>
    jq -cn --arg zone "$1" --arg target "$2" --argjson updated "$3" \
        '{timezone: $zone, target: $target, rc_conf_updated: $updated}'
}




valid_timezone() {  # valid_timezone <zone>
    local zone=${1:-} path

    [ -n "$zone" ] && (( ${#zone} <= 128 )) || return 1

    # Reject absolute paths, empty components and traversal. The regex below
    # already limits the characters; these checks make the intent explicit.
    case "$zone" in
        /*|*/|*//*|*..*|*$'\n'*|*$'\r'*) return 1 ;;
    esac
    case "/$zone/" in
        */../*|*/./*) return 1 ;;
    esac

    [[ $zone =~ ^[A-Za-z0-9._+-]+(/[A-Za-z0-9._+-]+)*$ ]] || return 1

    path=$(realpath -m -- "$ZONEINFO/$zone" 2>/dev/null) || return 1
    [ -f "$path" ] || return 1

    case "$path" in
        "$ZONEINFO"/*) ;;
        *) return 1 ;;
    esac

    return 0
}

comment_rc_conf_override() {  # prints true when the line was changed
    local changed=false

    if [ -f "$RC_CONF" ] &&
        grep -qE '^[[:space:]]*(export[[:space:]]+)?TIMEZONE=' "$RC_CONF" 2>/dev/null; then
        if sed -i -E \
            's/^([[:space:]]*)(export[[:space:]]+)?TIMEZONE=/\1#TIMEZONE=/' \
            "$RC_CONF" 2>/dev/null; then
            changed=true
        else
            sv_handler_log warn "Could not remove the TIMEZONE override from $RC_CONF"
        fi
    fi

    printf '%s' "$changed"
}

handle_timezone() {  # handle_timezone <zone>
    local zone=$1 target tmp updated

    if ! valid_timezone "$zone"; then
        sv_handler_log warn "Invalid time zone: ${zone:-<empty>}"
        sv_handler_event "$SL_LVL_WARN" timezone_invalid "Invalid time zone" \
            "$(timezone_data "$zone" "" false)"
        sv_handler_respond false 4 "Invalid time zone" \
            "$(timezone_data "$zone" "" false)"
        return 0
    fi

    target="$ZONEINFO/$zone"
    tmp="$LOCALTIME.kayra.$$"

    rm -f -- "$tmp" 2>/dev/null || true
    if ! ln -s -- "$target" "$tmp" 2>/dev/null; then
        sv_handler_log err "Could not create the localtime symlink"
        sv_handler_event "$SL_LVL_ERR" timezone_failed \
            "Could not create the localtime symlink" \
            "$(timezone_data "$zone" "$target" false)"
        sv_handler_respond false 3 "Could not create the localtime symlink" \
            "$(timezone_data "$zone" "$target" false)"
        return 0
    fi

    # The service runs as root, so the symlink is already root owned. Keep the
    # explicit chown as a safe guard for a different service account.
    chown -h root:root "$tmp" 2>/dev/null || true

    if ! mv -Tf -- "$tmp" "$LOCALTIME" 2>/dev/null; then
        rm -f -- "$tmp" 2>/dev/null || true
        sv_handler_log err "Could not replace $LOCALTIME"
        sv_handler_event "$SL_LVL_ERR" timezone_failed \
            "Could not replace $LOCALTIME" \
            "$(timezone_data "$zone" "$target" false)"
        sv_handler_respond false 3 "Could not replace $LOCALTIME" \
            "$(timezone_data "$zone" "$target" false)"
        return 0
    fi

    updated=$(comment_rc_conf_override)

    sv_handler_log info "Time zone set: $zone"
    sv_handler_event "$SL_LVL_INFO" timezone_set "Time zone set: $zone" \
        "$(timezone_data "$zone" "$target" "$updated")"
    sv_handler_respond true 0 "Time zone set" \
        "$(timezone_data "$zone" "$target" "$updated")"
}

# ------------------------------------------------------------------
# Read and validate one request
# ------------------------------------------------------------------
sv_handler_begin kayra-time-services

case "$cmd" in
    timezone) need=1 ;;
    *) sv_handler_invalid "Invalid command" ;;
esac

parm_len=$(jq -r 'if (.parm | type) == "array" then (.parm | length) else -1 end' \
    <<<"$req" 2>/dev/null)
[ "$parm_len" = "$need" ] || sv_handler_invalid "Invalid request parameters"

zone=$(jq -r --argjson i 0 \
    '.parm[0] | if type == "string" then . else "" end' \
    <<<"$req" 2>/dev/null)

handle_timezone "$zone"
exit 0
