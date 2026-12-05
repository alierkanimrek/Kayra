#!/usr/bin/env bash
#
# kayra-notification-settings.sh - SwayNC notification behavior settings.
#
# Opens a fuzzel menu with the per-user SwayNC notification behavior settings:
# Do Not Disturb, timeouts, position, grouping, hide-on-action/clear,
# relative timestamps, image visibility and the 2FA copy action. The menu is
# shown again after a change; Esc or losing focus closes it.
#
# Persistent values are read from and written to
#   ${XDG_CONFIG_HOME:-$HOME/.config}/swaync/config.json
# Unknown keys and the "scripts" section are preserved. Missing keys keep the
# SwayNC defaults; "Restore defaults" removes the managed keys instead of
# writing the defaults into the file.
#
# Do Not Disturb is a runtime state stored by SwayNC in GSettings. It is read
# and changed with swaync-client, not with config.json.
#
# Usage: kayra-notification-settings.sh [fuzzel parameters...]
#
# Used commands: fuzzel, pkill, jq, awk, printf, mkdir, mktemp, mv, chmod,
#                swaync-client
# Used libraries: i18n.sh, klog.sh, notify.sh
# Required packages: SwayNotificationCenter, jq, fuzzel
#

set -uo pipefail
export LC_ALL=C.UTF-8

source /usr/local/lib/kayra/i18n.sh
declare -n MSG=i18n_NOTIFICATION_SETTINGS

source /usr/local/lib/kayra/klog.sh

NOTIFY_ICON=$(printf '%b' '\U0000E7F4')     # notifications
source /usr/local/lib/kayra/notify.sh

CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
SWAYNC_CONFIG="$CONFIG_HOME/swaync/config.json"

# SwayNC 0.12.6 defaults (see "man 5 swaync"). Missing keys use these values
# only for display; they are not copied into config.json.
declare -A DEFAULTS=(
    [timeout]=10
    [timeout-low]=5
    [timeout-critical]=0
    [positionX]=right
    [positionY]=top
    [notification-grouping]=true
    [hide-on-action]=true
    [hide-on-clear]=false
    [relative-timestamps]=true
    [image-visibility]=always
    [notification-2fa-action]=true
)

declare -A TYPES=(
    [timeout]=int
    [timeout-low]=int
    [timeout-critical]=int
    [positionX]=string
    [positionY]=string
    [notification-grouping]=bool
    [hide-on-action]=bool
    [hide-on-clear]=bool
    [relative-timestamps]=bool
    [image-visibility]=string
    [notification-2fa-action]=bool
)

ICON_CHECK=$(printf '%b' '\U0000E5CA')     # check
ICON_DND=$(printf '%b' '\U0000E7F4')       # notifications
ICON_TIMEOUT=$(printf '%b' '\U0000E8B5')   # schedule
ICON_CRITICAL=$(printf '%b' '\U0000E002')  # warning
ICON_POSITION=$(printf '%b' '\U0000E8B8')  # open_with
ICON_GROUP=$(printf '%b' '\U0000E8B0')     # group_work
ICON_HIDE=$(printf '%b' '\U0000E8F4')      # visibility_off
ICON_TIME=$(printf '%b' '\U0000E8B5')      # schedule
ICON_IMAGE=$(printf '%b' '\U0000E3F4')     # image
ICON_2FA=$(printf '%b' '\U0000E14D')       # content_copy
ICON_RESET=$(printf '%b' '\U0000E042')     # restore

# ------------------------------------------------------------------
# Value helpers
# ------------------------------------------------------------------
normalize_bool() {  # normalize_bool <value> <default>
    case "${1:-}" in
        true|false) printf '%s\n' "$1" ;;
        *) printf '%s\n' "$2" ;;
    esac
}

normalize_int() {  # normalize_int <value> <default>
    local value=${1:-}
    [[ $value =~ ^[0-9]+$ ]] || value=$2
    printf '%s\n' "$value"
}

normalize_choice() {  # normalize_choice <value> <allowed> <default>
    local value=${1:-} allowed=$2
    case " $allowed " in
        *" $value "*) printf '%s\n' "$value" ;;
        *) printf '%s\n' "$3" ;;
    esac
}

state_label() {  # state_label <true|false|unknown>
    case "$1" in
        true) printf '%s\n' "${MSG[STATE_ON]}" ;;
        false) printf '%s\n' "${MSG[STATE_OFF]}" ;;
        *) printf '%s\n' "${MSG[STATE_UNKNOWN]}" ;;
    esac
}

format_seconds() {  # format_seconds <seconds>
    local value=$1
    if [ "$value" = "0" ]; then
        printf '%s\n' "${MSG[VALUE_DISABLED]}"
    else
        i18n_template "${MSG[VALUE_SECONDS]}" SECONDS="$value"
    fi
}

position_label() {  # position_label <x> <y>
    case "$1/$2" in
        left/top)      printf '%s\n' "${MSG[POS_TOP_LEFT]}" ;;
        center/top)    printf '%s\n' "${MSG[POS_TOP_CENTER]}" ;;
        right/top)     printf '%s\n' "${MSG[POS_TOP_RIGHT]}" ;;
        left/center)   printf '%s\n' "${MSG[POS_CENTER_LEFT]}" ;;
        center/center) printf '%s\n' "${MSG[POS_CENTER]}" ;;
        right/center)  printf '%s\n' "${MSG[POS_CENTER_RIGHT]}" ;;
        left/bottom)   printf '%s\n' "${MSG[POS_BOTTOM_LEFT]}" ;;
        center/bottom) printf '%s\n' "${MSG[POS_BOTTOM_CENTER]}" ;;
        right/bottom)  printf '%s\n' "${MSG[POS_BOTTOM_RIGHT]}" ;;
        *)             printf '%s/%s\n' "$1" "$2" ;;
    esac
}

image_label() {  # image_label <value>
    case "$1" in
        always)          printf '%s\n' "${MSG[IMAGE_ALWAYS]}" ;;
        when-available)  printf '%s\n' "${MSG[IMAGE_WHEN_AVAILABLE]}" ;;
        never)           printf '%s\n' "${MSG[IMAGE_NEVER]}" ;;
        *)               printf '%s\n' "$1" ;;
    esac
}

# ------------------------------------------------------------------
# SwayNC config access
# ------------------------------------------------------------------
check_config() {
    [ -e "$SWAYNC_CONFIG" ] || return 0

    if [ ! -f "$SWAYNC_CONFIG" ] ||
       ! jq -e 'type == "object"' "$SWAYNC_CONFIG" >/dev/null 2>&1; then
        log ERROR "Invalid SwayNC configuration: $SWAYNC_CONFIG"
        notify_error "${MSG[NOTIFY_TITLE]}" \
            "$(i18n_template "${MSG[MSG_INVALID_CONFIG]}" FILE="$SWAYNC_CONFIG")"
        exit 1
    fi
}

swaync_read() {  # swaync_read <key>
    local key=$1
    local default=${DEFAULTS[$key]}
    local type=${TYPES[$key]}

    [ -f "$SWAYNC_CONFIG" ] || {
        printf '%s\n' "$default"
        return 0
    }

    case "$type" in
        int)
            jq -r --arg k "$key" --argjson d "$default" '
                if (has($k) and .[$k] != null and (.[$k] | type) == "number")
                then .[$k] else $d end
            ' "$SWAYNC_CONFIG" 2>/dev/null || printf '%s\n' "$default"
            ;;
        bool)
            jq -r --arg k "$key" --argjson d "$default" '
                if (has($k) and .[$k] != null and (.[$k] | type) == "boolean")
                then .[$k] else $d end
            ' "$SWAYNC_CONFIG" 2>/dev/null || printf '%s\n' "$default"
            ;;
        *)
            jq -r --arg k "$key" --arg d "$default" '
                if (has($k) and .[$k] != null and (.[$k] | type) == "string")
                then .[$k] else $d end
            ' "$SWAYNC_CONFIG" 2>/dev/null || printf '%s\n' "$default"
            ;;
    esac
}

swaync_update() {  # swaync_update <filter> [jq options...]
    local filter=$1
    shift
    local dir tmp

    dir=$(dirname -- "$SWAYNC_CONFIG")
    mkdir -p -- "$dir" || {
        log ERROR "Cannot create SwayNC config directory: $dir"
        return 1
    }

    tmp=$(mktemp "$dir/.config.json.XXXXXX") || {
        log ERROR "Cannot create a temporary file in $dir"
        return 1
    }

    if [ -f "$SWAYNC_CONFIG" ]; then
        jq "$@" "$filter" "$SWAYNC_CONFIG" >"$tmp" 2>/dev/null || {
            rm -f -- "$tmp"
            log ERROR "Cannot update SwayNC configuration: $SWAYNC_CONFIG"
            return 1
        }
    else
        printf '{\n  "scripts": {}\n}\n' |
            jq "$@" "$filter" >"$tmp" 2>/dev/null || {
                rm -f -- "$tmp"
                log ERROR "Cannot create SwayNC configuration: $SWAYNC_CONFIG"
                return 1
            }
    fi

    if ! jq -e 'type == "object"' "$tmp" >/dev/null 2>&1; then
        rm -f -- "$tmp"
        log ERROR "Updated SwayNC configuration is not a JSON object"
        return 1
    fi

    if [ -f "$SWAYNC_CONFIG" ]; then
        chmod --reference="$SWAYNC_CONFIG" "$tmp" 2>/dev/null ||
            chmod 0644 "$tmp" 2>/dev/null || true
    else
        chmod 0644 "$tmp" 2>/dev/null || true
    fi

    mv -f -- "$tmp" "$SWAYNC_CONFIG" || {
        rm -f -- "$tmp"
        log ERROR "Cannot replace SwayNC configuration: $SWAYNC_CONFIG"
        return 1
    }
    return 0
}

swaync_set_string() {  # swaync_set_string <key> <value>
    swaync_update '.[$k] = $v' --arg k "$1" --arg v "$2"
}

swaync_set_int() {  # swaync_set_int <key> <value>
    swaync_update '.[$k] = $v' --arg k "$1" --argjson v "$2"
}

swaync_set_bool() {  # swaync_set_bool <key> <value>
    swaync_update '.[$k] = $v' --arg k "$1" --argjson v "$2"
}

swaync_reset() {
    [ -f "$SWAYNC_CONFIG" ] || return 0
    swaync_update '
        del(
            .timeout,
            .["timeout-low"],
            .["timeout-critical"],
            .positionX,
            .positionY,
            .["notification-grouping"],
            .["hide-on-action"],
            .["hide-on-clear"],
            .["relative-timestamps"],
            .["image-visibility"],
            .["notification-2fa-action"]
        )
    '
}

reload_config() {
    if swaync-client -R -sw >/dev/null 2>&1; then
        log INFO "SwayNC configuration reloaded"
        return 0
    fi

    log WARN "SwayNC configuration reload failed"
    return 1
}

# ------------------------------------------------------------------
# Do Not Disturb (runtime state, not config.json)
# ------------------------------------------------------------------
dnd_get() {
    local value
    value=$(swaync-client -D -sw 2>/dev/null) || value=""
    case "$value" in
        true|false) printf '%s\n' "$value" ;;
        *) printf 'unknown\n' ;;
    esac
}

dnd_set() {  # dnd_set <true|false>
    if [ "$1" = "true" ]; then
        swaync-client -dn -sw >/dev/null 2>&1
    else
        swaync-client -df -sw >/dev/null 2>&1
    fi
}

# ------------------------------------------------------------------
# Menu and value selection
# ------------------------------------------------------------------
choose_value() {  # choose_value <prompt> <current> <value...>
    local prompt=$1 current=$2 value
    shift 2

    local -a lines=() values=()
    local -a all=( "$current" )

    for value in "$@"; do
        [ "$value" = "$current" ] && continue
        all+=("$value")
    done

    for value in "${all[@]}"; do
        [[ -n $value ]] || continue
        if [ "$value" = "$current" ]; then
            lines+=("$ICON_CHECK $value")
        else
            lines+=("$value")
        fi
        values+=("$value")
    done

    local max_width
    max_width=$(printf '%s\n' "${lines[@]}" |
        awk '{ n = length($0) - 1 + 3; if (n > m) m = n } END { print m+0 }')
    local prompt_width=$(( ${#prompt} + 1 ))
    (( prompt_width > max_width )) && max_width=$prompt_width

    pkill -x fuzzel 2>/dev/null || true

    local selected
    selected=$(printf '%s\n' "${lines[@]}" |
        fuzzel --dmenu --anchor=top-right --log-no-syslog --minimal-lines \
            --width="$max_width" --prompt="$prompt") || return 1

    [ -z "$selected" ] && return 1
    selected="${selected#"$ICON_CHECK "}"
    printf '%s\n' "$selected"
}

choose_seconds() {  # choose_seconds <prompt> <current> <value...>
    local prompt=$1 current=$2
    shift 2

    local -a values=() labels=()
    local value existing found i current_label selected

    for value in "$current" "$@"; do
        [[ -n $value ]] || continue
        found=0
        for existing in "${values[@]}"; do
            [ "$existing" = "$value" ] && found=1
        done
        (( found )) && continue
        values+=("$value")
        labels+=("$(format_seconds "$value")")
    done

    current_label=$(format_seconds "$current")
    selected=$(choose_value "$prompt" "$current_label" "${labels[@]}") || return 1
    [ -z "$selected" ] && return 1

    for i in "${!labels[@]}"; do
        if [ "${labels[$i]}" = "$selected" ]; then
            printf '%s\n' "${values[$i]}"
            return 0
        fi
    done
    return 1
}

POSITION_LABELS=(
    "${MSG[POS_TOP_LEFT]}"
    "${MSG[POS_TOP_CENTER]}"
    "${MSG[POS_TOP_RIGHT]}"
    "${MSG[POS_CENTER_LEFT]}"
    "${MSG[POS_CENTER]}"
    "${MSG[POS_CENTER_RIGHT]}"
    "${MSG[POS_BOTTOM_LEFT]}"
    "${MSG[POS_BOTTOM_CENTER]}"
    "${MSG[POS_BOTTOM_RIGHT]}"
)
POSITION_XS=(left center right left center right left center right)
POSITION_YS=(top top top center center center bottom bottom bottom)

SELECTED_X=""
SELECTED_Y=""
SELECTED_IMAGE=""

choose_position() {
    local current_label selected i

    current_label=$(position_label "$POSITION_X" "$POSITION_Y")
    selected=$(choose_value "${MSG[PROMPT_POSITION]}" "$current_label" \
        "${POSITION_LABELS[@]}") || return 1
    [ -z "$selected" ] && return 1

    for i in "${!POSITION_LABELS[@]}"; do
        if [ "${POSITION_LABELS[$i]}" = "$selected" ]; then
            SELECTED_X=${POSITION_XS[$i]}
            SELECTED_Y=${POSITION_YS[$i]}
            return 0
        fi
    done
    return 1
}

choose_image() {
    local current_label selected

    current_label=$(image_label "$IMAGE_VISIBILITY")
    selected=$(choose_value "${MSG[PROMPT_IMAGE_VISIBILITY]}" "$current_label" \
        "${MSG[IMAGE_ALWAYS]}" "${MSG[IMAGE_WHEN_AVAILABLE]}" \
        "${MSG[IMAGE_NEVER]}") || return 1
    [ -z "$selected" ] && return 1

    case "$selected" in
        "${MSG[IMAGE_ALWAYS]}")         SELECTED_IMAGE=always ;;
        "${MSG[IMAGE_WHEN_AVAILABLE]}") SELECTED_IMAGE=when-available ;;
        "${MSG[IMAGE_NEVER]}")          SELECTED_IMAGE=never ;;
        *) return 1 ;;
    esac
}

# ------------------------------------------------------------------
# Read current values and show the menu until the user closes it
# ------------------------------------------------------------------
while :; do
check_config

DND_STATE=$(dnd_get)
TIMEOUT_VALUE=$(normalize_int "$(swaync_read timeout)" "${DEFAULTS[timeout]}")
TIMEOUT_LOW_VALUE=$(normalize_int "$(swaync_read timeout-low)" "${DEFAULTS[timeout-low]}")
TIMEOUT_CRITICAL_VALUE=$(normalize_int "$(swaync_read timeout-critical)" "${DEFAULTS[timeout-critical]}")
POSITION_X=$(normalize_choice "$(swaync_read positionX)" "left center right" "${DEFAULTS[positionX]}")
POSITION_Y=$(normalize_choice "$(swaync_read positionY)" "top center bottom" "${DEFAULTS[positionY]}")
GROUPING_VALUE=$(normalize_bool "$(swaync_read notification-grouping)" "${DEFAULTS[notification-grouping]}")
HIDE_ACTION_VALUE=$(normalize_bool "$(swaync_read hide-on-action)" "${DEFAULTS[hide-on-action]}")
HIDE_CLEAR_VALUE=$(normalize_bool "$(swaync_read hide-on-clear)" "${DEFAULTS[hide-on-clear]}")
RELATIVE_VALUE=$(normalize_bool "$(swaync_read relative-timestamps)" "${DEFAULTS[relative-timestamps]}")
IMAGE_VISIBILITY=$(normalize_choice "$(swaync_read image-visibility)" "always when-available never" "${DEFAULTS[image-visibility]}")
TWO_FA_VALUE=$(normalize_bool "$(swaync_read notification-2fa-action)" "${DEFAULTS[notification-2fa-action]}")

# ------------------------------------------------------------------
# Build the menu
# ------------------------------------------------------------------
declare -a ORDER=(
    DND
    TIMEOUT
    TIMEOUT_LOW
    TIMEOUT_CRITICAL
    POSITION
    GROUPING
    HIDE_ON_ACTION
    HIDE_ON_CLEAR
    RELATIVE_TIMESTAMPS
    IMAGE_VISIBILITY
    TWO_FA_ACTION
    RESET
)

declare -A ICONS=(
    [DND]="$ICON_DND"
    [TIMEOUT]="$ICON_TIMEOUT"
    [TIMEOUT_LOW]="$ICON_TIMEOUT"
    [TIMEOUT_CRITICAL]="$ICON_CRITICAL"
    [POSITION]="$ICON_POSITION"
    [GROUPING]="$ICON_GROUP"
    [HIDE_ON_ACTION]="$ICON_HIDE"
    [HIDE_ON_CLEAR]="$ICON_HIDE"
    [RELATIVE_TIMESTAMPS]="$ICON_TIME"
    [IMAGE_VISIBILITY]="$ICON_IMAGE"
    [TWO_FA_ACTION]="$ICON_2FA"
    [RESET]="$ICON_RESET"
)

label_for() {  # label_for <id>
    case "$1" in
        DND)
            i18n_template "${MSG[ITEM_DND]}" STATE="$(state_label "$DND_STATE")"
            ;;
        TIMEOUT)
            i18n_template "${MSG[ITEM_TIMEOUT]}" VALUE="$(format_seconds "$TIMEOUT_VALUE")"
            ;;
        TIMEOUT_LOW)
            i18n_template "${MSG[ITEM_TIMEOUT_LOW]}" VALUE="$(format_seconds "$TIMEOUT_LOW_VALUE")"
            ;;
        TIMEOUT_CRITICAL)
            i18n_template "${MSG[ITEM_TIMEOUT_CRITICAL]}" VALUE="$(format_seconds "$TIMEOUT_CRITICAL_VALUE")"
            ;;
        POSITION)
            i18n_template "${MSG[ITEM_POSITION]}" VALUE="$(position_label "$POSITION_X" "$POSITION_Y")"
            ;;
        GROUPING)
            i18n_template "${MSG[ITEM_GROUPING]}" STATE="$(state_label "$GROUPING_VALUE")"
            ;;
        HIDE_ON_ACTION)
            i18n_template "${MSG[ITEM_HIDE_ON_ACTION]}" STATE="$(state_label "$HIDE_ACTION_VALUE")"
            ;;
        HIDE_ON_CLEAR)
            i18n_template "${MSG[ITEM_HIDE_ON_CLEAR]}" STATE="$(state_label "$HIDE_CLEAR_VALUE")"
            ;;
        RELATIVE_TIMESTAMPS)
            i18n_template "${MSG[ITEM_RELATIVE_TIMESTAMPS]}" STATE="$(state_label "$RELATIVE_VALUE")"
            ;;
        IMAGE_VISIBILITY)
            i18n_template "${MSG[ITEM_IMAGE_VISIBILITY]}" VALUE="$(image_label "$IMAGE_VISIBILITY")"
            ;;
        TWO_FA_ACTION)
            i18n_template "${MSG[ITEM_2FA_ACTION]}" STATE="$(state_label "$TWO_FA_VALUE")"
            ;;
        RESET)
            printf '%s\n' "${MSG[ITEM_RESET]}"
            ;;
    esac
}

declare -a MENU_LINES=()
declare -a MENU_IDS=()

for id in "${ORDER[@]}"; do
    MENU_LINES+=("${ICONS[$id]} $(label_for "$id")")
    MENU_IDS+=("$id")
done

MAX_WIDTH=$(printf '%s\n' "${MENU_LINES[@]}" |
    awk '{ n = length($0) - 1 + 3; if (n > m) m = n } END { print m+0 }')

pkill -x fuzzel 2>/dev/null || true

SELECTED=$(printf '%s\n' "${MENU_LINES[@]}" |
    fuzzel --dmenu --anchor=top-right --log-no-syslog --minimal-lines \
        --width="$MAX_WIDTH" --hide-prompt "$@") || break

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

write_failed() {
    notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_FAILED]}"
    log ERROR "Could not write SwayNC configuration: $SWAYNC_CONFIG"
    exit 1
}

notify_saved() {  # notify_saved <label> <value>
    if reload_config; then
        notify_ok "${MSG[NOTIFY_TITLE]}" \
            "$(i18n_template "${MSG[MSG_SAVED]}" LABEL="$1" VALUE="$2")"
    else
        notify_warn "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_RELOAD_FAILED]}"
    fi
}

case "$SELECTED_ID" in
    DND)
        if [ "$DND_STATE" = "unknown" ]; then
            notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_SWAYNC_UNAVAILABLE]}"
            log WARN "SwayNC DND state is unavailable"
            exit 1
        fi

        NEW_VALUE=true
        [ "$DND_STATE" = "true" ] && NEW_VALUE=false

        if ! dnd_set "$NEW_VALUE"; then
            notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_SWAYNC_UNAVAILABLE]}"
            log ERROR "Could not change the SwayNC DND state"
            exit 1
        fi

        notify_ok "${MSG[NOTIFY_TITLE]}" \
            "$(i18n_template "${MSG[MSG_SAVED]}" \
                LABEL="${MSG[NAME_DND]}" VALUE="$(state_label "$NEW_VALUE")")"
        log INFO "Do Not Disturb set to $NEW_VALUE"
        ;;
    TIMEOUT|TIMEOUT_LOW|TIMEOUT_CRITICAL)
        case "$SELECTED_ID" in
            TIMEOUT)
                value=$(choose_seconds "${MSG[PROMPT_TIMEOUT]}" "$TIMEOUT_VALUE" \
                    3 5 10 15 30 60) || break
                [ "$value" = "$TIMEOUT_VALUE" ] && continue
                swaync_set_int timeout "$value" || write_failed
                label="${MSG[NAME_TIMEOUT]}"
                ;;
            TIMEOUT_LOW)
                value=$(choose_seconds "${MSG[PROMPT_TIMEOUT_LOW]}" "$TIMEOUT_LOW_VALUE" \
                    1 3 5 10 15 30) || break
                [ "$value" = "$TIMEOUT_LOW_VALUE" ] && continue
                swaync_set_int timeout-low "$value" || write_failed
                label="${MSG[NAME_TIMEOUT_LOW]}"
                ;;
            TIMEOUT_CRITICAL)
                value=$(choose_seconds "${MSG[PROMPT_TIMEOUT_CRITICAL]}" "$TIMEOUT_CRITICAL_VALUE" \
                    0 5 10 15 30 60) || break
                [ "$value" = "$TIMEOUT_CRITICAL_VALUE" ] && continue
                swaync_set_int timeout-critical "$value" || write_failed
                label="${MSG[NAME_TIMEOUT_CRITICAL]}"
                ;;
        esac

        notify_saved "$label" "$(format_seconds "$value")"
        log INFO "$SELECTED_ID set to $value seconds"
        ;;
    POSITION)
        choose_position || break
        if [ "$SELECTED_X" = "$POSITION_X" ] && [ "$SELECTED_Y" = "$POSITION_Y" ]; then
            continue
        fi
        swaync_update '.positionX = $x | .positionY = $y' \
            --arg x "$SELECTED_X" --arg y "$SELECTED_Y" || write_failed
        notify_saved "${MSG[NAME_POSITION]}" \
            "$(position_label "$SELECTED_X" "$SELECTED_Y")"
        log INFO "Notification position set to $SELECTED_X/$SELECTED_Y"
        ;;
    GROUPING|HIDE_ON_ACTION|HIDE_ON_CLEAR|RELATIVE_TIMESTAMPS|TWO_FA_ACTION)
        case "$SELECTED_ID" in
            GROUPING)
                key=notification-grouping
                current=$GROUPING_VALUE
                label="${MSG[NAME_GROUPING]}"
                ;;
            HIDE_ON_ACTION)
                key=hide-on-action
                current=$HIDE_ACTION_VALUE
                label="${MSG[NAME_HIDE_ON_ACTION]}"
                ;;
            HIDE_ON_CLEAR)
                key=hide-on-clear
                current=$HIDE_CLEAR_VALUE
                label="${MSG[NAME_HIDE_ON_CLEAR]}"
                ;;
            RELATIVE_TIMESTAMPS)
                key=relative-timestamps
                current=$RELATIVE_VALUE
                label="${MSG[NAME_RELATIVE_TIMESTAMPS]}"
                ;;
            TWO_FA_ACTION)
                key=notification-2fa-action
                current=$TWO_FA_VALUE
                label="${MSG[NAME_2FA_ACTION]}"
                ;;
        esac

        NEW_VALUE=true
        [ "$current" = "true" ] && NEW_VALUE=false
        swaync_set_bool "$key" "$NEW_VALUE" || write_failed
        notify_saved "$label" "$(state_label "$NEW_VALUE")"
        log INFO "$key set to $NEW_VALUE"
        ;;
    IMAGE_VISIBILITY)
        choose_image || break
        [ "$SELECTED_IMAGE" = "$IMAGE_VISIBILITY" ] && continue
        swaync_set_string image-visibility "$SELECTED_IMAGE" || write_failed
        notify_saved "${MSG[NAME_IMAGE_VISIBILITY]}" "$(image_label "$SELECTED_IMAGE")"
        log INFO "Notification image visibility set to $SELECTED_IMAGE"
        ;;
    RESET)
        swaync_reset || write_failed
        if reload_config; then
            notify_ok "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_RESET]}"
        else
            notify_warn "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_RELOAD_FAILED]}"
        fi
        log INFO "Notification settings restored to defaults"
        ;;
esac
done

exit 0
