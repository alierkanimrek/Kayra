#!/usr/bin/env bash
#
# kayra-health-disk-open.sh - open the selected disk usage mount in baobab.
#
# The disk Waybar module shows the first configured mount while healthy and
# the most severe mount when a threshold is exceeded. This click action uses
# the same selection function as the module, so baobab opens exactly the mount
# the user sees.
#
# Used libraries: health-waybar.sh (health-waybar.sh also loads i18n, klog and
#                 notify).
# Used commands: jq, baobab.
#
# Usage: kayra-health-disk-open.sh
#

set -uo pipefail
export LC_ALL=C.UTF-8

source /usr/local/lib/kayra/health-waybar.sh

state=$(health_state_read) || state=""
if [ -z "$state" ] || ! health_state_fresh "$state"; then
    log ERROR "health state is not available or stale" >&2
    notify_error "$(hmsg NOTIFY_TITLE_DISK 'Disk usage')" \
        "$(hmsg MSG_DISK_OPEN_FAILED 'Could not open the selected disk')"
    exit 1
fi

mount=$(health_disk_selected_mount "$state")
if [ -z "$mount" ]; then
    log ERROR "no disk mount is available in the health state" >&2
    notify_error "$(hmsg NOTIFY_TITLE_DISK 'Disk usage')" \
        "$(hmsg MSG_DISK_OPEN_FAILED 'Could not open the selected disk')"
    exit 1
fi

log INFO "opening disk usage: $mount" >&2
baobab "$mount" &
exit 0
