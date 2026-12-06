#!/usr/bin/env bash
#
# klog.sh - Kayra OS logging library (source it; do not execute it).
#
# Adds log() to the caller's shell: it appends the message to
#   ~/.local/var/log/kayra.log  as  "<date> [<script>] [<LEVEL>] <message>"
# and echoes the message to stdout.
#
# Usage in a script:
#   source /usr/local/lib/kayra/klog.sh
#   log INFO "Something happened"      # levels: DEBUG INFO WARN|ERROR
#
# * The log level is read from settings-conf.sh (log_level=, default INFO);
#   messages below that level are dropped.
# * The script name in the log line is $0; set KLOG_SCRIPT to override it.
# * Also defines lvl(), which maps a level name to a numeric weight
#   (DEBUG=0, INFO=1, WARN=2, ERROR=3).
#
# Rotation:
#   rotate [file] [max-bytes] [keep]
#   Rotates file once when it reaches max-bytes and keeps keep old files.
#   Defaults: ~/.local/var/log/kayra.log, 1048576 bytes, 5 files.
#   log() does not call it; kayra-session calls it at session start.
#
# Used commands: date, basename, mkdir, touch, stat, mv
#

. /usr/local/lib/kayra/settings-conf.sh 2>/dev/null || true

lvl() {
    case "$1" in
        DEBUG) echo 0 ;; INFO) echo 1 ;; WARN|WARNING) echo 2 ;; ERROR) echo 3 ;; *) echo 1 ;;
    esac
}

rotate() {  # rotate [file] [max-bytes] [keep]
    local home=${HOME:-}
    local file=${1:-}
    local max=${2:-1048576}
    local keep=${3:-5}
    local size i

    [ -n "$home" ] || return 0
    [ -n "$file" ] || file="$home/.local/var/log/kayra.log"

    case "$max" in ''|*[!0-9]*) return 0 ;; esac
    case "$keep" in ''|*[!0-9]*) return 0 ;; esac
    if [ "$max" -lt 1 ] || [ "$keep" -lt 1 ]; then
        return 0
    fi
    [ -f "$file" ] || return 0

    size=$(stat -c %s "$file" 2>/dev/null) || return 0
    case "$size" in ''|*[!0-9]*) return 0 ;; esac
    [ "$size" -ge "$max" ] || return 0

    i=$keep
    while [ "$i" -gt 1 ]; do
        if [ -f "$file.$((i - 1))" ]; then
            mv -f "$file.$((i - 1))" "$file.$i" 2>/dev/null || true
        fi
        i=$((i - 1))
    done
    mv -f "$file" "$file.1" 2>/dev/null || return 0
    : > "$file" 2>/dev/null || true
}

log() {
    local lvl="$1"
    shift
    local msg="$*"
    local script="${KLOG_SCRIPT:-$(basename "$0")}"
    local conf_level=$(conf_get log_level 2>/dev/null | tr '[:lower:]' '[:upper:]')
    [ -z "$conf_level" ] && conf_level="INFO"
    [ "$(lvl "$lvl")" -lt "$(lvl "$conf_level")" ] && return 0
    mkdir -p "$HOME/.local/var/log" 2>/dev/null || true
    touch "$HOME/.local/var/log/kayra.log" >/dev/null 2>&1
    printf '%s [%s] [%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$script" "$lvl" "$msg" >> "$HOME/.local/var/log/kayra.log"
    printf '%s\n' "$msg"
}
