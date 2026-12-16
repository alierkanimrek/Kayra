#!/bin/bash
#
# pci.sh - PCI driver bind/unbind helpers for kayra-device-services.
#
# The functions operate on one PCI function (slot). They never touch other
# functions of a multi-function device.
#
# Used commands: printf, readlink, basename, inv_module_candidates
#

pci_dev_path() {
    printf '/sys/bus/pci/devices/%s\n' "$1"
}

pci_driver_name() {  # pci_driver_name <slot>
    local path

    path=$(pci_dev_path "$1")
    [ -L "$path/driver" ] || return 1
    basename "$(readlink -f "$path/driver" 2>/dev/null)" 2>/dev/null
}

pci_module_name() {  # pci_module_name <slot>
    local path

    path=$(pci_dev_path "$1")
    [ -L "$path/driver/module" ] || return 1
    basename "$(readlink -f "$path/driver/module" 2>/dev/null)" 2>/dev/null
}

pci_unbind() {  # pci_unbind <slot>
    local slot=$1 path driver

    path=$(pci_dev_path "$slot")
    [ -d "$path" ] || return 1
    driver=$(pci_driver_name "$slot" 2>/dev/null || true)
    [ -n "$driver" ] || return 0

    printf '%s\n' "$slot" > "/sys/bus/pci/drivers/$driver/unbind" 2>/dev/null
}

pci_bind_driver() {  # pci_bind_driver <slot> <driver>
    local slot=$1 driver=$2 path

    path=$(pci_dev_path "$slot")
    [ -d "/sys/bus/pci/drivers/$driver" ] || return 1

    if [ -L "$path/driver" ]; then
        [ "$(pci_driver_name "$slot" 2>/dev/null || true)" = "$driver" ] && return 0
        return 1
    fi

    printf '%s\n' "$slot" > "/sys/bus/pci/drivers/$driver/bind" 2>/dev/null
}

pci_bind_module() {  # pci_bind_module <slot> <module>
    local slot=$1 module=${2//-/_} path dir current

    path=$(pci_dev_path "$slot")
    [ -d "$path" ] || return 1

    if [ -L "$path/driver" ]; then
        current=$(pci_module_name "$slot" 2>/dev/null || true)
        [ "${current//-/_}" = "$module" ] && return 0
        return 1
    fi

    while IFS= read -r dir; do
        [ -d "$dir" ] || continue
        if printf '%s\n' "$slot" > "$dir/bind" 2>/dev/null; then
            return 0
        fi
    done < <(module_driver_dirs pci "$module")

    return 1
}

pci_verify_module() {  # pci_verify_module <slot> <module>
    local module=${2//-/_} current

    current=$(pci_module_name "$1" 2>/dev/null || true)
    [ "${current//-/_}" = "$module" ]
}

pci_candidates() {  # pci_candidates <slot>
    inv_module_candidates "pci:$1"
}
