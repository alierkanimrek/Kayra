#!/usr/bin/env bash
#
# kayra-show-devices.sh - compatibility wrapper for the hardware inspector.
#
# The device list and driver actions now live in the standalone
# kayra-hardware-inspector application. This wrapper keeps old callers and
# keybindings working.
#
# Usage: kayra-show-devices.sh [--all]
#
export LC_ALL=C.UTF-8
exec /usr/local/bin/kayra-hardware-inspector "$@"
