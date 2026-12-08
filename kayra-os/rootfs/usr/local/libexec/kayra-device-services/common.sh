#!/bin/bash
#
# common.sh - shared helpers for the kayra-device-services handler.
#
# Sourced by handler.sh; never executed directly. The helper functions keep
# the handler small and give every device domain the same event/response
# envelope.
#
# Used commands: jq, logger, date, install, mv, printf
#

SERVICE_NAME=kayra-device-services
SERVICE_VERSION=1
PROTOCOL_VERSION=1

RUN_DIR=${RUN_DIR:-/run/kayra-device-services}
EVENTS_FILE=${EVENTS_FILE:-$RUN_DIR/events.ndjson}
INVENTORY_FILE=${INVENTORY_FILE:-$RUN_DIR/inventory.json}
STATE_FILE=${STATE_FILE:-$RUN_DIR/state.json}
DEVICE_INVENTORY=${DEVICE_INVENTORY:-/usr/local/lib/kayra/device-inventory.sh}

# shellcheck source=/dev/null
. "$DEVICE_INVENTORY"

log_svc() {  # log_svc <level> <message>
    logger -t "$SERVICE_NAME" -p "user.$1" -- "$2" 2>/dev/null || true
}

state_write() {  # state_write <state> [last-command]
    local state=$1 last=${2:-} version=0 tmp

    [ -r "$INVENTORY_FILE" ] &&
        version=$(jq -r '.version // 0' "$INVENTORY_FILE" 2>/dev/null) || version=0
    [[ "$version" =~ ^[0-9]+$ ]] || version=0

    tmp="$STATE_FILE.tmp.$$"
    jq -cn --arg state "$state" --arg last "$last" \
        --argjson version "$version" --argjson service_version "$SERVICE_VERSION" '
        {state: $state, last: $last, inventory_version: $version,
         service_version: $service_version}
    ' > "$tmp" 2>/dev/null || { rm -f "$tmp"; return 1; }
    chmod 0644 "$tmp" 2>/dev/null || true
    chown root:root "$tmp" 2>/dev/null || true
    mv -f "$tmp" "$STATE_FILE" 2>/dev/null || { rm -f "$tmp"; return 1; }
}

emit_event() {  # emit_event <level> <event> <message> <data-json>
    local level=$1 event=$2 message=$3 data=${4:-'{}'} line

    line=$(sl_msg evt id="$id" owner="$owner" cmd="$cmd" parm="$parm" \
        level="$level" event="$event" msg="$message" data="$data") || return 1

    # Write the event stream before the client socket; ignore socket errors.
    printf '%s\n' "$line" >> "$EVENTS_FILE" 2>/dev/null || true
    printf '%s\n' "$line" 2>/dev/null || true
}

respond() {  # respond <ok> <code> <message> [data-json]
    local ok=$1 code=$2 message=$3 data=${4:-'{}'} line

    line=$(sl_msg res id="$id" owner="$owner" cmd="$cmd" parm="$parm" \
        ok="$ok" code="$code" msg="$message" data="$data") || return 1
    printf '%s\n' "$line" 2>/dev/null || true
    state_write idle "$cmd" >/dev/null 2>&1 || true
}

fail_cmd() {  # fail_cmd <code> <reason> <message> [data-json]
    local code=$1 reason=$2 message=$3 data=${4:-'{}'} payload

    payload=$(jq -cn --argjson data "$data" --arg reason "$reason" \
        '$data + {reason: $reason}') || payload="{\"reason\":\"$reason\"}"
    log_svc warn "$message"
    emit_event "$SL_LVL_WARN" failed "$message" "$payload"
    respond false "$code" "$message" "$payload"
}

valid_device_key() {  # valid_device_key <key>
    local key=${1:-}

    [[ "$key" =~ ^pci:[0-9a-fA-F]{4}:[0-9a-fA-F]{2}:[0-9a-fA-F]{2}\.[0-7]$ ]] ||
        [[ "$key" =~ ^usb:(usb[0-9]+|[0-9]+-[0-9]+(\.[0-9]+)*)$ ]]
}

valid_module() {  # valid_module <module>
    local module=${1:-}

    [[ "$module" =~ ^[A-Za-z0-9_][A-Za-z0-9_-]{0,63}$ ]]
}

device_parts() {  # device_parts <key> -> bus<TAB>part
    local key=${1:-}
    printf '%s\t%s\n' "${key%%:*}" "${key#*:}"
}

device_exists() {  # device_exists <key>
    local bus part

    IFS=$'\t' read -r bus part < <(device_parts "$1")
    case "$bus" in
        pci) [ -d "/sys/bus/pci/devices/$part" ] ;;
        usb) [ -d "/sys/bus/usb/devices/$part" ] ;;
        *) return 1 ;;
    esac
}

device_event_data() {  # device_event_data <key> <old> <new> <module> <interfaces-json>
    local key=$1 old=$2 new=$3 module=$4 interfaces=${5:-'[]'} bus

    bus=${key%%:*}
    jq -cn --arg key "$key" --arg bus "$bus" --arg old "$old" --arg new "$new" \
        --arg module "$module" --argjson interfaces "$interfaces" '
        {
            domain: $bus,
            device: {key: $key, bus: $bus},
            old_driver: $old,
            new_driver: $new,
            module: $module,
            interfaces: $interfaces,
            persistent: false
        }
    '
}
