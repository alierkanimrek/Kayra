#!/usr/bin/env bash
#
# sv-lib.sh - Kayra OS runit service library (source it; do not execute).
#
# Provides the functions that read the state of a runit service without
# root privileges:
#   sv_run_programs <service>     prints the programs of the run script
#   sv_service_is_running <service>
#                                 returns 0 when the service is running
#   sv_guess_state <service>      prints running, stopped or disabled
#
# It also provides the shared skeleton for Kayra services. These functions are
# only called by runit run scripts and handlers. Sourcing the file only defines
# functions and the SV_DIR/SERVICE_DIR defaults; it never changes the caller's
# shell options.
#
#   sv_service_init <name> [run-dir]
#       fixed PATH/LC_ALL/umask, create the run directory and kayra-admin
#   sv_service_lock <path> / sv_service_events <path> / sv_service_state <path>
#       create or repair a runtime file with the standard mode and owner
#   sv_service_require_exec <path> <label> / sv_service_require_jq
#       log and return 1 when a required program is missing
#   sv_service_log <level> <message>
#       logger -t <service> -p user.<level>
#   sv_service_job_socket <sock> <handler>
#       standard flock-protected job listener (execs socat)
#   sv_service_stream_socket <sock> <handler> [max-children]
#       read-only streaming listener without the job lock
#   sv_service_exec <command> [args...]
#       exec a long-running worker (sampler, monitor, scheduler)
#
# Handler-side helpers:
#   sv_handler_begin <name>
#       read one request, set id/owner/cmd/parm, export the envelope defaults
#   sv_handler_log <level> <message>
#   sv_handler_event <level> <event> <message> [data-json]
#   sv_handler_respond <ok> <code> <message> [data-json]
#   sv_handler_invalid <message>
#
# Usage in a run script:
#   . /usr/lib/kayra/sv-lib.sh
#   sv_service_init kayra-example
#   sv_service_lock "$RUN_DIR/job.lock"
#   sv_service_events "$RUN_DIR/events.ndjson"
#   sv_service_require_exec "$HANDLER" Handler || exit 1
#   sv_service_job_socket "$RUN_DIR/job.sock" "$HANDLER"
#
# Usage in a handler:
#   . /usr/lib/kayra/sv-lib.sh
#   sv_handler_begin kayra-example
#
# * The state functions guess the state from the process table: the program
#   that the run script starts is searched in the process list.
# * The service directories are taken from SV_DIR and SERVICE_DIR, the
#   defaults are /etc/sv and /var/service.
# * The state functions need no root privileges, the runit control files are
#   only readable by root.
#
# Used commands: awk, pgrep, install, chown, chmod, getent, groupadd, logger,
#                socat (via socat-link.sh), jq
#

export LC_ALL=C.UTF-8

: "${SV_DIR:=/etc/sv}"
: "${SERVICE_DIR:=/var/service}"

# Prints the programs that the run script of the service starts. The
# options, the redirections and the wrapper programs are skipped.
sv_run_programs() {
    local run_file="$SV_DIR/$1/run"

    [ -r "$run_file" ] || return 1

    awk '
        /^[[:space:]]*exec[[:space:]]+/ { last = $0 }
        END {
            if (last == "") exit 1
            line = last
            sub(/^[[:space:]]*exec[[:space:]]+/, "", line)
            n = split(line, parts, /[[:space:]]+/)
            for (i = 1; i <= n; i++) {
                t = parts[i]
                if (t == "") continue
                if (t ~ /[<>]/ || t ~ /^-/ || t ~ /:/) continue
                gsub(/^.*\//, "", t)
                if (t == "exec" || t == "chpst" || t == "env" ||
                    t == "set" || t == "su" || t == "sh" || t == "bash") continue
                print t
            }
        }
    ' "$run_file"
}

# Returns 0 when the service is running.
sv_service_is_running() {
    local program

    for program in $(sv_run_programs "$1"); do
        pgrep -x "$program" >/dev/null 2>&1 && return 0
    done

    # Services built on the shared skeleton exec functions or variables
    # instead of a literal "exec program" line. Match their runtime directory
    # or libexec path in the process command line.
    pgrep -f "/run/$1/|/usr/libexec/$1/" >/dev/null 2>&1 && return 0

    return 1
}

# Prints the state of the service: running, stopped or disabled.
sv_guess_state() {
    local name="$1"

    if [ ! -e "$SERVICE_DIR/$name" ]; then
        printf 'disabled\n'
        return 0
    fi

    if sv_service_is_running "$name"; then
        printf 'running\n'
    else
        printf 'stopped\n'
    fi

    return 0
}

# ---------------------------------------------------------------------------
# Service skeleton (root run scripts and handlers)
# ---------------------------------------------------------------------------

# sv_service_init <name> [run-dir]
# Sets the fixed service environment, creates the runtime directory and makes
# sure the kayra-admin group exists. Returns non-zero on failure.
sv_service_init() {
    local name=${1:?service name required}
    local run_dir=${2:-/run/$name}

    SERVICE_NAME=$name
    RUN_DIR=$run_dir
    export SERVICE_NAME RUN_DIR
    export LC_ALL=C.UTF-8
    PATH=/usr/bin:/usr/sbin:/bin:/sbin
    export PATH
    umask 027

    install -d -m 0755 -o root -g root "$RUN_DIR" || return 1
    chown root:root "$RUN_DIR" 2>/dev/null || true
    chmod 0755 "$RUN_DIR" 2>/dev/null || true

    if ! getent group kayra-admin >/dev/null 2>&1; then
        groupadd -r kayra-admin 2>/dev/null ||
            getent group kayra-admin >/dev/null 2>&1 || return 1
    fi

    return 0
}

# sv_service_prepare_file <path> <mode> <group>
# Creates the file when missing and keeps mode/ownership correct.
sv_service_prepare_file() {
    local path=${1:?path required}
    local mode=${2:?mode required}
    local group=${3:-root}

    if [ ! -e "$path" ]; then
        install -m "$mode" -o root -g "$group" /dev/null "$path" || return 1
    fi
    chown "root:$group" "$path" 2>/dev/null || true
    chmod "$mode" "$path" 2>/dev/null || true
    return 0
}

# sv_service_lock <path>
sv_service_lock() {
    LOCK_FILE=${1:?lock path required}
    export LOCK_FILE
    sv_service_prepare_file "$LOCK_FILE" 0640 kayra-admin
}

# sv_service_events <path>
sv_service_events() {
    EVENTS_FILE=${1:?events path required}
    export EVENTS_FILE
    sv_service_prepare_file "$EVENTS_FILE" 0644 root
}

# sv_service_state <path>
sv_service_state() {
    STATE_FILE=${1:?state path required}
    export STATE_FILE
    sv_service_prepare_file "$STATE_FILE" 0644 root
}

# sv_service_require_exec <path> <label>
sv_service_require_exec() {
    local path=${1:?path required}
    local label=${2:-Program}

    [ -x "$path" ] && return 0
    sv_service_log err "$label not found: $path"
    return 1
}

# sv_service_require_jq
sv_service_require_jq() {
    command -v jq >/dev/null 2>&1 && return 0
    sv_service_log err "jq is not installed"
    return 1
}

# sv_service_log <level> <message>
sv_service_log() {
    logger -t "${SERVICE_NAME:-kayra-service}" -p "user.$1" -- "$2" \
        2>/dev/null || true
}

# sv_service_job_socket <sock> <handler>
sv_service_job_socket() {
    local sock=${1:?socket path required}
    local handler=${2:?handler path required}

    # shellcheck source=/dev/null
    . /usr/lib/kayra/socat-link.sh

    SL_SOCK_MODE=0660 SL_SOCK_GROUP=kayra-admin \
        SL_LOCK_GRACE=${SV_LOCK_GRACE:-5} \
        sl_serve "$sock" "$handler"
}

# sv_service_stream_socket <sock> <handler> [max-children]
sv_service_stream_socket() {
    local sock=${1:?socket path required}
    local handler=${2:?handler path required}
    local max_children=${3:-8}

    exec socat \
        "UNIX-LISTEN:${sock},fork,unlink-early,mode=0660,group=kayra-admin,max-children=${max_children}" \
        "EXEC:${handler},nofork,stderr"
}

# sv_service_exec <command> [args...]
sv_service_exec() {
    exec "$@"
}

# ---------------------------------------------------------------------------
# Handler helpers
# ---------------------------------------------------------------------------

# sv_handler_begin <name>
# Reads one NDJSON request and defines id, owner, cmd and parm. Exits quietly
# when the client disconnects before sending a complete line.
sv_handler_begin() {
    local name=${1:?service name required}

    set -uo pipefail
    trap '' PIPE
    export LC_ALL=C.UTF-8
    PATH=/usr/bin:/usr/sbin:/bin:/sbin
    export PATH
    umask 027

    SERVICE_NAME=$name
    RUN_DIR=${RUN_DIR:-/run/$name}
    EVENTS_FILE=${EVENTS_FILE:-$RUN_DIR/events.ndjson}
    export SERVICE_NAME RUN_DIR EVENTS_FILE

    # shellcheck source=/dev/null
    . /usr/lib/kayra/socat-link.sh

    if ! command -v jq >/dev/null 2>&1; then
        sv_handler_log err "jq is not installed"
        exit 1
    fi

    IFS= read -r -t 10 -n 4097 req || exit 0

    if (( ${#req} > 4096 )); then
        sv_handler_log warn "Request is too large"
        exit 0
    fi

    req_type=$(jq -r '.type // empty' <<<"$req" 2>/dev/null)
    [ "$req_type" = "req" ] || exit 0

    id=$(jq -r '.id // empty' <<<"$req" 2>/dev/null)
    owner=$(jq -r '.owner // "unknown"' <<<"$req" 2>/dev/null)
    cmd=$(jq -r '.cmd // empty' <<<"$req" 2>/dev/null)
    parm=$(jq -c '
        if ((.parm | type) == "array") or ((.parm | type) == "object")
        then .parm
        else []
        end
    ' <<<"$req" 2>/dev/null) || parm='[]'
    [ -n "$parm" ] || parm='[]'
    return 0
}

# sv_handler_log <level> <message>
sv_handler_log() {
    logger -t "${SERVICE_NAME:-kayra-service}" -p "user.$1" -- "$2" \
        2>/dev/null || true
}

# sv_handler_event <level> <event> <message> [data-json]
sv_handler_event() {
    local level=$1 event=$2 message=$3 data=${4:-'{}'} line

    line=$(sl_msg evt id="$id" owner="$owner" cmd="$cmd" parm="$parm" \
        level="$level" event="$event" msg="$message" data="$data") || return 1

    # Write the event stream before the client socket; ignore socket errors.
    printf '%s\n' "$line" >>"$EVENTS_FILE" 2>/dev/null || true
    printf '%s\n' "$line" 2>/dev/null || true
}

# sv_handler_respond <ok> <code> <message> [data-json]
sv_handler_respond() {
    local ok=$1 code=$2 message=$3 data=${4:-'{}'} line

    line=$(sl_msg res id="$id" owner="$owner" cmd="$cmd" parm="$parm" \
        ok="$ok" code="$code" msg="$message" data="$data") || return 1
    printf '%s\n' "$line" 2>/dev/null || true
}

# sv_handler_invalid <message>
sv_handler_invalid() {
    sv_handler_log warn "$1"
    sv_handler_respond false 4 "$1" '{}'
    exit 0
}
