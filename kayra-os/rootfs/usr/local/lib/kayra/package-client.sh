#!/usr/bin/env bash
#
# package-client.sh - client helpers for the Kayra package service
#                     (source it; do not execute it).
#
# The library is a pure transport layer for /run/kayra-package-services/
# job.sock. It has no dependency on the desktop session, $HOME, i18n or
# notifications, so both user scripts and root services such as
# kayra-locale-services can use it.
#
# API
#   package_service_available
#       Return 0 when the job socket exists.
#   package_call <cmd> [parm-json]
#       Send one request and read events until the terminal res line.
#       Returns 0 when a res line was received, 1 on a transport error and
#       2 when another job is running.
#   package_state_get
#       Print /run/kayra-package-services/state.json (or an empty object).
#   package_state_busy
#       Return 0 when state.json says a job is running.
#   package_plan <action> [target]
#   package_install <pkg> [expected]
#   package_remove <pkg> <safe|recursive>
#   package_update <pkg> [expected]
#   package_sysupdate <full|download|apply> [expected]
#   package_refresh
#   package_repo_catalog
#   package_source_catalog
#   package_download
#   package_apply
#   package_hold <pkg> <on|off>
#   package_clean <cache|orphans|repo>
#   package_check <pkg|all>
#   package_reconfigure <pkg|all> [force]
#   package_alternatives <list|set> [pkg] [group]
#   package_source_init
#   package_source_refresh [full]
#   package_result_ok
#   package_result_code
#   package_result_msg
#   package_result_data
#
# GLOBALS
#   PACKAGE_SOCK   job socket (default /run/kayra-package-services/job.sock)
#   PACKAGE_LOCK   job lock   (default /run/kayra-package-services/job.lock)
#   PACKAGE_STATE  state file (default /run/kayra-package-services/state.json)
#   PACKAGE_RES    last res line, empty on a transport error
#   PACKAGE_EVENTS array of evt lines received for the last request
#
# IMPORTANT
#   package_call and the convenience functions update globals in the caller
#   shell. Do not call them inside $(...) or a pipeline when the globals are
#   needed; the subshell would keep the changes. package_state_get is safe in
#   $(...) because it prints its result.
#
# Used commands: socat, flock (via socat-link.sh), jq, cat, printf, date
#

SOCAT_LINK_LIB=${SOCAT_LINK_LIB:-/usr/local/lib/kayra/socat-link.sh}
# shellcheck source=/dev/null
. "$SOCAT_LINK_LIB"

PACKAGE_SOCK=${PACKAGE_SOCK:-/run/kayra-package-services/job.sock}
PACKAGE_LOCK=${PACKAGE_LOCK:-/run/kayra-package-services/job.lock}
PACKAGE_STATE=${PACKAGE_STATE:-/run/kayra-package-services/state.json}

PACKAGE_RES=""
PACKAGE_EVENTS=()
PACKAGE_LAST_EVENT=""

JQ=${SL_JQ:-$(command -v jq 2>/dev/null || true)}

package_service_available() {
    [ -S "$PACKAGE_SOCK" ]
}

package_state_get() {
    [ -r "$PACKAGE_STATE" ] && cat "$PACKAGE_STATE" 2>/dev/null || printf '{}\n'
}

package_state_busy() {
    local state

    state=$(package_state_get)
    [ -n "$JQ" ] || return 1
    "$JQ" -e '.state == "running"' <<<"$state" >/dev/null 2>&1
}

package_call() {  # package_call <cmd> [parm-json]
    local cmd=${1:?command required}
    local parm=${2:-[]}
    local line type id req

    PACKAGE_RES=""
    PACKAGE_EVENTS=()
    PACKAGE_LAST_EVENT=""

    [ -n "$JQ" ] || return 1
    [ -n "$SL_SOCAT" ] || return 1
    package_service_available || return 1

    # Read-only status/ping may run even while a job is active, but the job
    # socket serializes everything. All other commands report busy instead of
    # connecting just to be dropped by the flock grace timeout.
    if [[ "$cmd" != "ping" && "$cmd" != "status" ]] && package_state_busy; then
        return 2
    fi

    sl_connect "$PACKAGE_SOCK" || return 1

    id="$(date +%s%N)-$$"
    if ! req=$(sl_msg req id="$id" owner="$(sl_owner)" cmd="$cmd" parm="$parm"); then
        sl_close
        return 1
    fi

    if ! printf '%s\n' "$req" >&"$SL_OUT" 2>/dev/null; then
        sl_close
        return 1
    fi

    # The service may be silent for a while during a large download or a
    # source build. A timed-out read is retried while state.json still says
    # the job is running; the service is not required to emit a heartbeat.
    while :; do
        if IFS= read -r -t 30 line <&"$SL_IN"; then
            type=$("$JQ" -r '.type // empty' <<<"$line" 2>/dev/null)
            case "$type" in
                evt)
                    PACKAGE_LAST_EVENT=$line
                    PACKAGE_EVENTS+=("$line")
                    ;;
                res)
                    PACKAGE_RES=$line
                    sl_close
                    return 0
                    ;;
            esac
            continue
        fi

        if package_state_busy; then
            continue
        fi
        break
    done

    sl_close
    if package_state_busy; then
        return 2
    fi
    return 1
}

package_result_ok() {
    [ -n "$PACKAGE_RES" ] || return 1
    "$JQ" -e '.ok == true' <<<"$PACKAGE_RES" >/dev/null 2>&1
}

package_result_code() {
    [ -n "$PACKAGE_RES" ] || { printf '1\n'; return 0; }
    "$JQ" -r '.code // 1' <<<"$PACKAGE_RES" 2>/dev/null || printf '1\n'
}

package_result_msg() {
    [ -n "$PACKAGE_RES" ] || return 0
    "$JQ" -r '.msg // empty' <<<"$PACKAGE_RES" 2>/dev/null || true
}

package_result_data() {
    [ -n "$PACKAGE_RES" ] || { printf '{}\n'; return 0; }
    "$JQ" -c '.data // {}' <<<"$PACKAGE_RES" 2>/dev/null || printf '{}\n'
}

package_plan() {  # package_plan <action> [target]
    local action=$1 target=${2:-} parm

    if [ -n "$target" ]; then
        parm=$("$JQ" -cn --arg a "$action" --arg t "$target" '[$a,$t]') || return 1
    else
        parm=$("$JQ" -cn --arg a "$action" '[$a]') || return 1
    fi
    package_call plan "$parm"
}

package_install() {  # package_install <pkg> [expected]
    local pkg=$1 expected=${2:-} parm

    if [ -n "$expected" ]; then
        parm=$("$JQ" -cn --arg p "$pkg" --arg e "$expected" '[$p,$e]') || return 1
    else
        parm=$("$JQ" -cn --arg p "$pkg" '[$p]') || return 1
    fi
    package_call install "$parm"
}

package_remove() {  # package_remove <pkg> <safe|recursive>
    local pkg=$1 mode=$2 parm

    parm=$("$JQ" -cn --arg p "$pkg" --arg m "$mode" '[$p,$m]') || return 1
    package_call remove "$parm"
}

package_update() {  # package_update <pkg> [expected]
    local pkg=$1 expected=${2:-} parm

    if [ -n "$expected" ]; then
        parm=$("$JQ" -cn --arg p "$pkg" --arg e "$expected" '[$p,$e]') || return 1
    else
        parm=$("$JQ" -cn --arg p "$pkg" '[$p]') || return 1
    fi
    package_call update "$parm"
}

package_sysupdate() {  # package_sysupdate <full|download|apply> [expected]
    local mode=${1:-full} expected=${2:-} parm

    if [ -n "$expected" ]; then
        parm=$("$JQ" -cn --arg m "$mode" --arg e "$expected" '[$m,$e]') || return 1
    else
        parm=$("$JQ" -cn --arg m "$mode" '[$m]') || return 1
    fi
    package_call sysupdate "$parm"
}

package_refresh() { package_call refresh '[]'; }
package_repo_catalog() { package_call repo-catalog '[]'; }
package_source_catalog() { package_call source-catalog '[]'; }
package_download() { package_call download '[]'; }
package_apply() { package_call apply '[]'; }

package_hold() {  # package_hold <pkg> <on|off>
    local parm

    parm=$("$JQ" -cn --arg p "$1" --arg m "$2" '[$p,$m]') || return 1
    package_call hold "$parm"
}

package_clean() {  # package_clean <cache|orphans|repo>
    local parm

    parm=$("$JQ" -cn --arg m "$1" '[$m]') || return 1
    package_call clean "$parm"
}

package_check() {  # package_check <pkg|all>
    local parm

    parm=$("$JQ" -cn --arg p "$1" '[$p]') || return 1
    package_call check "$parm"
}

package_reconfigure() {  # package_reconfigure <pkg|all> [force]
    local pkg=$1 force=${2:-} parm

    if [ -n "$force" ]; then
        parm=$("$JQ" -cn --arg p "$pkg" --arg f "$force" '[$p,$f]') || return 1
    else
        parm=$("$JQ" -cn --arg p "$pkg" '[$p]') || return 1
    fi
    package_call reconfigure "$parm"
}

package_alternatives() {  # package_alternatives <list|set> [pkg] [group]
    local action=$1 pkg=${2:-} group=${3:-} parm

    parm=$("$JQ" -cn --arg a "$action" --arg p "$pkg" --arg g "$group" \
        '[$a,$p,$g]') || return 1
    package_call alternatives "$parm"
}

package_source_init() { package_call source-init '[]'; }

package_source_refresh() {  # package_source_refresh [full]
    local full=${1:-} parm

    if [ -n "$full" ]; then
        parm=$("$JQ" -cn --arg f "$full" '[$f]') || return 1
    else
        parm='[]'
    fi
    package_call source-refresh "$parm"
}
