#!/bin/bash
#
# handler.sh - job handler of the Kayra device service
#              (kayra-device-services).
#
# socat-link.sh starts one handler per job socket connection, with the job
# lock already held. The handler reads one NDJSON request, validates the
# command and its parameters, applies the device operation and answers with
# NDJSON event and result lines.
#
# Supported commands:
#   ping                 health check
#   status               service and inventory status
#   inventory.get        [device-key] read the runtime inventory
#   inventory.refresh    rebuild the runtime inventory
#   driver.change        <device-key> <module> unbind, modprobe, bind, verify
#   driver.unbind        <device-key> release the current driver
#
# Device keys:
#   pci:<slot>           e.g. pci:0000:00:02.0
#   usb:<port_path>      e.g. usb:2-1
#
# Every mutating command emits one terminal event before the response. The
# event is appended to /run/kayra-device-services/events.ndjson and sent to
# the requesting client, so the user script can show its own notification.
#
# Response codes:
#   0 success, 1 invalid request/device not found, 3 not supported,
#   4 module missing, 5 unbind failed, 6 load failed, 7 bind failed,
#   8 verify/rollback failed
#
# Used commands: jq, logger, printf, timeout, modprobe, lspci, lsusb
#

set -uo pipefail
trap '' PIPE

export LC_ALL=C.UTF-8
PATH=/usr/bin:/usr/sbin:/bin:/sbin
umask 027

# shellcheck source=/dev/null
. /usr/libexec/kayra-device-services/common.sh
# shellcheck source=/dev/null
. /usr/libexec/kayra-device-services/inventory.sh
# shellcheck source=/dev/null
. /usr/libexec/kayra-device-services/module.sh
# shellcheck source=/dev/null
. /usr/libexec/kayra-device-services/pci.sh
# shellcheck source=/dev/null
. /usr/libexec/kayra-device-services/usb.sh
# shellcheck source=/dev/null
. /usr/lib/kayra/socat-link.sh

invalid_request() {  # invalid_request <message>
    log_svc warn "$1"
    respond false 1 "$1" '{}'
    exit 0
}

# ------------------------------------------------------------------
# Read and validate one request
# ------------------------------------------------------------------
IFS= read -r -t 10 -n 4097 req || exit 0
(( ${#req} <= 4096 )) || {
    log_svc warn "Request is too large"
    exit 0
}

req_type=$(jq -r '.type // empty' <<<"$req" 2>/dev/null)
[ "$req_type" = "req" ] || exit 0

id=$(jq -r '.id // empty' <<<"$req" 2>/dev/null)
owner=$(jq -r '.owner // "unknown"' <<<"$req" 2>/dev/null)
cmd=$(jq -r '.cmd // empty' <<<"$req" 2>/dev/null)
parm=$(jq -c 'if ((.parm | type) == "array") or ((.parm | type) == "object")
              then .parm else [] end' <<<"$req" 2>/dev/null)
[ -n "$parm" ] || parm='[]'

parm_len=$(jq -r 'if (.parm | type) == "array" then (.parm | length) else -1 end' \
    <<<"$req" 2>/dev/null)
[ -n "$parm_len" ] || parm_len=-1

parm_str() {  # parm_str <index>
    jq -r --argjson i "$1" \
        '.parm[$i] | if type == "string" then . else "" end' \
        <<<"$req" 2>/dev/null
}

case "$cmd" in
    ping|status|inventory.refresh)
        [ "$parm_len" = "0" ] || invalid_request "Invalid request parameters"
        ;;
    inventory.get)
        [ "$parm_len" = "0" ] || [ "$parm_len" = "1" ] ||
            invalid_request "Invalid request parameters"
        ;;
    driver.change)
        [ "$parm_len" = "2" ] || invalid_request "Invalid request parameters"
        ;;
    driver.unbind)
        [ "$parm_len" = "1" ] || invalid_request "Invalid request parameters"
        ;;
    *)
        invalid_request "Invalid command"
        ;;
esac

case "$cmd" in
    driver.change|driver.unbind|inventory.refresh)
        state_write running "$cmd" >/dev/null 2>&1 || true
        ;;
esac

# ------------------------------------------------------------------
# Command handlers
# ------------------------------------------------------------------

handle_ping() {
    respond true 0 "pong" '{}'
}

handle_status() {
    local state version data

    version=$(inventory_version 2>/dev/null || printf '0\n')
    state=$([ -r "$STATE_FILE" ] && cat "$STATE_FILE" 2>/dev/null || printf '{}')
    data=$(jq -cn --argjson version "$version" --argjson state "$state" \
        --argjson service_version "$SERVICE_VERSION" '
        {service_version: $service_version, inventory_version: $version, state: $state}
    ') || data='{}'
    respond true 0 "ok" "$data"
}

handle_inventory_get() {
    local key=${1:-} data

    if [ -n "$key" ]; then
        valid_device_key "$key" || invalid_request "Invalid device key"
        data=$(inv_device_json "$key" 2>/dev/null || true)
        [ -n "$data" ] || {
            fail_cmd 1 device_not_found "Device not found"
            return 0
        }
    else
        data=$(inventory_get 2>/dev/null) || {
            fail_cmd 3 inventory_failed "Could not read inventory"
            return 0
        }
    fi

    respond true 0 "ok" "$(jq -cn --argjson inventory "$data" \
        '{inventory: $inventory}')"
}

handle_inventory_refresh() {
    local version

    if ! inventory_refresh; then
        fail_cmd 3 inventory_failed "Could not refresh inventory"
        return 0
    fi
    version=$(inventory_version 2>/dev/null || printf '0\n')
    emit_event "$SL_LVL_INFO" inventory.refreshed "Inventory refreshed" \
        "$(jq -cn --argjson version "$version" '{version: $version}')"
    respond true 0 "ok" "$(jq -cn --argjson version "$version" '{version: $version}')"
}

pci_rollback() {  # pci_rollback <slot> <old-driver>
    local slot=$1 old=$2 path

    path=$(pci_dev_path "$slot")
    if [ -L "$path/driver" ]; then
        pci_unbind "$slot" >/dev/null 2>&1 || true
    fi
    [ -n "$old" ] || return 0
    pci_bind_driver "$slot" "$old" >/dev/null 2>&1
}

handle_driver_change_pci() {
    local slot=$1 module=$2 old_driver old_module candidates new_driver data

    candidates=$(pci_candidates "$slot" 2>/dev/null || printf '[]')
    jq -e --arg m "$module" 'index($m) != null' <<<"$candidates" >/dev/null 2>&1 ||
        {
            fail_cmd 3 not_supported "Module is not supported by the device"
            return 0
        }

    module_exists "$module" || {
        fail_cmd 4 module_missing "Module is not installed"
        return 0
    }

    old_driver=$(pci_driver_name "$slot" 2>/dev/null || true)
    old_module=$(pci_module_name "$slot" 2>/dev/null || true)

    if [ "$old_module" = "$module" ] ||
        [ "$(inv_module_normalize "$old_driver")" = "$module" ]; then
        data=$(device_event_data "pci:$slot" "$old_driver" "$module" "$module" '[]')
        respond true 0 "Driver is already in use" "$data"
        return 0
    fi

    emit_event "$SL_LVL_INFO" started "Changing PCI driver" \
        "$(device_event_data "pci:$slot" "$old_driver" "$module" "$module" '[]')"

    if ! pci_unbind "$slot"; then
        fail_cmd 5 unbind_failed "Could not unbind the current driver"
        return 0
    fi
    emit_event "$SL_LVL_INFO" unbound "Current driver unbound" \
        "$(device_event_data "pci:$slot" "$old_driver" "$module" "$module" '[]')"

    if ! module_load "$module"; then
        if ! pci_rollback "$slot" "$old_driver"; then
            fail_cmd 8 rollback_failed "Could not restore the previous driver"
        else
            fail_cmd 6 load_failed "Could not load the module"
        fi
        return 0
    fi
    emit_event "$SL_LVL_INFO" loaded "Module loaded" \
        "$(device_event_data "pci:$slot" "$old_driver" "$module" "$module" '[]')"

    if ! pci_bind_module "$slot" "$module"; then
        if ! pci_rollback "$slot" "$old_driver"; then
            fail_cmd 8 rollback_failed "Could not restore the previous driver"
        else
            fail_cmd 7 bind_failed "Could not bind the driver"
        fi
        return 0
    fi

    if ! pci_verify_module "$slot" "$module"; then
        if ! pci_rollback "$slot" "$old_driver"; then
            fail_cmd 8 rollback_failed "Could not restore the previous driver"
        else
            fail_cmd 8 verify_failed "Driver verification failed; previous driver restored"
        fi
        return 0
    fi

    new_driver=$(pci_driver_name "$slot" 2>/dev/null || printf '%s\n' "$module")
    data=$(device_event_data "pci:$slot" "$old_driver" "$new_driver" "$module" '[]')
    emit_event "$SL_LVL_INFO" done "Driver changed" "$data"
    respond true 0 "Driver changed" "$data"
}

handle_driver_change_usb() {
    local port=$1 module=$2 iface i drv old_driver new_driver
    local -a targets=()
    local -a old_drivers=()
    local -a unbound=()
    local -a bound=()
    local all_bound=1 interfaces_json data

    usb_rollback() {
        local i iface drv rc=0
        for i in "${!targets[@]}"; do
            iface=${targets[$i]}
            if [ "$(usb_iface_module "$iface" 2>/dev/null || true)" = "$module" ]; then
                usb_unbind_iface "$iface" >/dev/null 2>&1 || true
            fi
        done
        for i in "${!targets[@]}"; do
            iface=${targets[$i]}
            drv=${old_drivers[$i]}
            [ -n "$drv" ] || continue
            usb_bind_iface_driver "$iface" "$drv" >/dev/null 2>&1 || rc=1
        done
        return "$rc"
    }

    mapfile -t targets < <(usb_target_interfaces "$port" "$module")
    if (( ${#targets[@]} == 0 )); then
        fail_cmd 3 not_supported "Module is not supported by the device"
        return 0
    fi

    module_exists "$module" || {
        fail_cmd 4 module_missing "Module is not installed"
        return 0
    }

    for iface in "${targets[@]}"; do
        old_drivers+=("$(usb_iface_driver "$iface" 2>/dev/null || true)")
    done

    for iface in "${targets[@]}"; do
        [ "$(usb_iface_module "$iface" 2>/dev/null || true)" = "$module" ] ||
            all_bound=0
    done

    old_driver=""
    for drv in "${old_drivers[@]}"; do
        [ -n "$drv" ] && { old_driver=$drv; break; }
    done

    if (( all_bound )); then
        interfaces_json=$(printf '%s\n' "${targets[@]}" |
            jq -R -s 'split("\n") | map(select(length > 0))')
        data=$(device_event_data "usb:$port" "$old_driver" "$module" "$module" "$interfaces_json")
        respond true 0 "Driver is already in use" "$data"
        return 0
    fi

    interfaces_json=$(printf '%s\n' "${targets[@]}" |
        jq -R -s 'split("\n") | map(select(length > 0))')
    emit_event "$SL_LVL_INFO" started "Changing USB driver" \
        "$(device_event_data "usb:$port" "$old_driver" "$module" "$module" "$interfaces_json")"

    # Unbind only the interfaces whose modalias matches the requested module.
    for i in "${!targets[@]}"; do
        iface=${targets[$i]}
        drv=${old_drivers[$i]}
        [ -n "$drv" ] || continue
        if ! usb_unbind_iface "$iface"; then
            usb_rollback
            fail_cmd 5 unbind_failed "Could not unbind the current driver"
            return 0
        fi
        unbound+=("$iface")
    done
    emit_event "$SL_LVL_INFO" unbound "Current driver unbound" \
        "$(device_event_data "usb:$port" "$old_driver" "$module" "$module" "$interfaces_json")"

    if ! module_load "$module"; then
        if ! usb_rollback; then
            fail_cmd 8 rollback_failed "Could not restore the previous driver"
        else
            fail_cmd 6 load_failed "Could not load the module"
        fi
        return 0
    fi
    emit_event "$SL_LVL_INFO" loaded "Module loaded" \
        "$(device_event_data "usb:$port" "$old_driver" "$module" "$module" "$interfaces_json")"

    for iface in "${targets[@]}"; do
        if ! usb_bind_iface_module "$iface" "$module"; then
            if ! usb_rollback; then
                fail_cmd 8 rollback_failed "Could not restore the previous driver"
            else
                fail_cmd 7 bind_failed "Could not bind the driver"
            fi
            return 0
        fi
        bound+=("$iface")
    done

    for iface in "${targets[@]}"; do
        if ! usb_verify_iface_module "$iface" "$module"; then
            if ! usb_rollback; then
                fail_cmd 8 rollback_failed "Could not restore the previous driver"
            else
                fail_cmd 8 verify_failed \
                    "Driver verification failed; previous driver restored"
            fi
            return 0
        fi
    done

    new_driver=$(usb_iface_driver "${targets[0]}" 2>/dev/null || printf '%s\n' "$module")
    data=$(device_event_data "usb:$port" "$old_driver" "$new_driver" "$module" "$interfaces_json")
    emit_event "$SL_LVL_INFO" done "Driver changed" "$data"
    respond true 0 "Driver changed" "$data"
}

handle_driver_change() {
    local key=$1 module=$2 bus part

    valid_device_key "$key" || {
        fail_cmd 1 invalid_device "Invalid device key"
        return 0
    }
    valid_module "$module" || {
        fail_cmd 1 invalid_module "Invalid module name"
        return 0
    }
    module=$(inv_module_normalize "$module")
    device_exists "$key" || {
        fail_cmd 1 device_not_found "Device not found"
        return 0
    }

    bus=${key%%:*}
    part=${key#*:}
    case "$bus" in
        pci) handle_driver_change_pci "$part" "$module" ;;
        usb) handle_driver_change_usb "$part" "$module" ;;
    esac
}

handle_driver_unbind() {
    local key=$1 bus part old_driver iface data

    valid_device_key "$key" || {
        fail_cmd 1 invalid_device "Invalid device key"
        return 0
    }
    device_exists "$key" || {
        fail_cmd 1 device_not_found "Device not found"
        return 0
    }

    bus=${key%%:*}
    part=${key#*:}
    old_driver=""
    case "$bus" in
        pci)
            old_driver=$(pci_driver_name "$part" 2>/dev/null || true)
            pci_unbind "$part" || {
                fail_cmd 5 unbind_failed "Could not unbind the current driver"
                return 0
            }
            ;;
        usb)
            while IFS= read -r iface; do
                [ -n "$old_driver" ] ||
                    old_driver=$(usb_iface_driver "$iface" 2>/dev/null || true)
                usb_unbind_iface "$iface" || {
                    fail_cmd 5 unbind_failed "Could not unbind the current driver"
                    return 0
                }
            done < <(usb_interfaces "$part")
            ;;
    esac

    data=$(device_event_data "$key" "$old_driver" "" "" '[]')
    emit_event "$SL_LVL_INFO" unbound "Driver unbound" "$data"
    respond true 0 "Driver unbound" "$data"
}

# ------------------------------------------------------------------
# Dispatch
# ------------------------------------------------------------------
case "$cmd" in
    ping)
        handle_ping
        ;;
    status)
        handle_status
        ;;
    inventory.get)
        handle_inventory_get "$(parm_str 0)"
        ;;
    inventory.refresh)
        handle_inventory_refresh
        ;;
    driver.change)
        handle_driver_change "$(parm_str 0)" "$(parm_str 1)"
        ;;
    driver.unbind)
        handle_driver_unbind "$(parm_str 0)"
        ;;
esac

exit 0
