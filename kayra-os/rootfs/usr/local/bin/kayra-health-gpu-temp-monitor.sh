#!/usr/bin/env bash
#
# kayra-health-gpu-temp-monitor.sh - Waybar GPU temperature monitor.
#
# Thin wrapper around the shared health-waybar.sh implementation. The module
# reads /run/kayra-health/state.json and prints one Waybar JSON line when its
# output changes.
#
# Used libraries: health-waybar.sh.
#
# Usage: kayra-health-gpu-temp-monitor.sh
#

set -uo pipefail
export LC_ALL=C.UTF-8

source /usr/local/lib/kayra/health-waybar.sh
health_module_main gpu-temp
