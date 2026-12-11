#!/usr/bin/env bash
#
# kayra-sound-settings.sh - Kayra OS sound settings menu.
#
# Opens a fuzzel menu with the common PipeWire/WirePlumber sound settings:
# output and input volume, output and input mute, the default output and input
# device and the advanced pwvucontrol mixer. The menu is shown again after a
# change; Esc or losing focus closes it.
#
# The optional first argument limits the menu to one direction, so the Waybar
# output and microphone modules can open their own section:
#   --output   output volume, mute, device and mixer
#   --input    input volume, mute, device and mixer
#   --all      both sections (default)
#
# Runtime state is read from and written to WirePlumber with wpctl. The
# settings are not copied into ~/.config/kayra/settings.conf, so Waybar, the
# media keys and the applications always see the same state.
#
# Usage: kayra-sound-settings.sh [--output|--input|--all] [fuzzel parameters...]
#
# Used commands: fuzzel, pkill, swaymsg, awk, jq, printf, wpctl, pw-dump,
#                pwvucontrol, notify-send (via notify.sh)
# Required packages: pipewire (pw-dump), wireplumber (wpctl), pwvucontrol,
#                    fuzzel, jq
#

set -uo pipefail
export LC_ALL=C.UTF-8

source /usr/local/lib/kayra/i18n.sh
declare -n MSG=i18n_SOUND_SETTINGS

source /usr/local/lib/kayra/klog.sh

# Symbols Nerd Font Mono (MDI) codepoints.
NOTIFY_ICON=$(printf '%b' '\U000F057E')     # volume_up
source /usr/local/lib/kayra/notify.sh

ICON_CHECK=$(printf '%b' '\U000F012C')      # check

SINK='@DEFAULT_AUDIO_SINK@'
SOURCE='@DEFAULT_AUDIO_SOURCE@'

# Menu scope. The first argument may be consumed here; the remaining arguments
# are passed to fuzzel.
SCOPE=all
case "${1:-}" in
    --output|output) SCOPE=output; shift ;;
    --input|input)   SCOPE=input; shift ;;
    --all|all)       SCOPE=all; shift ;;
esac

# ------------------------------------------------------------------
# WirePlumber state
# ------------------------------------------------------------------
read_state() {  # read_state <target> -> "percent<TAB>muted|unmuted|unknown"
    local target="$1" out percent muted

    if ! out=$(wpctl get-volume "$target" 2>/dev/null); then
        printf '\tunknown\n'
        return 0
    fi

    percent=$(awk '/^Volume:/ { printf "%d", $2 * 100 }' <<<"$out")
    if [ -z "$percent" ]; then
        printf '\tunknown\n'
        return 0
    fi
    muted=unmuted
    [[ $out == *'[MUTED]'* ]] && muted=muted

    printf '%s\t%s\n' "$percent" "$muted"
}

state_label() {  # state_label <muted|unmuted|unknown>
    case "$1" in
        muted)   printf '%s\n' "${MSG[STATE_MUTED]}" ;;
        unmuted) printf '%s\n' "${MSG[STATE_UNMUTED]}" ;;
        *)       printf '%s\n' "${MSG[STATE_UNKNOWN]}" ;;
    esac
}

format_percent() {  # format_percent <percent>
    i18n_template "${MSG[VALUE_PERCENT]}" VALUE="$1"
}

default_label() {  # default_label <target>
    local target="$1" label

    label=$(wpctl inspect "$target" 2>/dev/null |
        awk -F'"' '/node\.description/ { print $2; exit }')
    if [ -z "$label" ]; then
        label=$(wpctl inspect "$target" 2>/dev/null |
            awk -F'"' '/node\.name/ { print $2; exit }')
    fi
    printf '%s\n' "$label"
}

# node_list <media-class>
# Prints "id<TAB>label" for every matching PipeWire node. A duplicate
# description gets the node name appended so the entries stay selectable.
node_list() {
    local class="$1" dump

    dump=$(pw-dump 2>/dev/null) || return 1
    printf '%s\n' "$dump" | jq -r --arg class "$class" '
        [ .[]
          | select(.type == "PipeWire:Interface:Node")
          | (.info.props // {}) as $p
          | select($p["media.class"] == $class)
          | {
              id: .id,
              desc: ($p["node.description"] // $p["node.name"] // "?"),
              name: ($p["node.name"] // "")
            }
        ]
        | group_by(.desc)
        | .[]
        | (if length > 1 then
              .[] | [ .id, "\(.desc) (\(.name))" ]
          else
              .[0] | [ .id, .desc ]
          end)
        | @tsv
    '
}

# ------------------------------------------------------------------
# Fuzzel helpers
# ------------------------------------------------------------------
choose_value() {  # choose_value <prompt> <current> <value...>
    local prompt="$1" current="$2" value selected max_width prompt_width
    shift 2

    local -a lines=()
    for value in "$@"; do
        if [ "$value" = "$current" ]; then
            lines+=("$ICON_CHECK $value")
        else
            lines+=("$value")
        fi
    done

    max_width=$(printf '%s\n' "${lines[@]}" |
        awk '{ n = length($0) + 2; if (n > m) m = n } END { print m+0 }')
    prompt_width=$(( ${#prompt} + 1 ))
    (( prompt_width > max_width )) && max_width=$prompt_width

    pkill -x fuzzel 2>/dev/null || true
    [[ ${KAYRA_MOVE_POINTER:-0} == 1 ]] && swaymsg seat - cursor move 0 50 >/dev/null 2>&1 || true

    selected=$(printf '%s\n' "${lines[@]}" |
        fuzzel --dmenu --anchor=top-right --log-no-syslog \
            --prompt="$prompt" --width="$max_width") || return 1
    unset KAYRA_MOVE_POINTER
    [ -z "$selected" ] && return 1

    selected="${selected#"$ICON_CHECK "}"
    printf '%s\n' "$selected"
}

choose_volume() {  # choose_volume <prompt> <current-percent> -> percent
    local prompt="$1" current="$2" value current_label selected i
    local -a labels=() values=()

    for value in {0..100..5}; do
        values+=("$value")
        labels+=("$(format_percent "$value")")
    done

    current_label=""
    [ -n "$current" ] && current_label=$(format_percent "$current")

    selected=$(choose_value "$prompt" "$current_label" "${labels[@]}") || return 1
    for i in "${!labels[@]}"; do
        if [ "${labels[$i]}" = "$selected" ]; then
            printf '%s\n' "${values[$i]}"
            return 0
        fi
    done
    return 1
}

choose_node() {  # choose_node <prompt> <media-class> <target> <empty-message> -> id
    local prompt="$1" class="$2" target="$3" empty_msg="$4"
    local id label current selected i
    local -a ids=() labels=()

    current=$(default_label "$target")
    while IFS=$'\t' read -r id label; do
        [ -n "$id" ] || continue
        ids+=("$id")
        labels+=("$label")
    done < <(node_list "$class")

    if (( ${#ids[@]} == 0 )); then
        notify_error "${MSG[NOTIFY_TITLE]}" "$empty_msg"
        return 1
    fi

    selected=$(choose_value "$prompt" "$current" "${labels[@]}") || return 1
    for i in "${!labels[@]}"; do
        if [ "${labels[$i]}" = "$selected" ]; then
            printf '%s\n' "${ids[$i]}"
            return 0
        fi
    done
    return 1
}

# ------------------------------------------------------------------
# Menu and actions
# ------------------------------------------------------------------
case "$SCOPE" in
    output)
        declare -a ORDER=(
            OUTPUT_VOLUME
            OUTPUT_MUTE
            OUTPUT_DEVICE
            ADVANCED_OUTPUT
        )
        ;;
    input)
        declare -a ORDER=(
            INPUT_VOLUME
            INPUT_MUTE
            INPUT_DEVICE
            ADVANCED_INPUT
        )
        ;;
    *)
        declare -a ORDER=(
            OUTPUT_VOLUME
            OUTPUT_MUTE
            INPUT_VOLUME
            INPUT_MUTE
            OUTPUT_DEVICE
            INPUT_DEVICE
            ADVANCED_OUTPUT
            ADVANCED_INPUT
        )
        ;;
esac

declare -A ICONS=(
    [OUTPUT_VOLUME]="E050"     # volume_up
    [OUTPUT_MUTE]="E04F"       # volume_off
    [INPUT_VOLUME]="E029"      # mic
    [INPUT_MUTE]="E02B"        # mic_off
    [OUTPUT_DEVICE]="E1B1"     # devices
    [INPUT_DEVICE]="E1B1"      # devices
    [ADVANCED_OUTPUT]="E429"   # tune
    [ADVANCED_INPUT]="E429"    # tune
)

label_for() {  # label_for <id>
    local value

    case "$1" in
        OUTPUT_VOLUME)
            if [ -n "$OUT_VOLUME" ]; then
                i18n_template "${MSG[ITEM_OUTPUT_VOLUME]}" \
                    VALUE="$(format_percent "$OUT_VOLUME")"
            else
                printf '%s\n' "${MSG[MSG_NO_OUTPUT]}"
            fi
            ;;
        OUTPUT_MUTE)
            if [ "$OUT_MUTED" = "unknown" ]; then
                printf '%s\n' "${MSG[MSG_NO_OUTPUT]}"
            else
                i18n_template "${MSG[ITEM_OUTPUT_MUTE]}" \
                    STATE="$(state_label "$OUT_MUTED")"
            fi
            ;;
        INPUT_VOLUME)
            if [ -n "$IN_VOLUME" ]; then
                i18n_template "${MSG[ITEM_INPUT_VOLUME]}" \
                    VALUE="$(format_percent "$IN_VOLUME")"
            else
                printf '%s\n' "${MSG[MSG_NO_INPUT]}"
            fi
            ;;
        INPUT_MUTE)
            if [ "$IN_MUTED" = "unknown" ]; then
                printf '%s\n' "${MSG[MSG_NO_INPUT]}"
            else
                i18n_template "${MSG[ITEM_INPUT_MUTE]}" \
                    STATE="$(state_label "$IN_MUTED")"
            fi
            ;;
        OUTPUT_DEVICE)
            value=$(default_label "$SINK")
            if [ -n "$value" ]; then
                i18n_template "${MSG[ITEM_OUTPUT_DEVICE]}" VALUE="$value"
            else
                printf '%s\n' "${MSG[MSG_NO_OUTPUT]}"
            fi
            ;;
        INPUT_DEVICE)
            value=$(default_label "$SOURCE")
            if [ -n "$value" ]; then
                i18n_template "${MSG[ITEM_INPUT_DEVICE]}" VALUE="$value"
            else
                printf '%s\n' "${MSG[MSG_NO_INPUT]}"
            fi
            ;;
        ADVANCED_OUTPUT)
            printf '%s\n' "${MSG[ITEM_ADVANCED_OUTPUT]}"
            ;;
        ADVANCED_INPUT)
            printf '%s\n' "${MSG[ITEM_ADVANCED_INPUT]}"
            ;;
    esac
}

while :; do
    if ! wpctl status >/dev/null 2>&1; then
        notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_UNAVAILABLE]}"
        log ERROR "WirePlumber is not available"
        exit 1
    fi

    OUT_STATE=$(read_state "$SINK")
    OUT_VOLUME=${OUT_STATE%%$'\t'*}
    OUT_MUTED=${OUT_STATE#*$'\t'}

    IN_STATE=$(read_state "$SOURCE")
    IN_VOLUME=${IN_STATE%%$'\t'*}
    IN_MUTED=${IN_STATE#*$'\t'}

    declare -a MENU_LINES=()
    declare -a MENU_IDS=()
    for id in "${ORDER[@]}"; do
        MENU_LINES+=("$(printf '%b' "\U000${ICONS[$id]}") $(label_for "$id")")
        MENU_IDS+=("$id")
    done

    MAX_WIDTH=$(printf '%s\n' "${MENU_LINES[@]}" |
        awk '{ n = length($0) + 2; if (n > m) m = n } END { print m+0 }')

    pkill -x fuzzel 2>/dev/null || true
    [[ ${KAYRA_MOVE_POINTER:-0} == 1 ]] && swaymsg seat - cursor move 0 50 >/dev/null 2>&1 || true

    SELECTED=$(printf '%s\n' "${MENU_LINES[@]}" |
        fuzzel --dmenu --anchor=top-right --log-no-syslog --minimal-lines \
            --lines="${#MENU_LINES[@]}" --width="$MAX_WIDTH" --hide-prompt "$@") ||
        break
    unset KAYRA_MOVE_POINTER

    [ -z "$SELECTED" ] && break

    SELECTED_INDEX=-1
    for i in "${!MENU_LINES[@]}"; do
        if [ "${MENU_LINES[$i]}" = "$SELECTED" ]; then
            SELECTED_INDEX=$i
            break
        fi
    done
    [ "$SELECTED_INDEX" -lt 0 ] && break

    SELECTED_ID="${MENU_IDS[$SELECTED_INDEX]}"
    [ -n "$SELECTED_ID" ] || break

    case "$SELECTED_ID" in
        OUTPUT_VOLUME)
            [ "$OUT_MUTED" = "unknown" ] && continue
            value=$(choose_volume "${MSG[PROMPT_OUTPUT_VOLUME]}" "$OUT_VOLUME") || continue
            [ -z "$value" ] && continue
            [ "$value" = "$OUT_VOLUME" ] && continue
            if ! wpctl set-volume "$SINK" "${value}%"; then
                notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_FAILED]}"
                log ERROR "Could not set the output volume to ${value}%"
                continue
            fi
            log INFO "Output volume set to ${value}%"
            ;;
        OUTPUT_MUTE)
            [ "$OUT_MUTED" = "unknown" ] && continue
            if ! wpctl set-mute "$SINK" toggle; then
                notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_FAILED]}"
                log ERROR "Could not toggle the output mute"
                continue
            fi
            OUT_STATE=$(read_state "$SINK")
            OUT_MUTED=${OUT_STATE#*$'\t'}
            notify_ok "${MSG[NOTIFY_TITLE]}" \
                "$(i18n_template "${MSG[MSG_SAVED]}" \
                    LABEL="${MSG[NAME_OUTPUT_MUTE]}" VALUE="$(state_label "$OUT_MUTED")")"
            log INFO "Output mute set to $OUT_MUTED"
            ;;
        INPUT_VOLUME)
            [ "$IN_MUTED" = "unknown" ] && continue
            value=$(choose_volume "${MSG[PROMPT_INPUT_VOLUME]}" "$IN_VOLUME") || continue
            [ -z "$value" ] && continue
            [ "$value" = "$IN_VOLUME" ] && continue
            if ! wpctl set-volume "$SOURCE" "${value}%"; then
                notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_FAILED]}"
                log ERROR "Could not set the input volume to ${value}%"
                continue
            fi
            log INFO "Input volume set to ${value}%"
            ;;
        INPUT_MUTE)
            [ "$IN_MUTED" = "unknown" ] && continue
            if ! wpctl set-mute "$SOURCE" toggle; then
                notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_FAILED]}"
                log ERROR "Could not toggle the input mute"
                continue
            fi
            IN_STATE=$(read_state "$SOURCE")
            IN_MUTED=${IN_STATE#*$'\t'}
            notify_ok "${MSG[NOTIFY_TITLE]}" \
                "$(i18n_template "${MSG[MSG_SAVED]}" \
                    LABEL="${MSG[NAME_INPUT_MUTE]}" VALUE="$(state_label "$IN_MUTED")")"
            log INFO "Input mute set to $IN_MUTED"
            ;;
        OUTPUT_DEVICE)
            id=$(choose_node "${MSG[PROMPT_OUTPUT_DEVICE]}" "Audio/Sink" "$SINK" \
                "${MSG[MSG_NO_OUTPUT]}") || continue
            [ -z "$id" ] && continue
            if ! wpctl set-default "$id"; then
                notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_FAILED]}"
                log ERROR "Could not set the default output device to node $id"
                continue
            fi
            value=$(default_label "$SINK")
            notify_ok "${MSG[NOTIFY_TITLE]}" \
                "$(i18n_template "${MSG[MSG_SAVED]}" \
                    LABEL="${MSG[NAME_OUTPUT_DEVICE]}" VALUE="$value")"
            log INFO "Default output device set to $value (node $id)"
            ;;
        INPUT_DEVICE)
            id=$(choose_node "${MSG[PROMPT_INPUT_DEVICE]}" "Audio/Source" "$SOURCE" \
                "${MSG[MSG_NO_INPUT]}") || continue
            [ -z "$id" ] && continue
            if ! wpctl set-default "$id"; then
                notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_FAILED]}"
                log ERROR "Could not set the default input device to node $id"
                continue
            fi
            value=$(default_label "$SOURCE")
            notify_ok "${MSG[NOTIFY_TITLE]}" \
                "$(i18n_template "${MSG[MSG_SAVED]}" \
                    LABEL="${MSG[NAME_INPUT_DEVICE]}" VALUE="$value")"
            log INFO "Default input device set to $value (node $id)"
            ;;
        ADVANCED_OUTPUT)
            log INFO "Opening the advanced output mixer"
            exec pwvucontrol -t 1
            ;;
        ADVANCED_INPUT)
            log INFO "Opening the advanced input mixer"
            exec pwvucontrol -t 2
            ;;
    esac
done

exit 0
