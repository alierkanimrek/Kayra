#!/usr/bin/env bash
#
# kayra-waybar-run.sh - Start and supervise Waybar for the Sway session.
#
# Waybar is started by the Sway configuration through exec_always. This
# wrapper keeps the bar alive after an unexpected exit and publishes a
# readiness marker only after Waybar has finished its initial bar setup.
# Theme and animation scripts only send SIGUSR2 when the marker exists, so a
# reload cannot hit Waybar before its signal handlers are installed.
#
# The wrapper exits when the Waybar session or the Wayland connection ends.
# It is guarded by single_instance; a Sway config reload replaces the old
# wrapper and its Waybar child.
#
# Usage: kayra-waybar-run.sh   (started by the Sway configuration)
#
# Used libraries: single-instance.sh, klog.sh, kayra-lib.sh
# Used commands: waybar, mkdir, dirname, rm, grep, sleep, chmod, kill, wait,
#                pkill
#

set -uo pipefail
export LC_ALL=C.UTF-8

source /usr/lib/kayra/single-instance.sh
source /usr/lib/kayra/klog.sh
source /usr/lib/kayra/kayra-lib.sh

LOG_DIR="$HOME/.local/var/log"
LOG_FILE="$LOG_DIR/waybar.log"
WAYBAR_BIN="${WAYBAR_BIN:-/usr/bin/waybar}"
READY_FILE="$(waybar_ready_file)"
STARTUP_TIMEOUT=15
RESTART_DELAY=1

mkdir -p "$LOG_DIR" "$(dirname -- "$READY_FILE")" || {
    log ERROR "cannot create the Waybar runtime or log directory"
    exit 1
}

single_instance kayra-waybar-run

cleanup() {
    rm -f "$READY_FILE"
    _si_cleanup
}
trap cleanup EXIT

# Wait until Waybar has configured at least one bar. The log line appears
# after main() has installed its signal handling and the bar window exists.
wait_ready() {  # wait_ready <pid>
    local pid=$1 ticks=0
    local limit=$((STARTUP_TIMEOUT * 10))

    while kill -0 "$pid" 2>/dev/null; do
        if grep -q 'Bar configured' "$LOG_FILE" 2>/dev/null; then
            return 0
        fi
        if (( ticks >= limit )); then
            # Waybar can stay alive without an output (for example a closed
            # lid); it is initialized by now even without a "Bar configured"
            # line.
            return 0
        fi
        sleep 0.1
        ticks=$((ticks + 1))
    done
    return 1
}

# Remove a Waybar left over from an earlier session or manual launch.
pkill -x waybar 2>/dev/null || true

while :; do
    if ! wayland_available; then
        log INFO "Wayland session ended; stopping Waybar"
        break
    fi

    rm -f "$READY_FILE"
    : >"$LOG_FILE" 2>/dev/null || true
    "$WAYBAR_BIN" >>"$LOG_FILE" 2>&1 &
    waybar_pid=$!

    if wait_ready "$waybar_pid"; then
        : >"$READY_FILE" 2>/dev/null || true
        chmod 0644 "$READY_FILE" 2>/dev/null || true
        log INFO "Waybar ready"
    fi

    wait "$waybar_pid"
    rc=$?
    rm -f "$READY_FILE"

    if ! wayland_available; then
        log INFO "Wayland session ended; stopping Waybar"
        break
    fi

    log WARN "Waybar exited (status $rc); restarting"
    sleep "$RESTART_DELAY"
done
