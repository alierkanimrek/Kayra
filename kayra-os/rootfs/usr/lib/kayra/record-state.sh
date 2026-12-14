#!/bin/bash
#
# record-state.sh - Shared state helpers for Kayra screen recording
# (source it; do not execute it).
#
# The state lives in the user runtime directory, not in the settings file:
#   ${XDG_RUNTIME_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}}/kayra-record/
#
# Files:
#   pid    PID of the running wf-recorder process
#   path   Output file of the running recording
#   lock   flock file used by kayra-record.sh to serialize toggles
#
# The PID is written last, so it is the commit marker. A state with a PID but
# without a matching wf-recorder command line is treated as stale.
#
# Functions:
#   record_pid_alive <pid> [path]   Return 0 when the PID is wf-recorder and,
#                                   when path is given, it records that file.
#   record_read_state               Print "pid<TAB>path" for a live recording.
#   record_write_state <pid> <path> Write the state (pid is written last).
#   record_clear_state              Remove the PID and path files.
#
# Used commands: tr, mkdir, chmod, rm
#

RECORD_RUN_DIR="${XDG_RUNTIME_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}}/kayra-record"
RECORD_PID_FILE="$RECORD_RUN_DIR/pid"
RECORD_PATH_FILE="$RECORD_RUN_DIR/path"
RECORD_LOCK_FILE="$RECORD_RUN_DIR/lock"

# record_pid_alive <pid> [path]
# Returns 0 when pid is a live wf-recorder process. When path is given the
# process command line must contain that exact path as well, so a reused PID
# cannot stop an unrelated recording.
record_pid_alive() {
    local pid="${1:-}" path="${2:-}" cmd

    [[ $pid =~ ^[0-9]+$ ]] || return 1
    [[ -r /proc/$pid/cmdline ]] || return 1

    cmd=$(tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null) || return 1
    [[ $cmd == *wf-recorder* ]] || return 1
    [[ -z $path || $cmd == *"$path"* ]] || return 1

    return 0
}

# record_read_state
# Prints "pid<TAB>path" when a live recording is found. Returns non-zero when
# the state is missing or stale.
record_read_state() {
    local pid path

    [[ -r $RECORD_PID_FILE ]] || return 1
    IFS= read -r pid < "$RECORD_PID_FILE" || return 1
    [[ $pid =~ ^[0-9]+$ ]] || return 1

    path=""
    if [[ -r $RECORD_PATH_FILE ]]; then
        IFS= read -r path < "$RECORD_PATH_FILE" || path=""
    fi

    record_pid_alive "$pid" "$path" || return 1
    printf '%s\t%s\n' "$pid" "$path"
}

# record_write_state <pid> <path>
# Writes the path first and the PID last, so the PID file is the commit marker.
record_write_state() {
    local pid="${1:-}" path="${2:-}"

    [[ $pid =~ ^[0-9]+$ ]] || return 1

    mkdir -p -- "$RECORD_RUN_DIR" || return 1
    chmod 0700 -- "$RECORD_RUN_DIR" 2>/dev/null || true

    printf '%s\n' "$path" > "$RECORD_PATH_FILE" || return 1
    chmod 0600 -- "$RECORD_PATH_FILE" 2>/dev/null || true

    if ! printf '%s\n' "$pid" > "$RECORD_PID_FILE"; then
        rm -f -- "$RECORD_PATH_FILE"
        return 1
    fi
    chmod 0600 -- "$RECORD_PID_FILE" 2>/dev/null || true

    return 0
}

# record_clear_state
# Removes the PID and output path. The lock file is intentionally kept.
record_clear_state() {
    rm -f -- "$RECORD_PID_FILE" "$RECORD_PATH_FILE"
}
