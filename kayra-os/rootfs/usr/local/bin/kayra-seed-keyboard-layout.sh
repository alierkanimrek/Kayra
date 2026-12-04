#!/usr/bin/env bash
#
# kayra-seed-keyboard-layout.sh - seed the user keyboard layout from the greeter.
#
# Runs from kayra-session before the compositor starts. The shipped
# ~/.config/sway/input-keyboard.conf intentionally has no xkb_layout or
# xkb_variant. When the user configuration has no layout yet, the values from
# /etc/greetd/sway-config are copied into it. Existing user choices are never
# overwritten; only a missing layout triggers the seed.
#
# Usage: kayra-seed-keyboard-layout.sh
#
# Used commands: awk, sed, mktemp, mv, stat, chmod, chown, mkdir, cp, printf
# Used libraries: klog.sh
#

set -uo pipefail
export LC_ALL=C.UTF-8

source /usr/local/lib/kayra/klog.sh

GREETER_CONFIG=${GREETER_CONFIG:-/etc/greetd/sway-config}
SKEL_CONFIG=${SKEL_CONFIG:-/etc/skel/.config/sway/input-keyboard.conf}
CONFIG_FILE="$HOME/.config/sway/input-keyboard.conf"

GREETER_LAYOUT=""
GREETER_VARIANT=""

# Read xkb_layout and xkb_variant from the greeter's keyboard block.
read_greeter_layout() {
    local key value

    [[ -r $GREETER_CONFIG ]] || return 1

    while IFS='=' read -r key value; do
        case "$key" in
            xkb_layout) GREETER_LAYOUT=$value ;;
            xkb_variant) GREETER_VARIANT=$value ;;
        esac
    done < <(
        awk '
            BEGIN { in_block = 0 }
            /^[[:space:]]*input[[:space:]]+type:keyboard[[:space:]]*\{/ {
                in_block = 1
                next
            }
            in_block && /^[[:space:]]*\}/ {
                exit
            }
            in_block && /^[[:space:]]*(xkb_layout|xkb_variant)([[:space:]]|$)/ {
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
        ' "$GREETER_CONFIG"
    )

    [[ -n $GREETER_LAYOUT ]]
}

# Return 0 when the user configuration already has a non-empty layout.
user_has_layout() {
    local value

    [[ -f $CONFIG_FILE ]] || return 1

    value=$(awk '
        BEGIN { in_block = 0 }
        /^[[:space:]]*input[[:space:]]+type:keyboard[[:space:]]*\{/ {
            in_block = 1
            next
        }
        in_block && /^[[:space:]]*\}/ {
            exit
        }
        in_block && /^[[:space:]]*xkb_layout([[:space:]]|$)/ {
            line = $0
            sub(/^[[:space:]]*xkb_layout[[:space:]]*/, "", line)
            sub(/[[:space:]]+$/, "", line)
            sub(/^"/, "", line)
            sub(/"$/, "", line)
            print line
            exit
        }
    ' "$CONFIG_FILE")

    [[ -n $value ]]
}

write_user_layout() {
    local tmp mode owner

    mkdir -p "$(dirname "$CONFIG_FILE")" || return 1

    if [[ ! -f $CONFIG_FILE ]]; then
        if [[ -f $SKEL_CONFIG ]]; then
            cp "$SKEL_CONFIG" "$CONFIG_FILE" || return 1
        else
            printf '### Keyboard Input Configuration\n\n' >"$CONFIG_FILE" || return 1
        fi
        chmod 0644 "$CONFIG_FILE" 2>/dev/null || true
    fi

    mode=$(stat -c '%a' "$CONFIG_FILE") || return 1
    owner=$(stat -c '%u:%g' "$CONFIG_FILE") || return 1
    tmp=$(mktemp "${CONFIG_FILE}.kayra.XXXXXX") || return 1

    awk -v layout="$GREETER_LAYOUT" -v variant="$GREETER_VARIANT" '
        BEGIN {
            in_block = 0
            has_block = 0
            has_layout = 0
            has_variant = 0
        }
        /^[[:space:]]*input[[:space:]]+type:keyboard[[:space:]]*\{/ {
            in_block = 1
            has_block = 1
            print
            next
        }
        in_block && /^[[:space:]]*\}/ {
            if (!has_layout)
                print "    xkb_layout \"" layout "\""
            if (variant != "" && !has_variant)
                print "    xkb_variant \"" variant "\""
            in_block = 0
            print
            next
        }
        in_block && /^[[:space:]]*xkb_layout/ {
            print "    xkb_layout \"" layout "\""
            has_layout = 1
            next
        }
        in_block && /^[[:space:]]*xkb_variant/ {
            if (variant != "") {
                print "    xkb_variant \"" variant "\""
                has_variant = 1
            }
            next
        }
        { print }
        END {
            if (!has_block) {
                print ""
                print "input type:keyboard {"
                print "    xkb_layout \"" layout "\""
                if (variant != "")
                    print "    xkb_variant \"" variant "\""
                print "}"
            }
        }
    ' "$CONFIG_FILE" >"$tmp" || {
        rm -f -- "$tmp"
        return 1
    }

    chmod "$mode" "$tmp" 2>/dev/null || true
    chown "$owner" "$tmp" 2>/dev/null || true
    mv -f -- "$tmp" "$CONFIG_FILE" || {
        rm -f -- "$tmp"
        return 1
    }
    return 0
}

if ! read_greeter_layout; then
    log WARN "No keyboard layout found in $GREETER_CONFIG; leaving $CONFIG_FILE unchanged"
    exit 1
fi

if user_has_layout; then
    exit 0
fi

if ! write_user_layout; then
    log ERROR "Could not seed the keyboard layout into $CONFIG_FILE"
    exit 1
fi

log INFO "Seeded keyboard layout from $GREETER_CONFIG: layout=$GREETER_LAYOUT variant=$GREETER_VARIANT"
exit 0
