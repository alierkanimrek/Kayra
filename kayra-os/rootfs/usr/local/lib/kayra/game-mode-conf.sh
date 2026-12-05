#!/usr/bin/env bash
#
# game-mode-conf.sh - Kayra OS game mode settings and runtime state helper
#                     (source it; do not execute).
#
# The game mode is intentionally separate from the Sway output fragment:
#   ~/.config/kayra/game-mode.conf   per-output game profiles (persistent)
#   $XDG_RUNTIME_DIR/kayra-game-mode-<uid>/state
#                                    current temporary game mode state
#   $XDG_RUNTIME_DIR/kayra-game-mode-<uid>/lock
#                                    serializes toggle / launcher changes
#
# The persistent file never changes ~/.config/sway/output.conf. The launcher
# applies the profile with swaymsg and restores the previous values when the
# game exits.
#
# API
#   gm_valid_output <name>
#   gm_valid_profile <profile>
#   gm_ensure_config
#   gm_get <key>
#   gm_set <key> <value>
#   gm_profile_get <output>             effective profile for the output
#   gm_profile_set <output> <profile>
#   gm_focused_output
#   gm_read_values <output>             sets GM_CUR_SYNC, GM_CUR_TEARING,
#                                       GM_CUR_MRT, GM_CUR_VRR
#   gm_vrr_supported <output>
#   gm_snapshot_output <output>         sets GM_OLD_SYNC, GM_OLD_TEARING,
#                                       GM_OLD_MRT, GM_VRR_SUPPORTED
#   gm_apply_profile <output> <profile> sets GM_APPLIED_PROFILE
#   gm_restore_values <output> <sync> <tearing> <mrt>
#   gm_restore_state
#   gm_state_active
#   gm_state_get <key>
#   gm_state_write <owner> <pid> <output> <profile> <sync> <tearing> <mrt>
#   gm_state_update_profile <profile>
#   gm_state_clear
#   gm_recover_stale_state
#
# Profiles:
#   auto     VRR is supported -> smooth, otherwise off
#   smooth   adaptive_sync on,  allow_tearing no
#   tearing  adaptive_sync off, allow_tearing yes, max_render_time off
#   off      adaptive_sync off, allow_tearing no
#
# Used commands: swaymsg, jq, awk, grep, sed, mktemp, mv, chmod, mkdir.
#

GM_CONFIG_FILE="${XDG_CONFIG_HOME:-${HOME:-}/.config}/kayra/game-mode.conf"
GM_RUNTIME_BASE="${XDG_RUNTIME_DIR:-${TMPDIR:-/tmp}}"
GM_STATE_DIR="$GM_RUNTIME_BASE/kayra-game-mode-${UID:-$(id -u)}"
GM_STATE_FILE="$GM_STATE_DIR/state"
GM_LOCK_FILE="$GM_STATE_DIR/lock"

GM_OLD_SYNC=""
GM_OLD_TEARING=""
GM_OLD_MRT=""
GM_VRR_SUPPORTED=0
GM_APPLIED_PROFILE=""

GM_CUR_SYNC=""
GM_CUR_TEARING=""
GM_CUR_MRT=""
GM_CUR_VRR=0

# gm_valid_output <name>
# Sway output names are connector names. Reject anything that could be used
# as a second sway command.
gm_valid_output() {
    [[ ${1:-} =~ ^[A-Za-z0-9_.-]+$ ]]
}

# gm_valid_profile <profile>
gm_valid_profile() {
    case "${1:-}" in
        auto|smooth|tearing|off) return 0 ;;
    esac
    return 1
}

# gm_valid_key <key>
gm_valid_key() {
    [[ ${1:-} =~ ^[A-Za-z_][A-Za-z0-9_.-]*$ ]]
}

# gm_ensure_config
# Creates the persistent game mode file with its header when it is missing.
gm_ensure_config() {
    local dir
    dir=$(dirname -- "$GM_CONFIG_FILE")
    mkdir -p -- "$dir" 2>/dev/null || return 1
    [ -f "$GM_CONFIG_FILE" ] && return 0
    {
        printf '%s\n' \
            '# Kayra game mode profiles.' \
            '# Managed by kayra-game-mode-menu.sh; Sway does not read this file.' \
            '# Profiles: auto, smooth, tearing, off.' \
            '# The launcher applies these settings temporarily; output.conf is untouched.'
        printf 'default_profile="auto"\n'
    } >"$GM_CONFIG_FILE" 2>/dev/null || return 1
    chmod 0644 -- "$GM_CONFIG_FILE" 2>/dev/null || true
    return 0
}

# gm_get <key>
# Prints the value of a key from the game mode file.
gm_get() {
    local key=${1:-}
    gm_valid_key "$key" || return 1
    [ -f "$GM_CONFIG_FILE" ] || return 1
    grep "^${key}=" "$GM_CONFIG_FILE" 2>/dev/null | head -n1 |
        cut -d'=' -f2- | sed 's/^"//;s/"$//'
}

# gm_set <key> <value>
# Atomically updates one key in the game mode file.
gm_set() {
    local key=${1:-} value=${2:-} tmp
    gm_valid_key "$key" || return 1
    gm_ensure_config || return 1

    value=${value//$'\r'/}
    value=${value//$'\n'/}

    tmp=$(mktemp "$GM_CONFIG_FILE.XXXXXX") || return 1
    if awk -v k="$key" -v v="$value" '
        index($0, k "=") == 1 { print k "=\"" v "\""; found = 1; next }
        { print }
        END { if (!found) print k "=\"" v "\"" }
    ' "$GM_CONFIG_FILE" >"$tmp"; then
        chmod 0644 -- "$tmp" 2>/dev/null || true
        mv -f -- "$tmp" "$GM_CONFIG_FILE" || { rm -f -- "$tmp"; return 1; }
    else
        rm -f -- "$tmp"
        return 1
    fi
    return 0
}

# gm_profile_get <output>
# Prints the profile configured for the output, falling back to
# default_profile and finally to auto.
gm_profile_get() {
    local output=${1:-} profile default
    gm_valid_output "$output" || return 1

    profile=$(gm_get "output_$output" 2>/dev/null || true)
    if [ -z "$profile" ]; then
        default=$(gm_get default_profile 2>/dev/null || true)
        profile=${default:-auto}
    fi
    gm_valid_profile "$profile" || profile=auto
    printf '%s\n' "$profile"
}

# gm_profile_set <output> <profile>
gm_profile_set() {
    local output=${1:-} profile=${2:-}
    gm_valid_output "$output" || return 1
    gm_valid_profile "$profile" || return 1
    gm_set "output_$output" "$profile"
}

# gm_focused_output
gm_focused_output() {
    swaymsg -t get_workspaces -r 2>/dev/null |
        jq -r '.[] | select(.focused) | .output' 2>/dev/null |
        head -n1
}

# gm_vrr_supported <output>
gm_vrr_supported() {
    local output=${1:-} json
    gm_valid_output "$output" || return 1
    json=$(swaymsg -t get_outputs -r 2>/dev/null) || return 1
    jq -e --arg n "$output" '
        .[] | select(.name == $n) | .features.adaptive_sync == true
    ' <<<"$json" >/dev/null 2>&1
}

# gm_read_values <output>
# Reads the live output values into GM_CUR_* and GM_CUR_VRR. Returns 1 when
# the output is not active or cannot be found.
gm_read_values() {
    local output=${1:-} json line active sync tearing mrt vrr
    gm_valid_output "$output" || return 1

    json=$(swaymsg -t get_outputs -r 2>/dev/null) || return 1
    line=$(jq -r --arg n "$output" '
        .[] | select(.name == $n) |
        [ (.active | tostring),
          (if .adaptive_sync_status == "enabled" then "on" else "off" end),
          (if .allow_tearing then "yes" else "no" end),
          (if ((.max_render_time // 0) == 0) then "off" else (.max_render_time | tostring) end),
          (if (.features.adaptive_sync // false) then "1" else "0" end)
        ] | @tsv
    ' <<<"$json" 2>/dev/null | head -n1)

    [ -n "$line" ] || return 1
    IFS=$'\t' read -r active sync tearing mrt vrr <<<"$line"
    [ "$active" = "true" ] || return 1

    GM_CUR_SYNC=${sync:-off}
    GM_CUR_TEARING=${tearing:-no}
    GM_CUR_MRT=${mrt:-off}
    GM_CUR_VRR=${vrr:-0}
    return 0
}

# gm_snapshot_output <output>
# Reads the current values into GM_OLD_* and GM_VRR_SUPPORTED. Returns 1
# when the output is not active or cannot be found.
gm_snapshot_output() {
    local output=${1:-}
    gm_read_values "$output" || return 1
    GM_OLD_SYNC=$GM_CUR_SYNC
    GM_OLD_TEARING=$GM_CUR_TEARING
    GM_OLD_MRT=$GM_CUR_MRT
    GM_VRR_SUPPORTED=$GM_CUR_VRR
    return 0
}

# gm_restore_values <output> <sync> <tearing> <mrt>
# Applies a previously captured snapshot. Only values that differ from the
# live output are sent, so a no-op restore does not trigger needless output
# events (which can disturb Waybar layer surfaces on some Sway versions).
gm_restore_values() {
    local output=${1:-} sync=${2:-off} tearing=${3:-no} mrt=${4:-off}
    local rc=0 can_read=0
    gm_valid_output "$output" || return 1

    gm_read_values "$output" && can_read=1

    if [ "$can_read" -eq 0 ] || [ "$GM_CUR_SYNC" != "$sync" ]; then
        swaymsg output "$output" adaptive_sync "$sync" >/dev/null 2>&1 || rc=1
    fi
    if [ "$can_read" -eq 0 ] || [ "$GM_CUR_TEARING" != "$tearing" ]; then
        swaymsg output "$output" allow_tearing "$tearing" >/dev/null 2>&1 || rc=1
    fi
    if [ -n "$mrt" ] && { [ "$can_read" -eq 0 ] || [ "$GM_CUR_MRT" != "$mrt" ]; }; then
        swaymsg output "$output" max_render_time "$mrt" >/dev/null 2>&1 || rc=1
    fi
    return "$rc"
}

# gm_apply_profile <output> <profile>
# Applies a profile live. Sets GM_APPLIED_PROFILE to the effective profile.
gm_apply_profile() {
    local output=${1:-} profile=${2:-}
    local effective="$profile"
    local rc=0
    gm_valid_output "$output" || return 1
    gm_valid_profile "$profile" || return 1

    gm_read_values "$output" || return 1

    if [ "$profile" = "auto" ]; then
        if [ "$GM_CUR_VRR" = "1" ]; then
            effective=smooth
        else
            effective=off
        fi
    fi

    case "$effective" in
        smooth)
            if [ "$GM_CUR_SYNC" != "on" ]; then
                swaymsg output "$output" adaptive_sync on >/dev/null 2>&1 || rc=1
            fi
            if [ "$GM_CUR_TEARING" != "no" ]; then
                swaymsg output "$output" allow_tearing no >/dev/null 2>&1 || rc=1
            fi
            ;;
        tearing)
            if [ "$GM_CUR_SYNC" != "off" ]; then
                swaymsg output "$output" adaptive_sync off >/dev/null 2>&1 || rc=1
            fi
            if [ "$GM_CUR_TEARING" != "yes" ]; then
                swaymsg output "$output" allow_tearing yes >/dev/null 2>&1 || rc=1
            fi
            if [ "$GM_CUR_MRT" != "off" ]; then
                swaymsg output "$output" max_render_time off >/dev/null 2>&1 || rc=1
            fi
            ;;
        off)
            if [ "$GM_CUR_SYNC" != "off" ]; then
                swaymsg output "$output" adaptive_sync off >/dev/null 2>&1 || rc=1
            fi
            if [ "$GM_CUR_TEARING" != "no" ]; then
                swaymsg output "$output" allow_tearing no >/dev/null 2>&1 || rc=1
            fi
            ;;
        *)
            return 1
            ;;
    esac

    GM_APPLIED_PROFILE=$effective
    return "$rc"
}

# gm_state_get <key>
gm_state_get() {
    local key=${1:-}
    [ -f "$GM_STATE_FILE" ] || return 1
    grep "^${key}=" "$GM_STATE_FILE" 2>/dev/null | head -n1 | cut -d'=' -f2-
}

# gm_state_write <owner> <pid> <output> <profile> <sync> <tearing> <mrt>
gm_state_write() {
    local owner=${1:-} pid=${2:-} output=${3:-} profile=${4:-} \
        sync=${5:-off} tearing=${6:-no} mrt=${7:-off} tmp
    mkdir -p -- "$GM_STATE_DIR" 2>/dev/null || return 1
    chmod 0700 -- "$GM_STATE_DIR" 2>/dev/null || true

    tmp=$(mktemp "$GM_STATE_DIR/state.XXXXXX") || return 1
    {
        printf 'OWNER=%s\n' "$owner"
        printf 'PID=%s\n' "$pid"
        printf 'OUTPUT=%s\n' "$output"
        printf 'PROFILE=%s\n' "$profile"
        printf 'OLD_ADAPTIVE_SYNC=%s\n' "$sync"
        printf 'OLD_ALLOW_TEARING=%s\n' "$tearing"
        printf 'OLD_MAX_RENDER_TIME=%s\n' "$mrt"
    } >"$tmp" 2>/dev/null || { rm -f -- "$tmp"; return 1; }
    chmod 0600 -- "$tmp" 2>/dev/null || true
    mv -f -- "$tmp" "$GM_STATE_FILE" || { rm -f -- "$tmp"; return 1; }
    return 0
}

# gm_state_update_profile <profile>
# Rewrites only the PROFILE field, keeping the captured old values.
gm_state_update_profile() {
    local profile=${1:-} owner pid output sync tearing mrt
    gm_valid_profile "$profile" || return 1
    [ -f "$GM_STATE_FILE" ] || return 1

    owner=$(gm_state_get OWNER)
    pid=$(gm_state_get PID)
    output=$(gm_state_get OUTPUT)
    sync=$(gm_state_get OLD_ADAPTIVE_SYNC)
    tearing=$(gm_state_get OLD_ALLOW_TEARING)
    mrt=$(gm_state_get OLD_MAX_RENDER_TIME)
    gm_state_write "$owner" "$pid" "$output" "$profile" \
        "${sync:-off}" "${tearing:-no}" "${mrt:-off}"
}

# gm_pid_matches <pid> <needle>
gm_pid_matches() {
    local pid=${1:-} needle=${2:-}
    [ -n "$pid" ] && [ -r "/proc/$pid/cmdline" ] || return 1
    tr '\0' ' ' <"/proc/$pid/cmdline" 2>/dev/null | grep -qF -- "$needle"
}

# gm_state_active
# A toggle-owned state stays active until it is turned off. A launcher-owned
# state is active only while its launcher process is alive.
gm_state_active() {
    local owner pid
    [ -f "$GM_STATE_FILE" ] || return 1
    owner=$(gm_state_get OWNER)
    case "$owner" in
        toggle)
            return 0
            ;;
        game-run)
            pid=$(gm_state_get PID)
            gm_pid_matches "$pid" "kayra-game-run" || return 1
            return 0
            ;;
    esac
    return 1
}

# gm_restore_state
gm_restore_state() {
    local output sync tearing mrt
    [ -f "$GM_STATE_FILE" ] || return 1
    output=$(gm_state_get OUTPUT)
    sync=$(gm_state_get OLD_ADAPTIVE_SYNC)
    tearing=$(gm_state_get OLD_ALLOW_TEARING)
    mrt=$(gm_state_get OLD_MAX_RENDER_TIME)
    gm_valid_output "$output" || return 1
    gm_restore_values "$output" "${sync:-off}" "${tearing:-no}" "${mrt:-off}"
}

# gm_state_clear
gm_state_clear() {
    rm -f -- "$GM_STATE_FILE"
}

# gm_recover_stale_state
# Cleans a launcher state whose process died without restoring the output.
# Toggle-owned states are intentional and are left alone.
gm_recover_stale_state() {
    local owner pid
    [ -f "$GM_STATE_FILE" ] || return 0
    owner=$(gm_state_get OWNER)
    [ "$owner" = "game-run" ] || return 0
    pid=$(gm_state_get PID)
    gm_pid_matches "$pid" "kayra-game-run" && return 0

    gm_restore_state >/dev/null 2>&1 || true
    gm_state_clear
}
