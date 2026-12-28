#!/usr/bin/env bash
#
# kayra-action-manager.sh - User-session action manager.
#
# Listens on a private Unix socket and accepts one NDJSON request per
# connection. Each request is handled by kayra-action-request.sh: the manager
# evaluates the action database, runs automatic actions and adds manual
# matches to the live action list used by Waybar and kayra-action-menu.sh.
#
# The manager is a user-session process started by the Sway configuration. It
# is not a root service and relies on the session environment for notifications
# and menus.
#
# Usage: kayra-action-manager.sh   (started by the Sway configuration)
#
# Used commands: socat, mkdir, pkill, sleep, kill, wait
# Used libraries: klog.sh, single-instance.sh, action-lib.sh, kayra-lib.sh

set -uo pipefail
export LC_ALL=C.UTF-8

umask 077
PATH=/usr/bin:/bin

KAYRA_LIB_DIR=${KAYRA_LIB_DIR:-/usr/lib/kayra}
# shellcheck source=/dev/null
. "$KAYRA_LIB_DIR/klog.sh"
# shellcheck source=/dev/null
. "$KAYRA_LIB_DIR/single-instance.sh"
# shellcheck source=/dev/null
. "$KAYRA_LIB_DIR/kayra-lib.sh"
# shellcheck source=/dev/null
. "$KAYRA_LIB_DIR/action-lib.sh"
ACTION_HANDLER=${ACTION_HANDLER:-/usr/bin/kayra-action-request.sh}
export KAYRA_LIB_DIR ACTION_STATE_DIR ACTION_DB ACTION_SYSTEM_SETTINGS ACTION_USER_DB ACTION_OVERRIDES ACTION_USER_SETTINGS ACTION_SOCKET ACTION_SCRIPT_DIR ACTION_USER_SCRIPT_DIR ACTION_HANDLER

single_instance kayra-action-manager

action_state_init || {
    log ERROR "Cannot create the action state directory: $ACTION_STATE_DIR" >&2
    exit 1
}

log INFO "Action manager listening on $ACTION_SOCKET" >&2

while :; do
    if ! wayland_available; then
        log INFO "Wayland session ended; stopping" >&2
        break
    fi

    socat "UNIX-LISTEN:${ACTION_SOCKET},fork,unlink-early,mode=0600" \
        "EXEC:${ACTION_HANDLER},nofork" &
    socat_pid=$!

    while kill -0 "$socat_pid" 2>/dev/null; do
        sleep 2
        if ! wayland_available; then
            kill "$socat_pid" 2>/dev/null || true
            wait "$socat_pid" 2>/dev/null || true
            log INFO "Wayland session ended; stopping" >&2
            exit 0
        fi
    done

    wait "$socat_pid" 2>/dev/null || true
    if ! wayland_available; then
        log INFO "Wayland session ended; stopping" >&2
        break
    fi
    log WARN "Action manager listener exited; restarting" >&2
    sleep 2
done
