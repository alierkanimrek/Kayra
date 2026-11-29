#!/usr/bin/env bash
#
# kayra-xbps-update.sh - update the whole system through the package service.
#
# The script refreshes the repository metadata first, then asks
# kayra-package-services for a plan, shows one confirmation with the
# download/install sizes, source rebuild information and held package count,
# then sends the sysupdate command. Binary packages are preferred; only
# packages already installed from the local source repository are rebuilt.
# There is no pkexec fallback.
#
# Usage: kayra-xbps-update.sh
#        kayra-xbps.sh -update
#
# Used commands: jq, df, notify-send (via notify.sh),
#                socat (via package-client.sh), loginctl
#

set -uo pipefail
export LC_ALL=C.UTF-8

source /usr/local/lib/kayra/i18n.sh
declare -n MSG=i18n_XBPS_MANAGER

source /usr/local/lib/kayra/klog.sh
source /usr/local/lib/kayra/notify.sh
source /usr/local/lib/kayra/package-client.sh

human_size() {
    awk -v b="$1" 'BEGIN {
        if (b < 1000 * 1048576) printf "%.1f MB", b / 1048576
        else                    printf "%.1f GB", b / 1073741824
    }'
}

free_bytes() {
    df -Pk / 2>/dev/null | awk 'NR == 2 { print $4 * 1024 }'
}

open_disk_usage() {
    local bin
    bin=$(command -v baobab 2>/dev/null || true)
    [[ -z "$bin" && -x /usr/sbin/baobab ]] && bin=/usr/sbin/baobab
    [[ -z "$bin" && -x /usr/bin/baobab ]] && bin=/usr/bin/baobab
    [[ -n "$bin" ]] || return 1
    if command -v setsid >/dev/null 2>&1; then
        setsid "$bin" / >/dev/null 2>&1 &
    else
        nohup "$bin" / >/dev/null 2>&1 &
    fi
}

if ! package_service_available; then
    notify_error "${MSG[APP_NAME]}" "${MSG[SERVICE_DOWN]}"
    log ERROR "Package service socket is not available"
    exit 1
fi

# The update plan must be based on fresh repository metadata. Refresh first
# (a service job, so long syncs are watched), then build the plan. The apply
# step does not sync again, so the fingerprint stays valid.
package_refresh
rc=$?
if [[ "$rc" -eq 2 ]]; then
    notify_warn "${MSG[APP_NAME]}" "${MSG[SERVICE_BUSY]}"
    exit 0
fi
if [[ "$rc" -ne 0 ]] || ! package_result_ok; then
    notify_error "${MSG[APP_NAME]}" "${MSG[UPDATE_FAIL]}"
    log ERROR "Repository refresh failed: $(package_result_msg)"
    exit 0
fi

package_plan sysupdate full
rc=$?
if [[ "$rc" -eq 2 ]]; then
    notify_warn "${MSG[APP_NAME]}" "${MSG[SERVICE_BUSY]}"
    exit 0
fi
if [[ "$rc" -ne 0 ]]; then
    notify_error "${MSG[APP_NAME]}" "${MSG[SERVICE_DOWN]}"
    exit 0
fi
if ! package_result_ok; then
    notify_error "${MSG[APP_NAME]}" "${MSG[UPDATE_FAIL]}"
    exit 0
fi

data=$(package_result_data)
total=$(jq -r '.counts.total // 0' <<<"$data")
source_count=$(jq -r '.source | length' <<<"$data")
held_count=$(jq -r '.held | length' <<<"$data")

if [[ "$total" -eq 0 && "$source_count" -eq 0 ]]; then
    notify_ok "${MSG[APP_NAME]}" "${MSG[UPDATE_NONE]}"
    exit 0
fi

if jq -e '.disk.low == true' <<<"$data" >/dev/null 2>&1; then
    action=$(notify_action "${MSG[APP_NAME]}" \
        "$(i18n_template "${MSG[UPDATE_CLEAN_CONFIRM]}" \
            INSTALL="$(human_size "$(jq -r '.disk.install // 0' <<<"$data")")" \
            FREE="$(human_size "$(jq -r '.disk.root_free // 0' <<<"$data")")")" \
        "clean=${MSG[ACTION_CLEAN]}" \
        "diskusage=${MSG[ACTION_DISK_USAGE]}" \
        "cancel=${MSG[ACTION_CANCEL]}") || true

    if [[ "$action" == "diskusage" ]]; then
        open_disk_usage && log INFO "Opened the disk usage analyzer"
        exit 0
    fi
    [[ "$action" == "clean" ]] || exit 0

    package_clean cache
    rc=$?
    if [[ "$rc" -eq 2 ]]; then
        notify_warn "${MSG[APP_NAME]}" "${MSG[SERVICE_BUSY]}"
        exit 0
    fi
    package_plan sysupdate full
    rc=$?
    if [[ "$rc" -eq 2 ]]; then
        notify_warn "${MSG[APP_NAME]}" "${MSG[SERVICE_BUSY]}"
        exit 0
    fi
    [[ "$rc" -eq 0 ]] || exit 0
    if ! package_result_ok; then
        notify_error "${MSG[APP_NAME]}" "${MSG[UPDATE_FAIL]}"
        exit 0
    fi
    data=$(package_result_data)
    if jq -e '.disk.low == true' <<<"$data" >/dev/null 2>&1; then
        notify_error "${MSG[APP_NAME]}" "${MSG[DISK_LOW]}"
        exit 0
    fi
fi

body=$(i18n_template "${MSG[UPDATE_CONFIRM]}" \
    COUNT="$(( total + source_count ))" \
    DOWNLOAD="$(human_size "$(jq -r '.sizes.download // 0' <<<"$data")")" \
    INSTALL="$(human_size "$(jq -r '.sizes.install // 0' <<<"$data")")" \
    FREE="$(human_size "$(free_bytes)")")

if [[ "$source_count" -gt 0 ]]; then
    body+=$'\n'"$(i18n_template "${MSG[UPDATE_SOURCE]}" \
        PACKAGES="$(jq -r '.source | join(", ")' <<<"$data")")"
fi
if [[ "$held_count" -gt 0 ]]; then
    body+=$'\n'"$(i18n_template "${MSG[UPDATE_HELD]}" COUNT="$held_count")"
fi

action=$(notify_action "${MSG[APP_NAME]}" "$body" \
    "update=${MSG[ACTION_UPDATE]}" "cancel=${MSG[ACTION_CANCEL]}") || true
[[ "$action" == "update" ]] || exit 0

expected=$(jq -r '.fingerprint // ""' <<<"$data")
log INFO "Starting system update"
package_sysupdate full "$expected"
rc=$?
if [[ "$rc" -eq 2 ]]; then
    notify_warn "${MSG[APP_NAME]}" "${MSG[SERVICE_BUSY]}"
    exit 0
fi
if [[ "$rc" -ne 0 ]]; then
    notify_error "${MSG[APP_NAME]}" "${MSG[SERVICE_DOWN]}"
    exit 0
fi

if ! package_result_ok; then
    code=$(package_result_code)
    data=$(package_result_data)
    if jq -e '.code == "disk_low"' <<<"$data" >/dev/null 2>&1; then
        notify_error "${MSG[APP_NAME]}" "${MSG[DISK_LOW]}"
    elif jq -e '.code == "partial"' <<<"$data" >/dev/null 2>&1; then
        notify_error "${MSG[APP_NAME]}" "${MSG[UPDATE_PARTIAL]}"
    elif [[ "$code" == "3" ]] &&
        jq -e '.code == "plan_changed"' <<<"$data" >/dev/null 2>&1; then
        notify_warn "${MSG[APP_NAME]}" "${MSG[PLAN_CHANGED]}"
    else
        notify_error "${MSG[APP_NAME]}" "${MSG[UPDATE_FAIL]}"
    fi
    log ERROR "System update failed: $(package_result_msg)"
    exit 0
fi

notify_ok "${MSG[APP_NAME]}" "${MSG[UPDATE_OK]}"
log INFO "System update finished"

if jq -e '.reboot_required == true' <<<"$(package_result_data)" >/dev/null 2>&1; then
    action=$(notify_action "${MSG[APP_NAME]}" "${MSG[REBOOT_REQUIRED]}" \
        "reboot=${MSG[ACTION_REBOOT_NOW]}" \
        "later=${MSG[ACTION_LATER]}") || true
    if [[ "$action" == "reboot" ]]; then
        log INFO "User requested reboot after package update"
        loginctl reboot
    fi
fi

exit 0
