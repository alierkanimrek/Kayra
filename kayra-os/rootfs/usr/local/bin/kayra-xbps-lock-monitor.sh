#!/usr/bin/env bash
#
# kayra-xbps-lock-monitor.sh - Waybar module for package operations.
#
# Reads the state published by kayra-package-services and the native XBPS lock.
# A Kayra job shows its phase/package; a command started by hand shows the
# holder's command line. There is no /tmp status file anymore.
#
# Used commands: jq, lslocks, awk, sleep, cat
#
# Usage: kayra-xbps-lock-monitor.sh   (executed by the waybar module)

source /usr/local/lib/kayra/single-instance.sh
single_instance

export LC_ALL=C.UTF-8
set -uo pipefail

source /usr/local/lib/kayra/i18n.sh
declare -n MSG=i18n_XBPS_MANAGER

source /usr/local/lib/kayra/kayra-xbps-lock.sh

ICON=$(printf '%b' '\U000E897')
STATE_FILE=${STATE_FILE:-/run/kayra-package-services/state.json}
IDLE_INTERVAL=2
BUSY_INTERVAL=1

command -v jq >/dev/null || { echo "jq not found" >&2; exit 1; }

emit() {
    jq -cn --arg text "$1" --arg tooltip "$2" --arg class "$3" \
        '{text: $text, tooltip: $tooltip, class: $class}'
}

lock_holder_pid() {
    lslocks -n -o PID,PATH 2>/dev/null |
        awk -v f="$XBPS_NATIVE_LOCK" '$2 == f { print $1; exit }'
}

phase_text() {  # phase_text <phase> [pkg]
    local phase=${1:-} pkg=${2:-}

    case "$phase" in
        planning)           printf '%s' "${MSG[PHASE_PLANNING]}" ;;
        source_download)    printf '%s' "${MSG[PHASE_SOURCE_DOWNLOAD]}" ;;
        bootstrap)          printf '%s' "${MSG[PHASE_BOOTSTRAP]}" ;;
        bootstrap_update)   printf '%s' "${MSG[PHASE_BOOTSTRAP_UPDATE]}" ;;
        source_refresh)     printf '%s' "${MSG[PHASE_SOURCE_REFRESH]}" ;;
        building)
            if [[ -n "$pkg" ]]; then
                i18n_template "${MSG[PHASE_BUILDING]}" PACKAGE="$pkg"
            else
                printf '%s' "${MSG[PHASE_BUILDING_GENERIC]}"
            fi
            ;;
        installing)
            if [[ -n "$pkg" ]]; then
                i18n_template "${MSG[PHASE_INSTALLING]}" PACKAGE="$pkg"
            else
                printf '%s' "${MSG[PHASE_INSTALLING_GENERIC]}"
            fi
            ;;
        removing)
            if [[ -n "$pkg" ]]; then
                i18n_template "${MSG[PHASE_REMOVING]}" PACKAGE="$pkg"
            else
                printf '%s' "${MSG[PHASE_REMOVING_GENERIC]}"
            fi
            ;;
        configuring)
            if [[ -n "$pkg" ]]; then
                i18n_template "${MSG[PHASE_CONFIGURING]}" PACKAGE="$pkg"
            else
                printf '%s' "${MSG[PHASE_CONFIGURING_GENERIC]}"
            fi
            ;;
        refresh)            printf '%s' "${MSG[PHASE_REFRESH]}" ;;
        catalog)            printf '%s' "${MSG[PHASE_CATALOG]}" ;;
        downloading)        printf '%s' "${MSG[PHASE_DOWNLOADING]}" ;;
        cleaning)           printf '%s' "${MSG[PHASE_CLEANING]}" ;;
        checking)           printf '%s' "${MSG[PHASE_CHECKING]}" ;;
        reading)            printf '%s' "${MSG[PHASE_READING]}" ;;
        *) return 1 ;;
    esac
}

current_state() {
    local state job phase msg pkg translated pid cmd
    local -a args=()

    if [[ -r "$STATE_FILE" ]]; then
        state=$(jq -r '.state // "idle"' "$STATE_FILE" 2>/dev/null)
        if [[ "$state" == "running" ]]; then
            job=$(jq -r '.job // ""' "$STATE_FILE" 2>/dev/null)
            phase=$(jq -r '.phase // ""' "$STATE_FILE" 2>/dev/null)
            msg=$(jq -r '.message // ""' "$STATE_FILE" 2>/dev/null)
            pkg=$(jq -r '.data.pkg // ""' "$STATE_FILE" 2>/dev/null)
            translated=$(phase_text "$phase" "$pkg" 2>/dev/null || true)
            [[ -n "$translated" ]] && msg=$translated
            [[ -n "$msg" ]] || msg="$phase"
            [[ -n "$msg" ]] || msg="$job"
            printf 'present\t%s\t%s' "$ICON" "$msg"
            return
        fi
    fi

    if xbps_busy; then
        pid=$(lock_holder_pid)
        cmd=""
        if [[ -n "$pid" && -r "/proc/$pid/cmdline" ]]; then
            mapfile -d '' -t args < "/proc/$pid/cmdline"
            cmd="${args[*]}"
        fi
        printf 'present\t%s\t%s' "$ICON" "${cmd:-${MSG[LOCK_MSG]}}"
        return
    fi

    printf 'absent\t\t'
}

last_state=$(current_state)
IFS=$'\t' read -r class text tooltip <<<"$last_state"
emit "$text" "$tooltip" "$class"

while :; do
    case "$last_state" in
        present*) sleep "$BUSY_INTERVAL" ;;
        *)        sleep "$IDLE_INTERVAL" ;;
    esac

    state=$(current_state)
    [[ "$state" == "$last_state" ]] && continue
    last_state=$state
    IFS=$'\t' read -r class text tooltip <<<"$state"
    emit "$text" "$tooltip" "$class"
done
