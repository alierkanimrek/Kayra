#!/usr/bin/env bash
#
# kayra-xbps-manager.sh - entry point of the Kayra software manager.
#
# The source tree is an internal detail of kayra-package-services now. The
# manager no longer asks the user to download it and never falls back to
# pkexec: when the package service is not running the action fails with a
# clear message.
#
# Usage: kayra-xbps-manager.sh
#
# Used commands: dirname, readlink (via package-client.sh: socat, jq)
#

set -euo pipefail
export LC_ALL=C.UTF-8

source /usr/local/lib/kayra/i18n.sh
declare -n MSG=i18n_XBPS_MANAGER

source /usr/local/lib/kayra/klog.sh
source /usr/local/lib/kayra/notify.sh
source /usr/local/lib/kayra/package-client.sh

if ! package_service_available; then
    notify_error "${MSG[APP_NAME]}" "${MSG[SERVICE_DOWN]}"
    log ERROR "Package service socket is not available"
    exit 1
fi

exec "$(dirname "$(readlink -f "$0")")/kayra-xbps-menu.sh"
