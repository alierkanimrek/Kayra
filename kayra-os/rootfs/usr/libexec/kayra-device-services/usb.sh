#!/bin/bash
#
# usb.sh - USB interface driver bind/unbind helpers for
#          kayra-device-services.
#
# USB drivers bind to interfaces, not to the device. A composite device can
# expose several interfaces; only the interfaces whose modalias resolves to
# the requested module are changed.
#
# Used commands: printf, readlink, basename, timeout, modprobe, grep, sed
#

usb_dev_path() {
    printf '/sys/bus/usb/devices/%s\n' "$1"
}

usb_iface_path() {
    printf '/sys/bus/usb/devices/%s\n' "$1"
}

# usb_interfaces <port_path>
usb_interfaces() {
    local port=$1 path

    for path in /sys/bus/usb/devices/"$port":*; do
        [ -d "$path" ] || continue
        basename "$path"
    done
}

usb_iface_driver() {  # usb_iface_driver <interface>
    local path

    path=$(usb_iface_path "$1")
    [ -L "$path/driver" ] || return 1
    basename "$(readlink -f "$path/driver" 2>/dev/null)" 2>/dev/null
}

usb_iface_module() {  # usb_iface_module <interface>
    local path

    path=$(usb_iface_path "$1")
    [ -L "$path/driver/module" ] || return 1
    basename "$(readlink -f "$path/driver/module" 2>/dev/null)" 2>/dev/null
}

usb_iface_candidates() {  # usb_iface_candidates <interface>
    local path modalias

    path=$(usb_iface_path "$1")
    modalias=$(cat "$path/modalias" 2>/dev/null) || return 1
    [ -n "$modalias" ] || return 1
    timeout 10 modprobe -R "$modalias" 2>/dev/null | sed 's/-/_/g'
}

# usb_target_interfaces <port_path> <module>
# Prints the interfaces of the device that the module can handle.
usb_target_interfaces() {
    local port=$1 module=$2 iface

    while IFS= read -r iface; do
        if usb_iface_candidates "$iface" 2>/dev/null | grep -Fqx "$module"; then
            printf '%s\n' "$iface"
        fi
    done < <(usb_interfaces "$port")
}

usb_unbind_iface() {  # usb_unbind_iface <interface>
    local iface=$1 driver

    driver=$(usb_iface_driver "$iface" 2>/dev/null || true)
    [ -n "$driver" ] || return 0

    printf '%s\n' "$iface" > "/sys/bus/usb/drivers/$driver/unbind" 2>/dev/null
}

usb_bind_iface_driver() {  # usb_bind_iface_driver <interface> <driver>
    local iface=$1 driver=$2 path

    path=$(usb_iface_path "$iface")
    [ -d "/sys/bus/usb/drivers/$driver" ] || return 1

    if [ -L "$path/driver" ]; then
        [ "$(usb_iface_driver "$iface" 2>/dev/null || true)" = "$driver" ] && return 0
        return 1
    fi

    printf '%s\n' "$iface" > "/sys/bus/usb/drivers/$driver/bind" 2>/dev/null
}

usb_bind_iface_module() {  # usb_bind_iface_module <interface> <module>
    local iface=$1 module=${2//-/_} path dir current

    path=$(usb_iface_path "$iface")
    [ -d "$path" ] || return 1

    if [ -L "$path/driver" ]; then
        current=$(usb_iface_module "$iface" 2>/dev/null || true)
        [ "${current//-/_}" = "$module" ] && return 0
        return 1
    fi

    while IFS= read -r dir; do
        [ -d "$dir" ] || continue
        if printf '%s\n' "$iface" > "$dir/bind" 2>/dev/null; then
            return 0
        fi
    done < <(module_driver_dirs usb "$module")

    return 1
}

usb_verify_iface_module() {  # usb_verify_iface_module <interface> <module>
    local module=${2//-/_} current

    current=$(usb_iface_module "$1" 2>/dev/null || true)
    [ "${current//-/_}" = "$module" ]
}

usb_device_candidates() {  # usb_device_candidates <port_path>
    inv_module_candidates "usb:$1"
}
