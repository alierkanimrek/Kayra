#!/usr/bin/env bash
#
# device-inventory.sh - read-only PCI/USB inventory for Kayra OS
#                       (source it; do not execute it).
#
# The library is the single source of truth for the PCI/USB device data that
# the Devices menu, the device service and future tools use. It only reads
# /sys, lspci, lsusb, modprobe and /proc/modules; it never writes to the
# system and it never depends on $HOME or the desktop session.
#
# API
#   inv_all_json                Print the complete PCI+USB inventory JSON.
#   inv_pci_json [slot]         Print the PCI devices (optionally one slot).
#   inv_usb_json [port_path]    Print the USB devices (optionally one port).
#   inv_device_json <key>       Print one device; key is "pci:<slot>" or
#                               "usb:<port_path>".
#   inv_module_candidates <key>
#                               Print a JSON array of module names that can
#                               handle the device (alias resolution).
#   inv_current_driver <key>    Print the active driver name, empty if none.
#   inv_loaded_modules_json     Print the loaded module names as a JSON array.
#   inv_module_normalize <name> Print the canonical kernel module name with
#                               hyphens converted to underscores.
#
# Device objects carry a "category" used by the user interface:
#   display, network, audio, input, bluetooth, storage, printer, infra, other
#
# Every JSON object also carries "net_interfaces" (a JSON array of interface
# names such as eth0 or wlan0) and, for USB, an "interfaces" array.
#
# Used commands: jq, lspci, lsusb, modprobe, awk, sed, basename, readlink,
#                mktemp, cat, printf, sort, grep, timeout.
#

export LC_ALL=C.UTF-8

INV_USB_IDS=${INV_USB_IDS:-/usr/share/hwdata/usb.ids}

INV_LOADED_JSON=""

# ---------------------------------------------------------------- helpers

# inv_module_normalize <name>
# modprobe accepts both '-' and '_' in module names, but /proc/modules and
# sysfs use the underscore form. Use one canonical form for comparisons.
inv_module_normalize() {
    printf '%s\n' "${1//-/_}"
}

inv_loaded_modules_json() {
    if [ -z "$INV_LOADED_JSON" ]; then
        if [ -r /proc/modules ]; then
            # /proc/modules has no header line: every line is a module.
            INV_LOADED_JSON="$(awk '{ print $1 }' /proc/modules |
                jq -R -s 'split("\n") | map(select(length > 0)) | unique')"
        else
            INV_LOADED_JSON="$(lsmod 2>/dev/null | awk 'NR > 1 { print $1 }' |
                jq -R -s 'split("\n") | map(select(length > 0)) | unique')"
        fi
    fi
    printf '%s\n' "$INV_LOADED_JSON"
}

# inv_names_to_json <loaded-json>
# Reads module names (one per line) from stdin and prints
# [{"name":"x","loaded":true}, ...].
inv_names_to_json() {
    local loaded=${1:-'[]'}

    jq -R -s --argjson loaded "$loaded" '
        split("\n")
        | map(gsub("^\\s+|\\s+$"; ""))
        | map(select(length > 0) | gsub("-"; "_"))
        | unique
        | map(. as $n | {name: $n, loaded: ($loaded | index($n) != null)})
    '
}

inv_usb_ids_vendor() {
    local vid=${1,,}

    [ -r "$INV_USB_IDS" ] || return 1
    awk -v v="$vid" '
        /^[0-9a-fA-F]{4}  / {
            if (tolower($1) == v) {
                sub(/^[^ ]+  /, "")
                print
                exit
            }
        }
    ' "$INV_USB_IDS"
}

inv_usb_ids_product() {
    local vid=${1,,} pid=${2,,}

    [ -r "$INV_USB_IDS" ] || return 1
    awk -v v="$vid" -v p="$pid" '
        /^[0-9a-fA-F]{4}  / {
            cur = tolower($1)
            next
        }
        cur == v && /^\t[0-9a-fA-F]{4}  / {
            id = tolower($1)
            if (id == p) {
                sub(/^\t[0-9a-fA-F]{4}  /, "")
                print
                exit
            }
        }
    ' "$INV_USB_IDS"
}

inv_pci_net_interfaces() {
    local slot=$1 net

    for net in "/sys/bus/pci/devices/$slot"/net/*; do
        [ -e "$net" ] || continue
        basename "$net"
    done
}

inv_usb_net_interfaces() {
    local port=$1 dir net

    for dir in "/sys/bus/usb/devices/$port"/*/net; do
        [ -d "$dir" ] || continue
        for net in "$dir"/*; do
            [ -e "$net" ] || continue
            basename "$net"
        done
    done
}

inv_pci_category() {
    local class_id=${1:-}

    case "$class_id" in
        03*) echo display ;;
        02*|0d*) echo network ;;
        04*) echo audio ;;
        01*|06*|08*|0c*) echo infra ;;
        *) echo other ;;
    esac
}

inv_usb_category() {
    local device_class=${1:-} net=${2:-} if_classes=${3:-}

    # A network interface is the strongest signal (Wi-Fi adapters often expose
    # a vendor-specific USB class and only become a netdev when a driver binds).
    [ -n "$net" ] && { echo network; return 0; }

    case "$device_class" in
        09) echo infra; return 0 ;;
        07) echo printer; return 0 ;;
        08) echo storage; return 0 ;;
        03) echo input; return 0 ;;
        01) echo audio; return 0 ;;
        02) echo network; return 0 ;;
        e0) echo bluetooth; return 0 ;;
    esac

    case " $if_classes " in
        *" 07 "*) echo printer ;;
        *" 08 "*) echo storage ;;
        *" 03 "*) echo input ;;
        *" 01 "*) echo audio ;;
        *" 02 "*) echo network ;;
        *" 09 "*) echo infra ;;
        *) echo other ;;
    esac
}

# ---------------------------------------------------------------- PCI

inv_pci_json() {
    local only=${1:-} tmp slot dev_path modalias driver module module_link
    local names_line nums_line class_name vendor_name device_name
    local subsys_vendor subsys_device class_id vendor_id device_id revision
    local category net_json available_mods in_use_mods

    tmp=$(mktemp -d) || return 1
    : > "$tmp/out"

    for slot in $(ls -1 /sys/bus/pci/devices 2>/dev/null | sort); do
        [ -z "$only" ] || [ "$slot" = "$only" ] || continue

        dev_path="/sys/bus/pci/devices/$slot"
        modalias=$(cat "$dev_path/modalias" 2>/dev/null)

        driver=""
        module=""
        if [ -L "$dev_path/driver" ]; then
            driver=$(basename "$(readlink -f "$dev_path/driver" 2>/dev/null)" 2>/dev/null)
            module_link=$(readlink -f "$dev_path/driver/module" 2>/dev/null)
            [ -n "$module_link" ] && module=$(basename "$module_link")
        fi
        [ -z "$module" ] && [ -n "$driver" ] && module="$driver"

        names_line=$(lspci -Dmm -s "$slot" 2>/dev/null | head -n1)
        nums_line=$(lspci -Dmm -n -s "$slot" 2>/dev/null | head -n1)

        mapfile -t name_fields < <(printf '%s\n' "$names_line" |
            grep -o '"[^"]*"' | sed 's/^"//; s/"$//')
        mapfile -t num_fields < <(printf '%s\n' "$nums_line" |
            grep -o '"[^"]*"' | sed 's/^"//; s/"$//')

        class_name="${name_fields[0]:-}"
        vendor_name="${name_fields[1]:-}"
        device_name="${name_fields[2]:-}"
        subsys_vendor="${name_fields[3]:-}"
        subsys_device="${name_fields[4]:-}"

        class_id="${num_fields[0]:-}"
        vendor_id="${num_fields[1]:-}"
        device_id="${num_fields[2]:-}"

        revision=$(printf '%s\n' "$nums_line" |
            grep -o '\-r[0-9a-fA-F]*' | head -n1 | tr -d '\-r')

        category=$(inv_pci_category "$class_id")
        net_json=$(inv_pci_net_interfaces "$slot" |
            jq -R -s 'split("\n") | map(select(length > 0)) | unique')

        available_mods="$tmp/avail.$$"
        in_use_mods="$tmp/inuse.$$"
        : > "$available_mods"
        : > "$in_use_mods"

        lspci -Dnnk -s "$slot" 2>/dev/null |
            sed -n 's/^[[:space:]]*Kernel modules:[[:space:]]*//p' |
            tr ',' '\n' >> "$available_mods"
        [ -n "$modalias" ] && timeout 10 modprobe -R "$modalias" 2>/dev/null >> "$available_mods"
        [ -n "$module" ] && printf '%s\n' "$module" >> "$in_use_mods"

        jq -n \
            --arg slot "$slot" \
            --arg class_id "$class_id" \
            --arg class_name "$class_name" \
            --arg vendor_id "$vendor_id" \
            --arg device_id "$device_id" \
            --arg vendor "$vendor_name" \
            --arg device "$device_name" \
            --arg revision "$revision" \
            --arg subsys_vendor "$subsys_vendor" \
            --arg subsys_device "$subsys_device" \
            --arg driver "$driver" \
            --arg modalias "$modalias" \
            --arg category "$category" \
            --argjson net "$net_json" \
            --argjson in_use "$(inv_names_to_json "$(inv_loaded_modules_json)" < "$in_use_mods")" \
            --argjson available "$(inv_names_to_json "$(inv_loaded_modules_json)" < "$available_mods")" \
            '{
                bus: "pci",
                slot: $slot,
                class_id: $class_id,
                class_name: $class_name,
                vendor_id: $vendor_id,
                device_id: $device_id,
                vendor: $vendor,
                device: $device,
                revision: $revision,
                subsystem: {vendor: $subsys_vendor, device: $subsys_device},
                driver: $driver,
                modalias: $modalias,
                category: $category,
                net_interfaces: $net,
                modules_in_use: $in_use,
                modules_available: $available,
                modules_alternative: [
                    $available[] | select(.name as $n | ($in_use | map(.name) | index($n)) == null)
                ]
            }' >> "$tmp/out"

        rm -f "$available_mods" "$in_use_mods"
    done

    jq -s '.' "$tmp/out"
    rm -rf "$tmp"
}

# ---------------------------------------------------------------- USB

inv_usb_json() {
    local only=${1:-} tmp usb_path dev_path vendor_id device_id
    local manufacturer product version dev_class bus_num dev_num speed modalias
    local vendor_name product_name dev_driver dev_module dev_module_link
    local ifaces_file avail_file inuse_file iface_drivers_file if_classes_file
    local if_path if_num if_class if_modalias if_driver if_module
    local if_module_link if_avail primary_driver category net_json
    local net_list if_class_list

    tmp=$(mktemp -d) || return 1
    : > "$tmp/out"

    for usb_path in $(ls -1 /sys/bus/usb/devices 2>/dev/null | sort); do
        [ -z "$only" ] || [ "$usb_path" = "$only" ] || continue

        dev_path="/sys/bus/usb/devices/$usb_path"
        [ -r "$dev_path/idVendor" ] || continue   # skip interface-only entries

        vendor_id=$(cat "$dev_path/idVendor" 2>/dev/null)
        device_id=$(cat "$dev_path/idProduct" 2>/dev/null)
        manufacturer=$(cat "$dev_path/manufacturer" 2>/dev/null)
        product=$(cat "$dev_path/product" 2>/dev/null)
        version=$(cat "$dev_path/version" 2>/dev/null)
        dev_class=$(cat "$dev_path/bDeviceClass" 2>/dev/null)
        bus_num=$(cat "$dev_path/busnum" 2>/dev/null)
        dev_num=$(cat "$dev_path/devnum" 2>/dev/null)
        speed=$(cat "$dev_path/speed" 2>/dev/null)
        modalias=$(cat "$dev_path/modalias" 2>/dev/null)

        # Fall back to usb.ids when sysfs exposes no descriptive strings.
        vendor_name="$manufacturer"
        product_name="$product"
        [ -n "$vendor_name" ] ||
            vendor_name=$(inv_usb_ids_vendor "$vendor_id" 2>/dev/null || true)
        [ -n "$product_name" ] ||
            product_name=$(inv_usb_ids_product "$vendor_id" "$device_id" 2>/dev/null || true)

        ifaces_file="$tmp/ifaces.$$"
        avail_file="$tmp/uavail.$$"
        inuse_file="$tmp/uinuse.$$"
        iface_drivers_file="$tmp/udrv.$$"
        if_classes_file="$tmp/uclass.$$"
        : > "$ifaces_file"
        : > "$avail_file"
        : > "$inuse_file"
        : > "$iface_drivers_file"
        : > "$if_classes_file"

        for if_path in "$dev_path"/*:*; do
            [ -d "$if_path" ] || continue
            if_num=$(basename "$if_path")
            if_class=$(cat "$if_path/bInterfaceClass" 2>/dev/null)
            if_modalias=$(cat "$if_path/modalias" 2>/dev/null)

            if_driver=""
            if_module=""
            if [ -L "$if_path/driver" ]; then
                if_driver=$(basename "$(readlink -f "$if_path/driver" 2>/dev/null)" 2>/dev/null)
                if_module_link=$(readlink -f "$if_path/driver/module" 2>/dev/null)
                [ -n "$if_module_link" ] && if_module=$(basename "$if_module_link")
            fi
            [ -z "$if_module" ] && [ -n "$if_driver" ] && if_module="$if_driver"

            [ -n "$if_module" ] && printf '%s\n' "$if_module" >> "$inuse_file"
            [ -n "$if_driver" ] && printf '%s\n' "$if_driver" >> "$iface_drivers_file"
            [ -n "$if_class" ] && printf '%s\n' "$if_class" >> "$if_classes_file"

            if_avail="$tmp/iavail.$$"
            : > "$if_avail"
            [ -n "$if_modalias" ] && timeout 10 modprobe -R "$if_modalias" 2>/dev/null >> "$if_avail"
            [ -n "$if_modalias" ] && timeout 10 modprobe -R "$if_modalias" 2>/dev/null >> "$avail_file"

            jq -n \
                --arg path "$if_num" \
                --arg class "$if_class" \
                --arg driver "$if_driver" \
                --arg modalias "$if_modalias" \
                --argjson in_use "$(printf '%s\n' "$if_module" | inv_names_to_json "$(inv_loaded_modules_json)")" \
                --argjson available "$(inv_names_to_json "$(inv_loaded_modules_json)" < "$if_avail")" \
                '{
                    path: $path,
                    class: $class,
                    driver: $driver,
                    modalias: $modalias,
                    modules_in_use: $in_use,
                    modules_available: $available,
                    modules_alternative: [
                        $available[] | select(.name as $n | ($in_use | map(.name) | index($n)) == null)
                    ]
                }' >> "$ifaces_file"
            rm -f "$if_avail"
        done

        dev_driver=""
        dev_module=""
        if [ -L "$dev_path/driver" ]; then
            dev_driver=$(basename "$(readlink -f "$dev_path/driver" 2>/dev/null)" 2>/dev/null)
            dev_module_link=$(readlink -f "$dev_path/driver/module" 2>/dev/null)
            [ -n "$dev_module_link" ] && dev_module=$(basename "$dev_module_link")
        fi
        [ -n "$dev_module" ] && printf '%s\n' "$dev_module" >> "$inuse_file"
        [ -n "$modalias" ] && timeout 10 modprobe -R "$modalias" 2>/dev/null >> "$avail_file"

        # The user-facing driver is the first interface driver. The generic
        # device-level "usb" driver is kept separately as device_driver.
        primary_driver=$(awk 'NF { print; exit }' "$iface_drivers_file")

        net_list=$(inv_usb_net_interfaces "$usb_path")
        if_class_list=$(awk 'NF { print }' "$if_classes_file" | tr '\n' ' ')
        category=$(inv_usb_category "$dev_class" "$net_list" "$if_class_list")
        net_json=$(printf '%s\n' "$net_list" |
            jq -R -s 'split("\n") | map(select(length > 0)) | unique')

        jq -n \
            --arg port_path "$usb_path" \
            --arg id "$vendor_id:$device_id" \
            --arg vendor_id "$vendor_id" \
            --arg device_id "$device_id" \
            --arg vendor "$vendor_name" \
            --arg product "$product_name" \
            --arg version "$version" \
            --arg device_class "$dev_class" \
            --arg bus "$bus_num" \
            --arg device_number "$dev_num" \
            --arg speed "$speed" \
            --arg driver "$primary_driver" \
            --arg device_driver "$dev_driver" \
            --arg modalias "$modalias" \
            --arg category "$category" \
            --argjson net "$net_json" \
            --argjson interfaces "$(jq -s '.' "$ifaces_file")" \
            --argjson in_use "$(inv_names_to_json "$(inv_loaded_modules_json)" < "$inuse_file")" \
            --argjson available "$(inv_names_to_json "$(inv_loaded_modules_json)" < "$avail_file")" \
            '{
                bus: "usb",
                port_path: $port_path,
                id: $id,
                vendor_id: $vendor_id,
                device_id: $device_id,
                vendor: $vendor,
                product: $product,
                version: $version,
                device_class: $device_class,
                bus_number: $bus,
                device_number: $device_number,
                speed: $speed,
                driver: $driver,
                device_driver: $device_driver,
                modalias: $modalias,
                category: $category,
                net_interfaces: $net,
                interfaces: $interfaces,
                modules_in_use: $in_use,
                modules_available: $available,
                modules_alternative: [
                    $available[] | select(.name as $n | ($in_use | map(.name) | index($n)) == null)
                ]
            }' >> "$tmp/out"

        rm -f "$ifaces_file" "$avail_file" "$inuse_file" \
            "$iface_drivers_file" "$if_classes_file"
    done

    jq -s '.' "$tmp/out"
    rm -rf "$tmp"
}

# ---------------------------------------------------------------- public API

inv_all_json() {
    local pci usb

    pci=$(inv_pci_json) || return 1
    usb=$(inv_usb_json) || return 1

    jq -n \
        --arg generated_at "$(date '+%Y-%m-%d %H:%M:%S')" \
        --arg hostname "$(hostname 2>/dev/null)" \
        --arg kernel "$(uname -r)" \
        --argjson pci "$pci" \
        --argjson usb "$usb" \
        '{
            generated_at: $generated_at,
            hostname: $hostname,
            kernel: $kernel,
            pci: $pci,
            usb: $usb
        }'
}

inv_device_json() {
    local key=${1:-}

    case "$key" in
        pci:*)
            inv_pci_json "${key#pci:}" | jq -c '.[0] // empty'
            ;;
        usb:*)
            inv_usb_json "${key#usb:}" | jq -c '.[0] // empty'
            ;;
        *)
            return 1
            ;;
    esac
}

inv_module_candidates() {
    local key=${1:-} bus part modalias iface

    bus=${key%%:*}
    part=${key#*:}

    case "$bus" in
        pci)
            [ -d "/sys/bus/pci/devices/$part" ] || return 1
            modalias=$(cat "/sys/bus/pci/devices/$part/modalias" 2>/dev/null)
            {
                lspci -Dnnk -s "$part" 2>/dev/null |
                    sed -n 's/^[[:space:]]*Kernel modules:[[:space:]]*//p' |
                    tr ',' '\n'
                [ -n "$modalias" ] && timeout 10 modprobe -R "$modalias" 2>/dev/null
            } | sed 's/^[[:space:]]*//; s/[[:space:]]*$//; s/-/_/g' |
                grep -v '^$' | sort -u |
                jq -R -s 'split("\n") | map(select(length > 0))'
            ;;
        usb)
            [ -d "/sys/bus/usb/devices/$part" ] || return 1
            {
                for iface in /sys/bus/usb/devices/"$part":*; do
                    [ -d "$iface" ] || continue
                    modalias=$(cat "$iface/modalias" 2>/dev/null)
                    [ -n "$modalias" ] && timeout 10 modprobe -R "$modalias" 2>/dev/null
                done
                modalias=$(cat "/sys/bus/usb/devices/$part/modalias" 2>/dev/null)
                [ -n "$modalias" ] && timeout 10 modprobe -R "$modalias" 2>/dev/null
            } | sed 's/^[[:space:]]*//; s/[[:space:]]*$//; s/-/_/g' |
                grep -v '^$' | sort -u |
                jq -R -s 'split("\n") | map(select(length > 0))'
            ;;
        *)
            return 1
            ;;
    esac
}

inv_current_driver() {
    local key=${1:-} bus part

    bus=${key%%:*}
    part=${key#*:}

    case "$bus" in
        pci)
            basename "$(readlink -f "/sys/bus/pci/devices/$part/driver" 2>/dev/null)" 2>/dev/null
            ;;
        usb)
            for iface in /sys/bus/usb/devices/"$part":*; do
                [ -d "$iface" ] || continue
                if [ -L "$iface/driver" ]; then
                    basename "$(readlink -f "$iface/driver" 2>/dev/null)" 2>/dev/null
                    return 0
                fi
            done
            ;;
        *)
            return 1
            ;;
    esac
}
