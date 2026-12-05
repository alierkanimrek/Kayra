#!/usr/bin/env bash
#
# kayra-display-settings.sh - Configure and persist the sway outputs.
#
# Lists the sway outputs (including disabled ones), then offers the available
# modes (resolution@refresh), scales and the enable/disable action of the
# selected output. A change is applied live with swaymsg and written to
# ~/.config/sway/output.conf, which is included from the sway configuration,
# so it survives a reload and the next login.
#
# Usage: kayra-display-settings.sh [fuzzel parameters...]
#
# Used libraries: i18n.sh, klog.sh, notify.sh.
# Used commands: swaymsg, jq, fuzzel, pkill, awk, grep, cat, mktemp, mv,
#                chmod, kayra-game-mode-menu.sh.
#
set -uo pipefail
export LC_ALL=C.UTF-8

source /usr/local/lib/kayra/i18n.sh
declare -n MSG=i18n_DISPLAY_SETTINGS

source /usr/local/lib/kayra/klog.sh
source /usr/local/lib/kayra/notify.sh

# Monitor icon (Material Symbols codepoint).
ICON=$(printf '%b' '\U000E30C')

OUTPUT_CONF="${HOME:-}/.config/sway/output.conf"
SWAY_CONFIG="${HOME:-}/.config/sway/config"
INCLUDE_LINE='include ~/.config/sway/output.conf'

command -v swaymsg >/dev/null 2>&1 || {
    log ERROR "Required command not found: swaymsg"
    notify_error "${MSG[NOTIFY_TITLE]}" \
        "$(i18n_template "${MSG[MSG_MISSING_CMD]}" CMD="swaymsg")"
    exit 1
}

# valid_output_name <name>
# Sway output names are connector names; reject anything that could inject a
# second directive into the sway configuration.
valid_output_name() {
    [[ ${1:-} =~ ^[A-Za-z0-9_.-]+$ ]]
}

# valid_mode <mode>
valid_mode() {
    [[ ${1:-} =~ ^[0-9]+x[0-9]+@[0-9]+(\.[0-9]+)?Hz$ ]]
}

# valid_scale <scale>
valid_scale() {
    [[ ${1:-} =~ ^[0-9]+(\.[0-9]+)?$ ]] || return 1
    awk -v s="$1" 'BEGIN { exit !(s > 0) }'
}

# ensure_output_conf
# Creates the managed output fragment with a header when it is missing.
ensure_output_conf() {
    [ -n "${HOME:-}" ] || return 1
    mkdir -p "$(dirname -- "$OUTPUT_CONF")" || return 1
    [ -f "$OUTPUT_CONF" ] && return 0
    printf '%s\n' \
        '# Output settings selected from the display menu.' \
        '#' \
        '# Managed by kayra-display-settings.sh; manual edits are overwritten' \
        '# when a display setting changes. One block per output is kept.' \
        >"$OUTPUT_CONF" || return 1
    chmod 0644 -- "$OUTPUT_CONF" 2>/dev/null || true
    return 0
}

# ensure_output_include
# Adds the output.conf include to the sway config when it is missing.
ensure_output_include() {
    [ -n "${HOME:-}" ] || return 1
    [ -f "$SWAY_CONFIG" ] || return 1
    grep -qxF -- "$INCLUDE_LINE" "$SWAY_CONFIG" && return 0
    printf '\n# Managed display settings (kayra-display-settings.sh)\n%s\n' \
        "$INCLUDE_LINE" >>"$SWAY_CONFIG" || return 1
    return 0
}

# block_key <name> <key>
# Prints the value of a key from the persisted block of the output.
block_key() {
    local name="$1" key="$2"
    [ -r "$OUTPUT_CONF" ] || return 1
    awk -v n="$name" -v k="$key" '
        $1 == "output" && $2 == n && $3 == "{" { in_block = 1; next }
        in_block && $1 == "}" { exit }
        in_block && $1 == k { print $2; exit }
    ' "$OUTPUT_CONF"
}

# write_output_block <name> <mode> <scale> <disabled>
# Updates the managed block of the output and preserves every unmanaged line
# in it: position, transform, adaptive_sync, allow_tearing, max_render_time,
# bg, comments and blank lines all survive a mode or scale change.
#
# The managed keys are mode, scale and disable. A missing mode or scale keeps
# the caller's empty value and removes that line; the value "1" as disabled
# adds a disable line, any other value removes it. The file is replaced
# atomically and every other output block is left untouched.
write_output_block() {
    local name="$1" mode="$2" scale="$3" disabled="$4"
    local dir tmp body

    [ -n "${HOME:-}" ] || return 1
    dir=$(dirname -- "$OUTPUT_CONF")
    mkdir -p -- "$dir" || return 1
    [ -f "$OUTPUT_CONF" ] || : >"$OUTPUT_CONF" || return 1

    tmp=$(mktemp "$OUTPUT_CONF.XXXXXX") || return 1
    body=$(mktemp "$OUTPUT_CONF.body.XXXXXX") || {
        rm -f -- "$tmp"
        return 1
    }

    awk -v n="$name" -v body="$body" '
        $1 == "output" && $2 == n && $3 == "{" { in_block = 1; next }
        in_block && $1 == "}" { in_block = 0; next }
        in_block {
            if ($1 == "mode" || $1 == "scale" || $1 == "disable") next
            print > body
            next
        }
        $1 == "output" && $2 == n { next }
        { print }
    ' "$OUTPUT_CONF" >"$tmp" || {
        rm -f -- "$tmp" "$body"
        return 1
    }

    {
        printf 'output %s {\n' "$name"
        [ -n "$mode" ] && printf '    mode %s\n' "$mode"
        [ -n "$scale" ] && printf '    scale %s\n' "$scale"
        [ "$disabled" = "1" ] && printf '    disable\n'
        if [ -s "$body" ]; then
            cat -- "$body"
        fi
        printf '}\n'
    } >>"$tmp" || {
        rm -f -- "$tmp" "$body"
        return 1
    }

    rm -f -- "$body"
    chmod 0644 -- "$tmp" 2>/dev/null || true
    mv -f -- "$tmp" "$OUTPUT_CONF" || { rm -f -- "$tmp"; return 1; }
    return 0
}

# live_mode <name>
# Prints the current mode of the output as the string sway accepts. The exact
# refresh is kept so persisting a scale change does not pick a different mode
# that rounds to the same integer.
live_mode() {
    jq -r --arg n "$1" '
        .[] | select(.name == $n) | select(.current_mode != null)
        | "\(.current_mode.width)x\(.current_mode.height)@\(.current_mode.refresh / 1000)Hz"
    ' <<<"$outputs_json" | head -n1
}

# live_scale <name>
live_scale() {
    jq -r --arg n "$1" '.[] | select(.name == $n) | .scale // empty' \
        <<<"$outputs_json" | head -n1
}

# apply_and_save <name> <mode> <scale> <disabled> <enable>
# Applies the change live, then commits it to output.conf. The file is only
# replaced after a successful live change, so a failure is never reported as
# saved. A failed write is reported separately.
apply_and_save() {
    local name="$1" mode="$2" scale="$3" disabled="$4" enable="$5"
    local rc=0

    if [ "$disabled" = "1" ]; then
        swaymsg output "$name" disable >/dev/null 2>&1 || rc=1
    else
        if [ "$enable" = "1" ]; then
            swaymsg output "$name" enable >/dev/null 2>&1 || rc=1
        fi
        if [ -n "$mode" ]; then
            swaymsg output "$name" mode "$mode" >/dev/null 2>&1 || rc=1
        fi
        if [ -n "$scale" ]; then
            swaymsg output "$name" scale "$scale" >/dev/null 2>&1 || rc=1
        fi
    fi

    if [ "$rc" -ne 0 ]; then
        log ERROR "Failed to change output $name"
        notify_error "${MSG[NOTIFY_TITLE]}" \
            "$(i18n_template "${MSG[MSG_FAILED]}" NAME="$name")"
        return 1
    fi

    if ! write_output_block "$name" "$mode" "$scale" "$disabled"; then
        log ERROR "Failed to save output settings for $name"
        notify_warn "${MSG[NOTIFY_TITLE]}" \
            "$(i18n_template "${MSG[MSG_SAVE_FAILED]}" NAME="$name")"
        return 2
    fi

    notify_ok "${MSG[NOTIFY_TITLE]}" \
        "$(i18n_template "${MSG[MSG_APPLIED]}" NAME="$name")"
    return 0
}

outputs_json=$(swaymsg -t get_outputs -r 2>/dev/null) || {
    log ERROR "swaymsg -t get_outputs failed"
    notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_NO_SWAY]}"
    exit 1
}

# The include must exist before the first persisted change, and the fragment
# must exist so sway does not warn about a missing include at login.
ensure_output_conf || log WARN "Cannot create $OUTPUT_CONF"
ensure_output_include || log WARN "Cannot add the output.conf include to $SWAY_CONFIG"

# --- Output selection menu ----------------------------------------------
declare -a LINES=()
while IFS=$'\t' read -r name active mode refresh scale; do
    [ -n "$name" ] || continue
    if [ "$active" = "true" ] && [ -n "$mode" ]; then
        info=$(i18n_template "${MSG[MSG_OUTPUT_INFO]}" MODE="$mode" \
            REFRESH="$refresh" SCALE="$scale")
    else
        info="${MSG[STATE_DISABLED]}"
    fi
    LINES+=("$ICON $name  $info")
done < <(jq -r '
    .[] | [.name, (.active | tostring),
           (if .current_mode != null
            then "\(.current_mode.width)x\(.current_mode.height)" else "" end),
           (if .current_mode != null
            then (.current_mode.refresh / 1000 | round) else "" end),
           (.scale // "")]
    | @tsv
' <<<"$outputs_json")

if (( ${#LINES[@]} == 0 )); then
    log WARN "No display outputs found"
    notify_warn "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_NO_OUTPUTS]}"
    exit 0
fi

pkill -x fuzzel 2>/dev/null || true
MAX_WIDTH=$(printf '%s\n' "${LINES[@]}" | awk '{ n = length($0) - 1 + 3; if (n > m) m = n } END { print m+0 }')
SELECTED=$(printf '%s\n' "${LINES[@]}" \
    | fuzzel --dmenu --anchor=top-right --log-no-syslog \
        --prompt="${MSG[PROMPT_OUTPUT]} " --width="$MAX_WIDTH" "$@") || true
[ -z "$SELECTED" ] && exit 0

# The output name is the first field after the icon.
NAME=${SELECTED#* }; NAME=${NAME%% *}
if ! valid_output_name "$NAME"; then
    log ERROR "Invalid output name: $NAME"
    exit 1
fi
log INFO "Output selected: $NAME"

ACTIVE=$(jq -r --arg n "$NAME" '.[] | select(.name == $n) | .active' \
    <<<"$outputs_json" | head -n1)

# --- Mode / scale / gaming / enable / disable menu ----------------------
declare -a ACTIONS=()
if [ "$ACTIVE" = "true" ]; then
    while IFS= read -r mode; do
        [ -n "$mode" ] && ACTIONS+=("${MSG[RESOLUTION]}: $mode")
    done < <(jq -r --arg n "$NAME" '
        .[] | select(.name == $n) | .modes[]?
        | "\(.width)x\(.height)@\(.refresh / 1000)Hz"
    ' <<<"$outputs_json" | sort -u)

    for scale in 1 1.25 1.5 2; do
        ACTIONS+=("${MSG[SCALE]}: $scale")
    done
    ACTIONS+=("${MSG[GAMING]}")
    ACTIONS+=("${MSG[DISABLE]}")
else
    ACTIONS+=("${MSG[ENABLE]}")
fi

pkill -x fuzzel 2>/dev/null || true
MAX_WIDTH=$(printf '%s\n' "${ACTIONS[@]}" | awk '{ n = length($0) - 1 + 3; if (n > m) m = n } END { print m+0 }')
CHOICE=$(printf '%s\n' "${ACTIONS[@]}" \
    | fuzzel --dmenu --anchor=top-right --log-no-syslog \
        --prompt="${MSG[PROMPT_ACTION]} " --width="$MAX_WIDTH" "$@") || true
[ -z "$CHOICE" ] && exit 0

# --- Apply ---------------------------------------------------------------
case "$CHOICE" in
    "${MSG[RESOLUTION]}: "*)
        mode=${CHOICE#*: }
        if ! valid_mode "$mode"; then
            log ERROR "Invalid mode: $mode"
            notify_error "${MSG[NOTIFY_TITLE]}" \
                "$(i18n_template "${MSG[MSG_FAILED]}" NAME="$NAME")"
            exit 1
        fi
        scale=$(live_scale "$NAME")
        valid_scale "$scale" || scale=""
        log INFO "Setting mode $mode on $NAME"
        apply_and_save "$NAME" "$mode" "$scale" "0" "0"
        ;;
    "${MSG[SCALE]}: "*)
        scale=${CHOICE#*: }
        if ! valid_scale "$scale"; then
            log ERROR "Invalid scale: $scale"
            notify_error "${MSG[NOTIFY_TITLE]}" \
                "$(i18n_template "${MSG[MSG_FAILED]}" NAME="$NAME")"
            exit 1
        fi
        mode=$(live_mode "$NAME")
        valid_mode "$mode" || mode=""
        log INFO "Setting scale $scale on $NAME"
        apply_and_save "$NAME" "$mode" "$scale" "0" "0"
        ;;
    "${MSG[GAMING]}")
        if [ -x /usr/local/bin/kayra-game-mode-menu.sh ]; then
            log INFO "Opening game mode profile menu for $NAME"
            /usr/local/bin/kayra-game-mode-menu.sh --output "$NAME"
        else
            log ERROR "Game mode menu not found"
            notify_error "${MSG[NOTIFY_TITLE]}" \
                "$(i18n_template "${MSG[MSG_FAILED]}" NAME="$NAME")"
        fi
        ;;
    "${MSG[DISABLE]}")
        mode=$(live_mode "$NAME")
        scale=$(live_scale "$NAME")
        valid_mode "$mode" || mode=""
        valid_scale "$scale" || scale=""
        log INFO "Disabling output $NAME"
        apply_and_save "$NAME" "$mode" "$scale" "1" "0"
        ;;
    "${MSG[ENABLE]}")
        mode=$(block_key "$NAME" mode)
        scale=$(block_key "$NAME" scale)
        valid_mode "$mode" || mode=""
        valid_scale "$scale" || scale=""
        log INFO "Enabling output $NAME"
        apply_and_save "$NAME" "$mode" "$scale" "0" "1"
        ;;
    *)
        exit 0
        ;;
esac
