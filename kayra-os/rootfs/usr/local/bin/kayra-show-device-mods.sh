#!/usr/bin/env bash
#
# kayra-show-device-mods.sh - compatibility wrapper for the hardware inspector.
#
# Device-specific driver actions now live in kayra-hardware-inspector. The
# NVIDIA diagnostics entry is no longer part of this menu; it is offered by the
# inspector itself.
#
# Usage: kayra-show-device-mods.sh <device-key>
#
export LC_ALL=C.UTF-8
exec /usr/local/bin/kayra-hardware-inspector "${1:-}"
