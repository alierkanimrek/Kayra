#!/usr/bin/env bash
#
# input-conf.sh - Kayra OS input device configuration helper (source it; do not execute).
#
# Reads and writes the sway input configuration fragments of the current user:
#   ~/.config/sway/input-touchpad.conf   input type:touchpad
#   ~/.config/sway/input-pointer.conf    input type:pointer
#   ~/.config/sway/input-touch.conf      input type:touch
#   ~/.config/sway/input-devices.conf    input "<identifier>"
#
# The functions keep every other line of the file unchanged, so comments and
# settings that belong to other tools survive an update. Writes are atomic and
# the files keep mode 0644.
#
# Usage in a script:
#   source /usr/local/lib/kayra/input-conf.sh
#   input_conf_ensure
#   input_conf_get      <file> <selector> <key>
#   input_conf_set      <file> <selector> <key> <value>
#   input_conf_unset    <file> <selector> <key>
#   input_conf_remove_block <file> <selector>
#   input_conf_clear_blocks <file>
#   input_conf_list_device_selectors <file>
#   input_conf_effective <scope> <key>
#   input_conf_available <scope> <key>
#   input_conf_outputs
#   input_conf_scope_exists <scope>
#   input_conf_write    <scope> <key> <value>
#   input_conf_reset    <scope>
#   input_conf_clear_all
#   input_conf_reload
#
# Scope values: touchpad, pointer, touch, device:<identifier>
# The effective value is read from the user configuration first; when the key
# is not set there, the current libinput value from "swaymsg -t get_inputs" is
# returned. That keeps the menus in sync with the running session without
# hard coding the libinput defaults.
#
# input_conf_write returns 0 on success, 1 when the setting could not be
# written and 2 when the setting was written but "swaymsg reload" failed.
#
# Used commands: awk, sed, grep, mktemp, mv, chmod, swaymsg, jq, printf
#

INPUT_CONF_DIR="${HOME:-}/.config/sway"
INPUT_CONF_TOUCHPAD="$INPUT_CONF_DIR/input-touchpad.conf"
INPUT_CONF_POINTER="$INPUT_CONF_DIR/input-pointer.conf"
INPUT_CONF_TOUCH="$INPUT_CONF_DIR/input-touch.conf"
INPUT_CONF_DEVICES="$INPUT_CONF_DIR/input-devices.conf"

# Supported sway input keys. Keep this list in sync with the menu scripts.
INPUT_CONF_KEYS="tap tap_button_map natural_scroll dwt dwtp middle_emulation
scroll_method scroll_button scroll_button_lock scroll_factor accel_profile
pointer_accel left_handed click_method clickfinger_button_map drag drag_lock
events map_to_output map_to_region map_from_region calibration_matrix
rotation_angle"

# input_conf_valid_key <key>
input_conf_valid_key() {
    case "$1" in
        tap|tap_button_map|natural_scroll|dwt|dwtp|middle_emulation)
            return 0 ;;
        scroll_method|scroll_button|scroll_button_lock|scroll_factor)
            return 0 ;;
        accel_profile|pointer_accel|left_handed|click_method)
            return 0 ;;
        clickfinger_button_map|drag|drag_lock|events)
            return 0 ;;
        map_to_output|map_to_region|map_from_region|calibration_matrix)
            return 0 ;;
        rotation_angle)
            return 0 ;;
    esac
    return 1
}

# input_conf_valid_selector <selector>
# A selector is either type:<type> or an identifier from swaymsg -t get_inputs.
input_conf_valid_selector() {
    local selector="${1:-}"
    local re='^[A-Za-z0-9_:.@+*/ -]+$'
    [ -n "$selector" ] || return 1
    case "$selector" in
        *'"'*|*'\'*|*$'\n'*|*$'\r'*)
            return 1 ;;
    esac
    [[ $selector =~ $re ]] || return 1
    return 0
}

# input_conf_valid_value <key> <value>
# Reject characters that could break the line or the sway parser. Values are
# tokens or short numeric lists; quotes and backslashes are never needed.
input_conf_valid_value() {
    local value="${2:-}"
    local re='^[A-Za-z0-9_.,:+*/xX -]+$'
    [ -n "$value" ] || return 1
    case "$value" in
        *'"'*|*'\'*|*$'\n'*|*$'\r'*)
            return 1 ;;
    esac
    [[ $value =~ $re ]] || return 1
    return 0
}

# input_conf_file_for_scope <scope>
input_conf_file_for_scope() {
    case "$1" in
        touchpad) printf '%s\n' "$INPUT_CONF_TOUCHPAD" ;;
        pointer)  printf '%s\n' "$INPUT_CONF_POINTER" ;;
        touch)    printf '%s\n' "$INPUT_CONF_TOUCH" ;;
        device:*) printf '%s\n' "$INPUT_CONF_DEVICES" ;;
        *) return 1 ;;
    esac
}

# input_conf_selector_for_scope <scope>
input_conf_selector_for_scope() {
    case "$1" in
        touchpad) printf '%s\n' "type:touchpad" ;;
        pointer)  printf '%s\n' "type:pointer" ;;
        touch)    printf '%s\n' "type:touch" ;;
        device:*) printf '%s\n' "${1#device:}" ;;
        *) return 1 ;;
    esac
}

# input_conf_type_for_scope <scope>
# Prints the sway input type, or nothing for an exact device selector.
input_conf_type_for_scope() {
    case "$1" in
        touchpad) printf '%s\n' "touchpad" ;;
        pointer)  printf '%s\n' "pointer" ;;
        touch)    printf '%s\n' "touch" ;;
        device:*) printf '%s\n' "" ;;
        *) return 1 ;;
    esac
}

# input_conf_device_id_for_scope <scope>
input_conf_device_id_for_scope() {
    case "$1" in
        device:*) printf '%s\n' "${1#device:}" ;;
        *) printf '%s\n' "" ;;
    esac
}

# input_conf_ensure
# Creates the four fragments and adds the include lines to the sway config.
input_conf_ensure() {
    [ -n "${HOME:-}" ] || return 1
    mkdir -p "$INPUT_CONF_DIR" || return 1

    _input_conf_seed "$INPUT_CONF_TOUCHPAD" "Touchpad"
    _input_conf_seed "$INPUT_CONF_POINTER" "Mouse / pointer"
    _input_conf_seed "$INPUT_CONF_TOUCH" "Touchscreen"
    _input_conf_seed "$INPUT_CONF_DEVICES" "Per-device overrides"

    _input_conf_ensure_includes
}

# _input_conf_seed <file> <title>
_input_conf_seed() {
    local file="$1" title="$2"
    [ -f "$file" ] && return 0
    printf '%s\n' \
        "### $title input configuration" \
        "# Managed by kayra-input-settings.sh." \
        "# Manual additions are kept; the menu only changes the keys it owns." \
        >"$file" || return 1
    chmod 0644 "$file" 2>/dev/null || true
}

# _input_conf_ensure_includes
_input_conf_ensure_includes() {
    local config="$INPUT_CONF_DIR/config" inc line
    [ -f "$config" ] || return 0

    for inc in \
        input-touchpad.conf \
        input-pointer.conf \
        input-touch.conf \
        input-devices.conf; do
        line="include ~/.config/sway/$inc"
        grep -qxF -- "$line" "$config" && continue
        printf '\n%s\n' "$line" >>"$config" || return 1
    done
    return 0
}

# _input_conf_awk_helpers is inlined in the awk invocations below.
# selector_of() strips "input", the optional quotes and the opening brace.

# input_conf_get <file> <selector> <key>
# Prints the configured value. Returns 1 when the file, block or key is absent.
input_conf_get() {
    local file="$1" selector="$2" key="$3"
    [ -r "$file" ] || return 1
    input_conf_valid_selector "$selector" || return 1
    input_conf_valid_key "$key" || return 1

    awk -v want="$selector" -v key="$key" '
        function strip_quotes(s) {
            gsub(/^"|"$/, "", s)
            return s
        }
        function selector_of(line,   s) {
            if (line !~ /^[[:space:]]*input[[:space:]]+/) return ""
            s = line
            sub(/^[[:space:]]*input[[:space:]]+/, "", s)
            sub(/[[:space:]]*\{.*$/, "", s)
            return strip_quotes(s)
        }
        function trim(s) {
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", s)
            return s
        }
        {
            if (!in_block) {
                if (selector_of($0) == want) in_block = 1
                next
            }
            if ($0 ~ /^[[:space:]]*}/) { in_block = 0; next }
            if ($0 ~ "^[[:space:]]*" key "([[:space:]]|$)") {
                line = $0
                sub("^[[:space:]]*" key "[[:space:]]+", "", line)
                sub(/[[:space:]]*#.*$/, "", line)
                print trim(line)
                found = 1
                exit
            }
        }
        END { exit(found ? 0 : 1) }
    ' "$file"
}

# input_conf_set <file> <selector> <key> <value>
# Creates the block or key when missing and replaces duplicate key lines.
input_conf_set() {
    local file="$1" selector="$2" key="$3" value="$4"
    local tmp

    input_conf_valid_selector "$selector" || return 1
    input_conf_valid_key "$key" || return 1
    input_conf_valid_value "$key" "$value" || return 1

    [ -e "$file" ] || _input_conf_seed "$file" "Input" || return 1
    tmp=$(mktemp "${file}.XXXXXX") || return 1

    if awk -v want="$selector" -v key="$key" -v value="$value" '
        function strip_quotes(s) {
            gsub(/^"|"$/, "", s)
            return s
        }
        function selector_of(line,   s) {
            if (line !~ /^[[:space:]]*input[[:space:]]+/) return ""
            s = line
            sub(/^[[:space:]]*input[[:space:]]+/, "", s)
            sub(/[[:space:]]*\{.*$/, "", s)
            return strip_quotes(s)
        }
        BEGIN { in_block = 0; found = 0; written = 0; quote = (want !~ /^type:/) }
        {
            if (!in_block) {
                if (selector_of($0) == want && $0 ~ /\{/) {
                    found = 1
                    in_block = 1
                    print
                    next
                }
                print
                next
            }

            if ($0 ~ /^[[:space:]]*}/) {
                if (!written) {
                    print "    " key " " value
                    written = 1
                }
                print
                in_block = 0
                next
            }

            if ($0 ~ "^[[:space:]]*" key "([[:space:]]|$)") {
                if (!written) {
                    print "    " key " " value
                    written = 1
                }
                next
            }

            print
        }
        END {
            if (!found) {
                print ""
                if (quote) print "input \"" want "\" {"
                else print "input " want " {"
                print "    " key " " value
                print "}"
            }
        }
    ' "$file" >"$tmp"; then
        chmod 0644 "$tmp" 2>/dev/null || true
        if mv -f -- "$tmp" "$file"; then
            return 0
        fi
    fi

    rm -f -- "$tmp"
    return 1
}

# input_conf_unset <file> <selector> <key>
# Removes every line of the key in the matching block.
input_conf_unset() {
    local file="$1" selector="$2" key="$3"
    local tmp

    [ -r "$file" ] || return 1
    input_conf_valid_selector "$selector" || return 1
    input_conf_valid_key "$key" || return 1
    tmp=$(mktemp "${file}.XXXXXX") || return 1

    if awk -v want="$selector" -v key="$key" '
        function strip_quotes(s) {
            gsub(/^"|"$/, "", s)
            return s
        }
        function selector_of(line,   s) {
            if (line !~ /^[[:space:]]*input[[:space:]]+/) return ""
            s = line
            sub(/^[[:space:]]*input[[:space:]]+/, "", s)
            sub(/[[:space:]]*\{.*$/, "", s)
            return strip_quotes(s)
        }
        BEGIN { in_block = 0 }
        {
            if (!in_block) {
                if (selector_of($0) == want && $0 ~ /\{/) in_block = 1
                print
                next
            }
            if ($0 ~ /^[[:space:]]*}/) {
                in_block = 0
                print
                next
            }
            if ($0 ~ "^[[:space:]]*" key "([[:space:]]|$)") next
            print
        }
    ' "$file" >"$tmp"; then
        chmod 0644 "$tmp" 2>/dev/null || true
        mv -f -- "$tmp" "$file" && return 0
    fi

    rm -f -- "$tmp"
    return 1
}

# input_conf_remove_block <file> <selector>
input_conf_remove_block() {
    local file="$1" selector="$2"
    local tmp

    [ -r "$file" ] || return 1
    input_conf_valid_selector "$selector" || return 1
    tmp=$(mktemp "${file}.XXXXXX") || return 1

    if awk -v want="$selector" '
        function strip_quotes(s) {
            gsub(/^"|"$/, "", s)
            return s
        }
        function selector_of(line,   s) {
            if (line !~ /^[[:space:]]*input[[:space:]]+/) return ""
            s = line
            sub(/^[[:space:]]*input[[:space:]]+/, "", s)
            sub(/[[:space:]]*\{.*$/, "", s)
            return strip_quotes(s)
        }
        BEGIN { skip = 0 }
        {
            if (!skip) {
                if (selector_of($0) == want && $0 ~ /\{/) {
                    skip = 1
                    next
                }
                print
                next
            }
            if ($0 ~ /^[[:space:]]*}/) skip = 0
            next
        }
    ' "$file" >"$tmp"; then
        chmod 0644 "$tmp" 2>/dev/null || true
        mv -f -- "$tmp" "$file" && return 0
    fi

    rm -f -- "$tmp"
    return 1
}

# input_conf_clear_blocks <file>
# Removes every input block, keeping comments and unrelated lines.
input_conf_clear_blocks() {
    local file="$1"
    local tmp

    [ -r "$file" ] || return 0
    tmp=$(mktemp "${file}.XXXXXX") || return 1

    if awk '
        BEGIN { skip = 0 }
        {
            if (!skip) {
                if ($0 ~ /^[[:space:]]*input[[:space:]]+/ && $0 ~ /\{/) {
                    skip = 1
                    next
                }
                print
                next
            }
            if ($0 ~ /^[[:space:]]*}/) skip = 0
            next
        }
    ' "$file" >"$tmp"; then
        chmod 0644 "$tmp" 2>/dev/null || true
        mv -f -- "$tmp" "$file" && return 0
    fi

    rm -f -- "$tmp"
    return 1
}

# input_conf_list_device_selectors <file>
# Prints the device identifiers (blocks that do not start with type:).
input_conf_list_device_selectors() {
    local file="$1"
    [ -r "$file" ] || return 0
    awk '
        function strip_quotes(s) {
            gsub(/^"|"$/, "", s)
            return s
        }
        function selector_of(line,   s) {
            if (line !~ /^[[:space:]]*input[[:space:]]+/) return ""
            s = line
            sub(/^[[:space:]]*input[[:space:]]+/, "", s)
            sub(/[[:space:]]*\{.*$/, "", s)
            return strip_quotes(s)
        }
        {
            if (in_block) {
                if ($0 ~ /^[[:space:]]*}/) in_block = 0
                next
            }
            if ($0 ~ /^[[:space:]]*input[[:space:]]+/ && $0 ~ /\{/) {
                sel = selector_of($0)
                if (sel != "" && sel !~ /^type:/) print sel
                in_block = 1
            }
        }
    ' "$file" | sort -u
}

# input_conf_effective <scope> <key>
# Prints the configured value, or the running libinput value when unset.
input_conf_effective() {
    local scope="$1" key="$2"
    local file selector field type id value

    input_conf_valid_key "$key" || return 1
    file=$(input_conf_file_for_scope "$scope") || return 1
    selector=$(input_conf_selector_for_scope "$scope") || return 1

    if value=$(input_conf_get "$file" "$selector" "$key" 2>/dev/null); then
        printf '%s\n' "$value"
        return 0
    fi

    case "$key" in
        tap)                   field=tap ;;
        tap_button_map)        field=tap_button_map ;;
        natural_scroll)        field=natural_scroll ;;
        dwt)                   field=dwt ;;
        dwtp)                  field=dwtp ;;
        middle_emulation)      field=middle_emulation ;;
        scroll_method)         field=scroll_method ;;
        scroll_factor)         field=scroll_factor ;;
        pointer_accel)         field=accel_speed ;;
        left_handed)           field=left_handed ;;
        click_method)          field=click_method ;;
        clickfinger_button_map) field=clickfinger_button_map ;;
        drag)                  field=tap_drag ;;
        drag_lock)             field=tap_drag_lock ;;
        events)                field=send_events ;;
        *) return 1 ;;
    esac

    type=$(input_conf_type_for_scope "$scope") || return 1
    id=$(input_conf_device_id_for_scope "$scope") || return 1

    value=$(input_conf_runtime_json |
        jq -r --arg type "$type" --arg id "$id" --arg field "$field" '
            .[]
            | select(
                ($id != "" and .identifier == $id) or
                ($id == "" and .type == $type)
              )
            | (.libinput // {})[$field] // empty
        ' 2>/dev/null | head -n1)

    [ -n "$value" ] || return 1
    printf '%s\n' "$value"
}

# input_conf_available <scope> <key>
# Prints the values reported by sway/libinput for the key, one per line.
input_conf_available() {
    local scope="$1" key="$2"
    local field type id

    case "$key" in
        tap|dwt|dwtp|natural_scroll|middle_emulation|left_handed|drag|scroll_button_lock)
            printf '%s\n' enabled disabled
            return 0 ;;
        drag_lock)
            printf '%s\n' enabled disabled enabled_sticky
            return 0 ;;
        events)                field=send_events_available ;;
        scroll_method)         field=scroll_methods_available ;;
        click_method)          field=click_methods_available ;;
        tap_button_map)        field=tap_button_map_available ;;
        clickfinger_button_map) field=clickfinger_button_map_available ;;
        accel_profile)         field=accel_profiles ;;
        *) return 1 ;;
    esac

    type=$(input_conf_type_for_scope "$scope") || return 1
    id=$(input_conf_device_id_for_scope "$scope") || return 1

    local values
    values=$(input_conf_runtime_json |
        jq -r --arg type "$type" --arg id "$id" --arg field "$field" '
            .[]
            | select(
                ($id != "" and .identifier == $id) or
                ($id == "" and .type == $type)
              )
            | (.libinput // {})[$field] // empty
            | if type == "array" then .[] else . end
        ' 2>/dev/null)

    if [ -n "$values" ]; then
        printf '%s\n' "$values"
        return 0
    fi

    # Fall back to the values sway accepts when the running session does not
    # report the capability list.
    case "$key" in
        events)
            printf '%s\n' enabled disabled disabled_on_external_mouse ;;
        scroll_method)
            printf '%s\n' none two_finger edge on_button_down ;;
        click_method)
            printf '%s\n' none button_areas clickfinger ;;
        tap_button_map|clickfinger_button_map)
            printf '%s\n' lrm lmr ;;
        accel_profile)
            printf '%s\n' adaptive flat ;;
        *)
            return 1 ;;
    esac
}

# input_conf_outputs
# Prints the active output names (used by map_to_output).
input_conf_outputs() {
    input_conf_runtime_outputs_json |
        jq -r '.[] | select(.active) | .name' 2>/dev/null
}

# input_conf_scope_exists <scope>
input_conf_scope_exists() {
    local scope="$1" type id
    type=$(input_conf_type_for_scope "$scope") || return 1
    id=$(input_conf_device_id_for_scope "$scope") || return 1

    input_conf_runtime_json |
        jq -e --arg type "$type" --arg id "$id" '
            any(.[];
                ($id != "" and .identifier == $id) or
                ($id == "" and .type == $type)
            )
        ' >/dev/null 2>&1
}

# input_conf_runtime_json
input_conf_runtime_json() {
    swaymsg -t get_inputs -r 2>/dev/null
}

# input_conf_runtime_outputs_json
input_conf_runtime_outputs_json() {
    swaymsg -t get_outputs -r 2>/dev/null
}

# input_conf_write <scope> <key> <value>
# Persists the setting and reloads sway. Returns 0, 1 (write) or 2 (reload).
input_conf_write() {
    local scope="$1" key="$2" value="$3"
    local file selector

    file=$(input_conf_file_for_scope "$scope") || return 1
    selector=$(input_conf_selector_for_scope "$scope") || return 1
    input_conf_set "$file" "$selector" "$key" "$value" || return 1
    input_conf_reload || return 2
    return 0
}

# input_conf_reset <scope>
# Removes the settings block of the scope and reloads sway.
input_conf_reset() {
    local scope="$1"
    local file selector

    file=$(input_conf_file_for_scope "$scope") || return 1
    selector=$(input_conf_selector_for_scope "$scope") || return 1
    input_conf_remove_block "$file" "$selector" || return 1
    input_conf_reload || return 2
    return 0
}

# input_conf_clear_all
# Removes every input block from the four fragments and reloads sway.
input_conf_clear_all() {
    local file
    for file in \
        "$INPUT_CONF_TOUCHPAD" \
        "$INPUT_CONF_POINTER" \
        "$INPUT_CONF_TOUCH" \
        "$INPUT_CONF_DEVICES"; do
        input_conf_clear_blocks "$file" || return 1
    done
    input_conf_reload || return 2
    return 0
}

# input_conf_reload
input_conf_reload() {
    swaymsg reload >/dev/null 2>&1
}
