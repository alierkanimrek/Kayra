#!/usr/bin/env bash
#
# kayra-record.sh - Screen recording helper for Sway.
#
# Starts or stops a full-screen recording with wf-recorder. The output file is
# written to $KAYRA_SCREEN_RECORD_DIR (default: the XDG Videos directory),
# using an MP4 file named record-YYYY-MM-DD_HH-MM-SS.mp4.
#
# There is deliberately no notification when the recording starts: the Waybar
# record icon is the feedback. A notification is shown when the recording ends
# and when an error occurs. The end notification contains the output path.
#
# The toggle is serialized with flock. single_instance.sh is not used because
# it kills child processes, which would leave a recording unfinished.
#
# Usage:
#   kayra-record.sh [toggle]
#
# Commands used: wf-recorder, setsid, flock, date, mkdir, kill, sleep, rm,
#                awk, command
# Used libraries: klog.sh, i18n.sh, notify.sh, record-state.sh, xdg-dirs.sh
#

set -uo pipefail
export LC_ALL=C.UTF-8

# Recordings may contain private information. Keep them private by default.
umask 077

source /usr/local/lib/kayra/record-state.sh
source /usr/local/lib/kayra/klog.sh
source /usr/local/lib/kayra/i18n.sh
source /usr/local/lib/kayra/notify.sh
source /usr/local/lib/kayra/xdg-dirs.sh
declare -n MSG=i18n_RECORD

# Symbols Nerd Font Mono "videocam" glyph for the end/error notifications.
export NOTIFY_ICON=$(printf '%b' '\U000F0EC2')

OUT_DIR=${KAYRA_SCREEN_RECORD_DIR:-"$(xdg_dir VIDEOS)"}
case "$OUT_DIR" in
    /*) ;;
    *) OUT_DIR="${HOME:-}/$OUT_DIR" ;;
esac

LOG_DIR="${HOME:-}/.local/var/log"
LOG_FILE="$LOG_DIR/wf-recorder.log"

# Print a new and unique MP4 path in OUT_DIR.
new_file() {
    local stamp base candidate n=0

    stamp=$(date '+%Y-%m-%d_%H-%M-%S')
    base="$OUT_DIR/record-$stamp"
    candidate="$base.mp4"

    while [[ -e $candidate ]]; do
        n=$((n + 1))
        candidate="$base-$n.mp4"
    done

    printf '%s' "$candidate"
}

# Return success only for a live process, not for a zombie child that has not
# been reaped yet.
pid_running() {
    local pid="${1:-}" state

    [[ $pid =~ ^[0-9]+$ ]] || return 1
    [[ -r /proc/$pid/stat ]] || return 1
    state=$(awk '{print $3}' "/proc/$pid/stat" 2>/dev/null) || return 1
    [[ $state != Z ]]
}

# Report a start/stop failure with a localized message and an English log line.
fail_recording() {
    local message=$1 log_message=$2
    log ERROR "$log_message"
    notify_error "${MSG[NOTIFY_TITLE]}" "$message"
    return 1
}

start_recording() {
    local file pid

    if ! command -v wf-recorder >/dev/null 2>&1; then
        fail_recording \
            "$(i18n_template "${MSG[START_FAILED]}" "PATH=$OUT_DIR")" \
            "wf-recorder not found"
        return 1
    fi

    if ! mkdir -p -- "$OUT_DIR"; then
        fail_recording \
            "$(i18n_template "${MSG[DIR_FAILED]}" "PATH=$OUT_DIR")" \
            "Cannot create recording directory: $OUT_DIR"
        return 1
    fi

    if ! mkdir -p -- "$LOG_DIR" 2>/dev/null; then
        LOG_FILE=/dev/null
    fi

    file=$(new_file)
    record_clear_state

    # The recording must survive the Sway exec shell. The lock descriptor is
    # closed for the child, otherwise the toggle lock would stay held until
    # the recording stops.
    setsid wf-recorder -f "$file" </dev/null >>"$LOG_FILE" 2>&1 9>&- &
    pid=$!

    # Catch an immediate encoder/display failure before the icon is published.
    sleep 0.5
    if ! pid_running "$pid"; then
        rm -f -- "$file"
        fail_recording \
            "$(i18n_template "${MSG[START_FAILED]}" "PATH=$file")" \
            "wf-recorder exited during startup: $file"
        return 1
    fi

    if ! record_write_state "$pid" "$file"; then
        kill -INT "$pid" 2>/dev/null || true
        wait "$pid" 2>/dev/null || true
        rm -f -- "$file"
        fail_recording \
            "$(i18n_template "${MSG[START_FAILED]}" "PATH=$file")" \
            "Cannot write recording state: $RECORD_RUN_DIR"
        return 1
    fi

    log INFO "Recording started: $file (pid $pid)"
    return 0
}

stop_recording() {
    local state pid file i

    if ! state=$(record_read_state); then
        log WARN "No active recording found"
        return 0
    fi

    IFS=$'\t' read -r pid file <<<"$state"

    if ! kill -INT "$pid" 2>/dev/null; then
        log WARN "wf-recorder was already gone: $pid"
    fi

    # wf-recorder finalizes the MP4 on SIGINT. Give it up to ten seconds.
    for ((i = 0; i < 100; i++)); do
        pid_running "$pid" || break
        sleep 0.1
    done

    if pid_running "$pid"; then
        log WARN "wf-recorder ignored SIGINT; sending SIGTERM: $pid"
        kill -TERM "$pid" 2>/dev/null || true
        for ((i = 0; i < 20; i++)); do
            pid_running "$pid" || break
            sleep 0.1
        done
    fi

    if pid_running "$pid"; then
        fail_recording \
            "$(i18n_template "${MSG[STOP_FAILED]}" "PATH=$file")" \
            "wf-recorder is still running after SIGTERM: $file"
        return 1
    fi

    if [[ -s $file ]]; then
        record_clear_state
        log INFO "Recording saved: $file"
        notify_ok "${MSG[NOTIFY_TITLE]}" \
            "$(i18n_template "${MSG[SAVED]}" "PATH=$file")"
        return 0
    fi

    record_clear_state
    fail_recording \
        "$(i18n_template "${MSG[STOP_FAILED]}" "PATH=$file")" \
        "Recording file is missing or empty: $file"
    return 1
}

toggle_recording() {
    local state

    mkdir -p -- "$RECORD_RUN_DIR" || {
        fail_recording \
            "$(i18n_template "${MSG[DIR_FAILED]}" "PATH=$RECORD_RUN_DIR")" \
            "Cannot create recording state directory: $RECORD_RUN_DIR"
        return 1
    }
    chmod 0700 -- "$RECORD_RUN_DIR" 2>/dev/null || true

    # Serialize rapid key presses. The lock is released by the kernel when the
    # script exits; the wf-recorder child does not inherit the descriptor.
    exec 9>"$RECORD_LOCK_FILE" || {
        log ERROR "Cannot open recording lock: $RECORD_LOCK_FILE"
        return 1
    }
    flock -n 9 || return 0

    if state=$(record_read_state); then
        stop_recording
    else
        start_recording
    fi
}

case "${1:-toggle}" in
    toggle)
        toggle_recording
        ;;
    *)
        log ERROR "Invalid recording mode: ${1:-<empty>}"
        notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[USAGE]}"
        exit 2
        ;;
esac
