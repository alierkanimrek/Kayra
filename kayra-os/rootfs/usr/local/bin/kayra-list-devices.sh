#!/usr/bin/env bash
#
# kayra-list-devices.sh - Collects PCI and USB devices with their kernel modules.
#
# The PCI/USB parsing lives in /usr/local/lib/kayra/device-inventory.sh so the
# user cache, the device service and future tools all use the same data.
#
# For every device the inventory reports:
#   * the kernel driver/module currently bound to it
#   * the other modules that could handle the device (alias resolution)
#   * a user-facing category and net interface names
#
# The result is written as JSON to:
#   ${XDG_CACHE_HOME:-$HOME/.cache}/kayra/devices.json
#
# Usage: kayra-list-devices.sh
#
# Used commands: lspci, lsusb, modprobe, jq, klog.sh, device-inventory.sh
#
export LC_ALL=C.UTF-8
set -uo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
DATA_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/kayra"
DATA_FILE="$DATA_DIR/devices.json"
INV_LIB="${KAYRA_DEVICE_INVENTORY:-/usr/local/lib/kayra/device-inventory.sh}"

# shellcheck source=/dev/null
[ -r /usr/local/lib/kayra/klog.sh ] && . /usr/local/lib/kayra/klog.sh

# Fallback logger when klog.sh is not available
if ! command -v log >/dev/null 2>&1; then
    log() { printf '%s\n' "$*"; }
fi

log INFO "Starting device collection"

for cmd in lspci lsusb modprobe jq; do
    command -v "$cmd" >/dev/null 2>&1 ||
        { log ERROR "Missing required command: $cmd"; exit 1; }
done

# shellcheck source=/dev/null
. "$INV_LIB"

if ! declare -F inv_all_json >/dev/null 2>&1; then
    log ERROR "Device inventory library not found: $INV_LIB"
    exit 1
fi

mkdir -p "$DATA_DIR" || { log ERROR "Cannot create $DATA_DIR"; exit 1; }

if ! inv_all_json > "$DATA_FILE.tmp"; then
    rm -f "$DATA_FILE.tmp"
    log ERROR "Could not collect device data"
    exit 1
fi
mv -f "$DATA_FILE.tmp" "$DATA_FILE" || {
    rm -f "$DATA_FILE.tmp"
    log ERROR "Could not write $DATA_FILE"
    exit 1
}

pci_count=$(jq '.pci | length' "$DATA_FILE")
usb_count=$(jq '.usb | length' "$DATA_FILE")

log INFO "Wrote $DATA_FILE (pci: $pci_count, usb: $usb_count)"
printf 'Devices written to %s (pci: %s, usb: %s)\n' \
    "$DATA_FILE" "$pci_count" "$usb_count"
