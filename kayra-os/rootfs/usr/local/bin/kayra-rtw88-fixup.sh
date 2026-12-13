#!/bin/sh
# kayra-rtw88-fixup.sh - apply the Realtek rtw88 power-save workaround only
#                        on systems that have an rtw88 device.
#
# Some Realtek Wi-Fi cards driven by the rtw88 family drop connections because
# of ASPM/LPS. The workaround is two modprobe options; shipping the file to
# every installation would change the power behaviour of unaffected systems.
# This helper detects an rtw88 device first and only then writes
# /etc/modprobe.d/rtw88.conf. When no device is present and the file still
# contains exactly the generated workaround, the stale file is removed.
#
# The options take effect on the next boot or after the rtw88 modules are
# reloaded; this helper does not reload modules.
#
# Runs as root. Called once at first boot by 07-first-run-actions.sh; it is
# idempotent and may be run again manually.
#
# Usage: kayra-rtw88-fixup.sh
#
# Used libraries: none.
# Used commands: awk, cat, chmod, chown, grep, id, lspci, lsusb, mkdir, printf,
#                rm
#

export LC_ALL=C.UTF-8
set -u

CONF_FILE=/etc/modprobe.d/rtw88.conf
CONTENT='options rtw88_core disable_lps_deep=y
options rtw88_pci disable_aspm=y'

if [ "$(id -u)" -ne 0 ]; then
    printf 'kayra-rtw88-fixup: must be run as root\n' >&2
    exit 1
fi

# rtw88_present: 0 when a PCI or USB device handled by the rtw88 family exists.
rtw88_present() {
    if command -v lspci >/dev/null 2>&1; then
        # Driver already bound or offered by the kernel for this device.
        if lspci -nnk 2>/dev/null | awk '
            /Kernel driver in use: rtw88_/ { found = 1 }
            /Kernel modules:/ && /rtw88_/ { found = 1 }
            END { exit(found ? 0 : 1) }
        '; then
            return 0
        fi
        # Fallback when the kernel module list is unavailable: known PCI IDs.
        if lspci -nn 2>/dev/null | grep -Eqi \
            '\[(10ec:(b822|c821|c822|d723|8813)|0bda:(b812|c820|c821|c811|c82c|d723))\]'; then
            return 0
        fi
    fi
    if command -v lsusb >/dev/null 2>&1; then
        if lsusb 2>/dev/null | grep -Eqi \
            'ID (0bda:(b812|c820|c821|c811|c82c|d723))'; then
            return 0
        fi
    fi
    return 1
}

if rtw88_present; then
    mkdir -p "$(dirname "$CONF_FILE")" || exit 1
    if [ -r "$CONF_FILE" ] && [ "$(cat "$CONF_FILE")" = "$CONTENT" ]; then
        printf 'kayra-rtw88-fixup: workaround already active\n'
        exit 0
    fi
    printf '%s\n' "$CONTENT" >"$CONF_FILE" || exit 1
    chmod 0644 "$CONF_FILE" || exit 1
    chown root:root "$CONF_FILE" || exit 1
    printf 'kayra-rtw88-fixup: workaround written to %s\n' "$CONF_FILE"
    exit 0
fi

# No rtw88 device: remove only the generated workaround, never user edits.
if [ -r "$CONF_FILE" ] && [ "$(cat "$CONF_FILE")" = "$CONTENT" ]; then
    rm -f "$CONF_FILE" || exit 1
    printf 'kayra-rtw88-fixup: no rtw88 device, removed stale %s\n' "$CONF_FILE"
    exit 0
fi

printf 'kayra-rtw88-fixup: no rtw88 device, nothing to do\n'
exit 0
