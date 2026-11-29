#!/usr/bin/env bash
#
# kayra-xbps-clone.sh - prepare the void-packages source tree through the
# package service.
#
# This is a thin client used by maintenance/debug flows. The normal software
# manager no longer asks the user to download source data; the package service
# prepares it lazily when a source build is required.
#
# Usage: kayra-xbps-clone.sh
#
# Used commands: socat (via package-client.sh), jq
#

set -uo pipefail
export LC_ALL=C.UTF-8

source /usr/local/lib/kayra/i18n.sh
declare -n MSG=i18n_XBPS_MANAGER

source /usr/local/lib/kayra/klog.sh
source /usr/local/lib/kayra/notify.sh
source /usr/local/lib/kayra/package-client.sh

if ! package_service_available; then
    notify_error "${MSG[APP_NAME]}" "${MSG[SERVICE_DOWN]}"
    exit 1
fi

package_source_init
rc=$?
if [[ "$rc" -eq 2 ]]; then
    notify_warn "${MSG[APP_NAME]}" "${MSG[SERVICE_BUSY]}"
    exit 0
fi
if [[ "$rc" -ne 0 ]]; then
    notify_error "${MSG[APP_NAME]}" "${MSG[SERVICE_DOWN]}"
    exit 0
fi

if package_result_ok; then
    notify_ok "${MSG[APP_NAME]}" "${MSG[DOWNLOAD_OK]}"
    log INFO "Package source data is ready"
else
    notify_error "${MSG[APP_NAME]}" "${MSG[DOWNLOAD_FAIL]}"
    log ERROR "Package source setup failed: $(package_result_msg)"
fi
exit 0
