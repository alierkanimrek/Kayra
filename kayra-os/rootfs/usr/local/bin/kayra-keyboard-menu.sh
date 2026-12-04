#!/usr/bin/env bash
#
# kayra-keyboard-menu.sh - Keyboard settings menu for Kayra OS.
#
# Opens the "Keyboard" submenu of the system menu. It contains the keyboard
# layout chooser and the advanced settings of the "input type:keyboard" block
# in ~/.config/sway/input-keyboard.conf:
#   keyboard layout (kayra-keyboard-settings.sh)
#   key repeat delay and repeat rate
#   XKB options
#   NumLock at startup
#
# The layout entry starts kayra-keyboard-settings.sh. The other entries edit
# the matching directive in place, keep the rest of the file unchanged and
# reload the sway configuration.
#
# The XKB menu offers a short list of common options and a free text entry for
# any other option code.
#
# Usage: kayra-keyboard-menu.sh [fuzzel parameters...]
#
# Used commands: fuzzel, pkill, awk, jq, mktemp, mv, stat, chown, swaymsg, printf
# Used libraries: admin.sh, i18n.sh, klog.sh, notify.sh, keyboard-client.sh
#

set -uo pipefail
export LC_ALL=C.UTF-8

source /usr/local/lib/kayra/i18n.sh
declare -n MSG=i18n_KEYBOARD_MENU

source /usr/local/lib/kayra/admin.sh
source /usr/local/lib/kayra/klog.sh
source /usr/local/lib/kayra/notify.sh
source /usr/local/lib/kayra/keyboard-client.sh

# KAYRA_DATA_DIR is a development override; the installed files live below
# /usr/local/share/kayra/data.
DATA_DIR="${KAYRA_DATA_DIR:-/usr/local/share/kayra/data}"
LAYOUT_DATA="$DATA_DIR/keyboard-data"
CONFIG_FILE="$HOME/.config/sway/input-keyboard.conf"

# Material Symbols used in the menu and the notifications.
ICON_CHECK=$(printf '%b' '\U000E5E0')
ICON_KEYBOARD=$(printf '%b' '\U000E30C')
ICON_DELAY=$(printf '%b' '\U000E425')
ICON_RATE=$(printf '%b' '\U000E9E4')
ICON_XKB=$(printf '%b' '\U000E8B8')
ICON_NUMLOCK=$(printf '%b' '\U000E9F6')
ICON_CLEAR=$(printf '%b' '\U000E872')
ICON_ADD=$(printf '%b' '\U000E145')
ICON_SYSTEM=$(printf '%b' '\U000E8B8')

# Keep the dmenu windows on screen. Long custom option strings must not make
# the window wider than the monitor.
MAX_MENU_WIDTH=80
MAX_ENTRY_CHARS=78

# Common XKB options; the labels live in keyboard_xkb_options (lang/*.sh).
declare -a COMMON_XKB_OPTIONS=(
    caps:escape
    caps:swapescape
    ctrl:nocaps
    ctrl:swapcaps
    grp:alt_shift_toggle
    grp:win_space_toggle
    grp:ctrl_shift_toggle
    compose:ralt
    compose:menu
    lv3:ralt_switch
    terminate:ctrl_alt_bksp
    shift:both_capslock
)

NOTIFY_ICON="$ICON_KEYBOARD"

# Current values, filled by read_keyboard_conf().
REPEAT_DELAY=500
REPEAT_RATE=25
NUMLOCK=disabled
XKB_OPTIONS=""
CURRENT_LAYOUT=""
CURRENT_VARIANT=""

normalize_int() {  # normalize_int <value> <default> <min> <max>
    local value=${1:-} default=$2 min=$3 max=$4

    [[ $value =~ ^[0-9]+$ ]] || value=$default
    value=$((10#$value))
    (( value < min )) && value=$min
    (( value > max )) && value=$max
    printf '%s\n' "$value"
}

trim() {
    local s=$1
    s="${s#"${s%%[![:space:]]*}"}"
    s="${s%"${s##*[![:space:]]}"}"
    printf '%s' "$s"
}

# Limit the window width to a value that fits on the screen.
clamp_width() {
    local width=$1
    (( width > MAX_MENU_WIDTH )) && width=$MAX_MENU_WIDTH
    printf '%s\n' "$width"
}

# Shorten a menu entry so its width stays inside the monitor.
truncate_text() {  # truncate_text <text> <max characters>
    local text=$1 max=$2
    if (( ${#text} > max )); then
        printf '%s…\n' "${text:0:max-1}"
    else
        printf '%s\n' "$text"
    fi
}

valid_xkb_option_code() {
    [[ $1 =~ ^[A-Za-z0-9_:.+-]+$ ]]
}

# Read one line of free text from the user.
ask_text() {
    local prompt=$1
    pkill -x fuzzel 2>/dev/null || true
    fuzzel --dmenu --anchor=top-right --prompt-only="$prompt" \
        --log-no-syslog --minimal-lines 2>/dev/null || true
}

# Read the keyboard directives from the first input type:keyboard block.
read_keyboard_conf() {
    local key value

    REPEAT_DELAY=500
    REPEAT_RATE=25
    NUMLOCK=disabled
    XKB_OPTIONS=""
    CURRENT_LAYOUT=""
    CURRENT_VARIANT=""

    [[ -f $CONFIG_FILE ]] || return 0

    while IFS='=' read -r key value; do
        case "$key" in
            repeat_delay) REPEAT_DELAY=$(normalize_int "$value" 500 50 2000) ;;
            repeat_rate) REPEAT_RATE=$(normalize_int "$value" 25 1 100) ;;
            xkb_numlock) [[ $value == enabled ]] && NUMLOCK=enabled || NUMLOCK=disabled ;;
            xkb_options) XKB_OPTIONS=$value ;;
            xkb_layout) CURRENT_LAYOUT=$value ;;
            xkb_variant) CURRENT_VARIANT=$value ;;
        esac
    done < <(
        awk '
            BEGIN { in_block = 0 }
            /^[[:space:]]*input[[:space:]]+type:keyboard[[:space:]]*\{/ {
                in_block = 1
                next
            }
            in_block && /^[[:space:]]*\}/ {
                in_block = 0
                next
            }
            in_block && /^[[:space:]]*(repeat_delay|repeat_rate|xkb_numlock|xkb_options|xkb_layout|xkb_variant)([[:space:]]|$)/ {
                line = $0
                sub(/^[[:space:]]*/, "", line)
                key = line
                sub(/[[:space:]].*/, "", key)
                value = line
                sub(/^[^[:space:]]+[[:space:]]*/, "", value)
                sub(/[[:space:]]+$/, "", value)
                sub(/^"/, "", value)
                sub(/"$/, "", value)
                print key "=" value
            }
        ' "$CONFIG_FILE"
    )
}

layout_name() {
    local value=""

    if [[ -n $CURRENT_LAYOUT && -f $LAYOUT_DATA ]]; then
        value=$(awk -F'|' -v want_layout="$CURRENT_LAYOUT" -v want_variant="$CURRENT_VARIANT" '
            {
                name = $1
                sub(/^[[:space:]]+/, "", name)
                sub(/[[:space:]]+$/, "", name)
                if ($2 == want_layout && $3 == want_variant) {
                    print name
                    exit
                }
            }
        ' "$LAYOUT_DATA")
    fi

    printf '%s\n' "${value:-${CURRENT_LAYOUT:-${MSG[VALUE_NONE]}}}"
}

format_ms() {
    i18n_template "${MSG[VALUE_MS]}" VALUE="$1"
}

format_rate() {
    i18n_template "${MSG[VALUE_PER_SECOND]}" VALUE="$1"
}

format_state() {
    if [[ $1 == enabled ]]; then
        printf '%s\n' "${MSG[VALUE_ON]}"
    else
        printf '%s\n' "${MSG[VALUE_OFF]}"
    fi
}

format_xkb_options() {
    if [[ -z $XKB_OPTIONS ]]; then
        printf '%s\n' "${MSG[VALUE_NONE]}"
    else
        printf '%s\n' "$XKB_OPTIONS"
    fi
}

# Validate a value before it is written to the sway configuration.
valid_keyboard_value() {  # valid_keyboard_value <key> <value>
    local key=$1 value=$2

    case "$key" in
        repeat_delay)
            [[ $value =~ ^[0-9]+$ ]] || return 1
            (( 10#$value >= 50 && 10#$value <= 2000 ))
            ;;
        repeat_rate)
            [[ $value =~ ^[0-9]+$ ]] || return 1
            (( 10#$value >= 1 && 10#$value <= 100 ))
            ;;
        xkb_numlock)
            [[ $value == enabled || $value == disabled ]]
            ;;
        xkb_options)
            # XKB option lists are comma separated codes.
            [[ $value =~ ^[A-Za-z0-9_:,.+-]*$ ]]
            ;;
        *)
            return 1
            ;;
    esac
}

# Write one directive to the input type:keyboard block. Existing lines are
# replaced, missing lines are inserted before the closing brace. An empty
# xkb_options value removes the line. The rest of the file is kept unchanged.
write_keyboard_setting() {  # write_keyboard_setting <key> <value>
    local key=$1 value=$2 tmp quoted=0 mode owner

    case "$key" in
        xkb_options) quoted=1 ;;
        repeat_delay|repeat_rate|xkb_numlock) ;;
        *) return 1 ;;
    esac

    valid_keyboard_value "$key" "$value" || return 1

    if [[ ! -f $CONFIG_FILE ]]; then
        return 1
    fi

    mode=$(stat -c '%a' "$CONFIG_FILE") || return 1
    owner=$(stat -c '%u:%g' "$CONFIG_FILE") || return 1

    tmp=$(mktemp "${TMPDIR:-/tmp}/kayra-keyboard.XXXXXX") || return 1

    awk -v key="$key" -v value="$value" -v quoted="$quoted" '
        function emit() {
            if (quoted == 1) {
                if (value != "")
                    printf "    %s \"%s\"\n", key, value
            } else {
                printf "    %s %s\n", key, value
            }
        }
        BEGIN { in_block = 0; has_block = 0; found = 0 }
        /^[[:space:]]*input[[:space:]]+type:keyboard[[:space:]]*\{/ {
            in_block = 1
            has_block = 1
            print
            next
        }
        in_block && /^[[:space:]]*\}/ {
            if (!found)
                emit()
            in_block = 0
            print
            next
        }
        in_block && $0 ~ "^[[:space:]]*" key "([[:space:]]|$)" {
            emit()
            found = 1
            next
        }
        { print }
        END {
            if (!has_block && (quoted == 0 || value != "")) {
                print ""
                print "input type:keyboard {"
                emit()
                print "}"
            }
        }
    ' "$CONFIG_FILE" >"$tmp"

    if ! mv -- "$tmp" "$CONFIG_FILE"; then
        rm -f -- "$tmp"
        return 1
    fi

    chmod "$mode" "$CONFIG_FILE" 2>/dev/null || true
    chown "$owner" "$CONFIG_FILE" 2>/dev/null || true
    return 0
}

apply_setting() {  # apply_setting <key> <value> <label-key> <display-value>
    local key=$1 value=$2 label_key=$3 display=$4 label

    if [[ ! -f $CONFIG_FILE ]]; then
        log ERROR "The keyboard config file is missing: $CONFIG_FILE"
        notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_CONFIG_NOT_FOUND]}"
        return 1
    fi

    if ! write_keyboard_setting "$key" "$value"; then
        log ERROR "Could not write $key to $CONFIG_FILE"
        notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_FAILED]}"
        return 1
    fi

    log INFO "Keyboard setting $key set to $value"

    if ! swaymsg reload >/dev/null 2>&1; then
        log WARN "Failed to reload the sway configuration (swaymsg is not available)"
        notify_warn "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_RELOAD_FAILED]}"
        return 0
    fi

    label="${keyboard_menu[$label_key]:-$label_key}"
    notify_ok "${MSG[NOTIFY_TITLE]}" \
        "$(i18n_template "${MSG[MSG_SAVED]}" LABEL="$label" VALUE="$display")"
    return 0
}

# Show a short fixed list and print the selected value. The current value is
# marked with the check icon.
choose_value() {  # choose_value <prompt> <current> <value...>
    local prompt=$1 current=$2 value
    shift 2

    local -a lines=() values=()
    local -a all=( "$current" )

    for value in "$@"; do
        [[ $value == "$current" ]] && continue
        all+=("$value")
    done

    for value in "${all[@]}"; do
        [[ -n $value ]] || continue
        if [[ $value == "$current" ]]; then
            lines+=("$ICON_CHECK $value")
        else
            lines+=("$value")
        fi
        values+=("$value")
    done

    local max_width prompt_width selected
    max_width=$(printf '%s\n' "${lines[@]}" |
        awk '{ n = length($0) - 1 + 3; if (n > m) m = n } END { print m+0 }')
    prompt_width=$(( ${#prompt} + 1 ))
    (( prompt_width > max_width )) && max_width=$prompt_width
    max_width=$(clamp_width "$max_width")

    pkill -x fuzzel 2>/dev/null || true

    selected=$(printf '%s\n' "${lines[@]}" |
        fuzzel --dmenu --anchor=top-right --log-no-syslog --minimal-lines \
            --width="$max_width" --prompt="$prompt") || return 1

    [[ -z $selected ]] && return 1
    selected="${selected#"$ICON_CHECK "}"
    printf '%s\n' "$selected"
}

# Interactive multi-select menu for common XKB options. The menu also accepts
# free text for any other option code. The selection is written only when
# "Apply" is chosen; cancelling leaves the configuration untouched.
edit_xkb_options() {
    local item code desc line selected i index id found text valid token
    local -a current=() codes=() descriptions=() lines=() values=() next=() parts=()
    local -A seen=() known=() active=()

    # Split the current comma separated option list and drop duplicates.
    IFS=',' read -r -a current <<<"$XKB_OPTIONS"
    for item in "${current[@]}"; do
        item=$(trim "$item")
        [[ -n $item ]] || continue
        [[ -n ${seen[$item]:-} ]] && continue
        seen[$item]=1
        next+=("$item")
    done
    current=("${next[@]}")

    while :; do
        lines=()
        values=()
        codes=()
        descriptions=()
        known=()
        active=()

        # Common options first, then options that are only in the config.
        for item in "${COMMON_XKB_OPTIONS[@]}"; do
            codes+=("$item")
            descriptions+=("${keyboard_xkb_options[$item]:-}")
            known[$item]=1
        done
        for item in "${current[@]}"; do
            [[ -n ${known[$item]:-} ]] && continue
            codes+=("$item")
            descriptions+=("${MSG[VALUE_CUSTOM]}")
            known[$item]=1
        done

        for item in "${current[@]}"; do
            active[$item]=1
        done

        lines+=("${ICON_CHECK} ${MSG[ACTION_APPLY]}")
        values+=("__apply__")
        lines+=("${ICON_ADD} ${MSG[ACTION_ADD_CUSTOM]}")
        values+=("__custom__")

        if (( ${#current[@]} > 0 )); then
            lines+=("${ICON_CLEAR} ${MSG[ACTION_CLEAR]}")
            values+=("__clear__")
        fi

        for i in "${!codes[@]}"; do
            code=${codes[$i]}
            desc=${descriptions[$i]}
            if [[ -n $desc ]]; then
                line="$code — $desc"
            else
                line="$code"
            fi
            line=$(truncate_text "$line" "$MAX_ENTRY_CHARS")
            if [[ -n ${active[$code]:-} ]]; then
                lines+=("${ICON_CHECK} ${line}")
            else
                lines+=("${line}")
            fi
            values+=("$code")
        done

        local max_width prompt_width
        max_width=$(printf '%s\n' "${lines[@]}" |
            awk '{ n = length($0) - 1 + 3; if (n > m) m = n } END { print m+0 }')
        prompt_width=$(( ${#MSG[PROMPT_XKB_OPTIONS]} + 1 ))
        (( prompt_width > max_width )) && max_width=$prompt_width
        max_width=$(clamp_width "$max_width")

        pkill -x fuzzel 2>/dev/null || true
        selected=$(printf '%s\n' "${lines[@]}" |
            fuzzel --dmenu --anchor=top-right --log-no-syslog \
                --width="$max_width" --prompt="${MSG[PROMPT_XKB_OPTIONS]}") || return 0

        [[ -z $selected ]] && return 0

        index=-1
        for i in "${!lines[@]}"; do
            if [[ ${lines[$i]} == "$selected" ]]; then
                index=$i
                break
            fi
        done
        (( index < 0 )) && continue

        id=${values[$index]}

        case "$id" in
            __apply__)
                local joined
                joined=$(IFS=,; printf '%s' "${current[*]}")
                if [[ $joined == "$XKB_OPTIONS" ]]; then
                    return 0
                fi
                if [[ -z $joined ]]; then
                    apply_setting xkb_options "" XKB_OPTIONS "${MSG[VALUE_NONE]}" || return 1
                else
                    apply_setting xkb_options "$joined" XKB_OPTIONS "$joined" || return 1
                fi
                return 0
                ;;
            __custom__)
                text=$(ask_text "${MSG[PROMPT_CUSTOM_XKB]}")
                [[ -z $text ]] && continue
                valid=1
                next=("${current[@]}")
                IFS=',' read -r -a parts <<<"$text"
                for token in "${parts[@]}"; do
                    token=$(trim "$token")
                    [[ -n $token ]] || continue
                    if ! valid_xkb_option_code "$token"; then
                        valid=0
                        log ERROR "Invalid XKB option: $token"
                        notify_error "${MSG[NOTIFY_TITLE]}" \
                            "$(i18n_template "${MSG[MSG_INVALID_XKB_OPTION]}" VALUE="$token")"
                        break
                    fi
                    found=0
                    for item in "${next[@]}"; do
                        if [[ $item == "$token" ]]; then
                            found=1
                            break
                        fi
                    done
                    if (( !found )); then
                        next+=("$token")
                    fi
                done
                if (( valid )); then
                    current=("${next[@]}")
                fi
                continue
                ;;
            __clear__)
                current=()
                continue
                ;;
            *)
                found=0
                next=()
                for item in "${current[@]}"; do
                    if [[ $item == "$id" ]]; then
                        found=1
                    else
                        next+=("$item")
                    fi
                done
                if (( !found )); then
                    next+=("$id")
                fi
                current=("${next[@]}")
                continue
                ;;
        esac
    done
}

apply_layout_to_system() {
    local layout=$CURRENT_LAYOUT variant=$CURRENT_VARIANT display msg

    if [[ -z $layout ]]; then
        log ERROR "No keyboard layout is configured in $CONFIG_FILE"
        notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_NO_LAYOUT]}"
        return 1
    fi

    display=$(layout_name)

    if ! keyboard_apply_system "$layout" "$variant"; then
        log ERROR "kayra-keyboard-services is not reachable"
        notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_SERVICE_DOWN]}"
        return 1
    fi

    if keyboard_result_ok; then
        notify_ok "${MSG[NOTIFY_TITLE]}" \
            "$(i18n_template "${MSG[MSG_SYSTEM_APPLIED]}" LAYOUT="$display")"
        log INFO "System keyboard layout applied: layout=$layout variant=$variant"
        return 0
    fi

    msg=$(jq -r '.msg // empty' <<<"$KEYBOARD_RES" 2>/dev/null)
    log ERROR "Could not apply the system keyboard layout: $msg"
    notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_SYSTEM_FAILED]}: $msg"
    return 1
}

declare -a ORDER=(
    LAYOUT
    REPEAT_DELAY
    REPEAT_RATE
    XKB_OPTIONS
    NUMLOCK
)
if is_kayra_admin; then
    ORDER+=(APPLY_SYSTEM)
fi

declare -A ICONS=(
    [LAYOUT]="$ICON_KEYBOARD"
    [REPEAT_DELAY]="$ICON_DELAY"
    [REPEAT_RATE]="$ICON_RATE"
    [XKB_OPTIONS]="$ICON_XKB"
    [NUMLOCK]="$ICON_NUMLOCK"
    [APPLY_SYSTEM]="$ICON_SYSTEM"
)

label_for() {  # label_for <id>
    local label="${keyboard_menu[$1]:-$1}"
    local value

    if [[ $1 == APPLY_SYSTEM ]]; then
        truncate_text "$label" "$MAX_ENTRY_CHARS"
        return
    fi

    case "$1" in
        LAYOUT)
            value=$(layout_name)
            ;;
        REPEAT_DELAY)
            value=$(format_ms "$REPEAT_DELAY")
            ;;
        REPEAT_RATE)
            value=$(format_rate "$REPEAT_RATE")
            ;;
        XKB_OPTIONS)
            value=$(format_xkb_options)
            ;;
        NUMLOCK)
            value=$(format_state "$NUMLOCK")
            ;;
    esac

    truncate_text "$(i18n_template "${MSG[ITEM_FORMAT]}" LABEL="$label" VALUE="$value")" \
        "$MAX_ENTRY_CHARS"
}

build_menu() {
    local id

    MENU_LINES=()
    MENU_IDS=()

    for id in "${ORDER[@]}"; do
        MENU_LINES+=("${ICONS[$id]} $(label_for "$id")")
        MENU_IDS+=("$id")
    done
}

read_keyboard_conf
build_menu

MAX_WIDTH=$(printf '%s\n' "${MENU_LINES[@]}" |
    awk '{ n = length($0) - 1 + 3; if (n > m) m = n } END { print m+0 }')
MAX_WIDTH=$(clamp_width "$MAX_WIDTH")

pkill -x fuzzel 2>/dev/null || true

SELECTED=$(printf '%s\n' "${MENU_LINES[@]}" |
    fuzzel --dmenu --anchor=top-right --log-no-syslog --minimal-lines \
        --lines="${#MENU_LINES[@]}" --width="$MAX_WIDTH" --hide-prompt "$@") || true

[[ -z $SELECTED ]] && exit 0

SELECTED_INDEX=-1
for i in "${!MENU_LINES[@]}"; do
    if [[ ${MENU_LINES[$i]} == "$SELECTED" ]]; then
        SELECTED_INDEX=$i
        break
    fi
done

(( SELECTED_INDEX < 0 )) && exit 0
SELECTED_ID="${MENU_IDS[$SELECTED_INDEX]}"
[[ -n $SELECTED_ID ]] || exit 0

case "$SELECTED_ID" in
    LAYOUT)
        "/usr/local/bin/kayra-keyboard-settings.sh" &
        ;;
    REPEAT_DELAY)
        value=$(choose_value "${MSG[PROMPT_REPEAT_DELAY]}" "$REPEAT_DELAY" \
            150 200 250 300 400 500 600 750 1000) || exit 0
        [[ -z $value ]] && exit 0
        [[ $value == "$REPEAT_DELAY" ]] && exit 0
        REPEAT_DELAY=$value
        apply_setting repeat_delay "$value" REPEAT_DELAY "$(format_ms "$value")" || exit 1
        ;;
    REPEAT_RATE)
        value=$(choose_value "${MSG[PROMPT_REPEAT_RATE]}" "$REPEAT_RATE" \
            15 20 25 30 35 40 50) || exit 0
        [[ -z $value ]] && exit 0
        [[ $value == "$REPEAT_RATE" ]] && exit 0
        REPEAT_RATE=$value
        apply_setting repeat_rate "$value" REPEAT_RATE "$(format_rate "$value")" || exit 1
        ;;
    XKB_OPTIONS)
        edit_xkb_options || exit 1
        ;;
    NUMLOCK)
        value=$(choose_value "${MSG[PROMPT_NUMLOCK]}" "$NUMLOCK" enabled disabled) || exit 0
        [[ -z $value ]] && exit 0
        [[ $value == "$NUMLOCK" ]] && exit 0
        NUMLOCK=$value
        apply_setting xkb_numlock "$value" NUMLOCK "$(format_state "$value")" || exit 1
        ;;
    APPLY_SYSTEM)
        apply_layout_to_system || exit 1
        ;;
esac

exit 0