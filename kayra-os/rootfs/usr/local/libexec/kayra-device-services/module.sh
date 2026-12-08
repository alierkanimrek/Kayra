#!/bin/bash
#
# module.sh - kernel module helpers for kayra-device-services.
#
# All calls are made with a validated module name; no client data is ever
# passed to a shell. The service never unloads a module in v1 because other
# devices may still use it.
#
# Used commands: modprobe, timeout, grep, basename, readlink
#

module_loaded() {  # module_loaded <module>
    grep -q "^$1[[:space:]]" /proc/modules 2>/dev/null
}

module_exists() {  # module_exists <module>
    timeout 10 modprobe -n "$1" >/dev/null 2>&1
}

module_load() {  # module_load <module>
    timeout 20 modprobe "$1" >/dev/null 2>&1
}

# module_driver_dirs <bus> <module>
# Prints the /sys/bus/<bus>/drivers/* directories that belong to the module.
module_driver_dirs() {
    local bus=$1 module=$2 dir mod

    for dir in /sys/bus/"$bus"/drivers/*; do
        [ -e "$dir/module" ] || continue
        mod=$(basename "$(readlink -f "$dir/module" 2>/dev/null)" 2>/dev/null)
        [ "$mod" = "$module" ] && printf '%s\n' "$dir"
    done
}
