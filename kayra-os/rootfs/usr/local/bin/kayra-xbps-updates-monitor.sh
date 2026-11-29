#!/usr/bin/env bash
#
# kayra-xbps-updates-monitor.sh - Waybar module: available package updates.
#
# The monitor reads /var/cache/kayra/package-updates.json, which is produced by
# kayra-package-services. It never runs xbps itself. When auto_update is true
# and the cache is stale, it asks the package service for a refresh in the
# background. auto_download is opt-in and only pre-downloads packages; it never
# installs them.
#
# Used commands: jq, date, sleep, mkdir, flock, socat (via package-client.sh)
#
# Usage: kayra-xbps-updates-monitor.sh   (executed by the waybar module)

source /usr/local/lib/kayra/single-instance.sh
single_instance

export LC_ALL=C.UTF-8
set -uo pipefail

source /usr/local/lib/kayra/i18n.sh
declare -n MSG=i18n_XBPS_MANAGER

source /usr/local/lib/kayra/settings-conf.sh
source /usr/local/lib/kayra/package-client.sh
source /usr/local/lib/kayra/kayra-xbps-lock.sh

ICON=$(printf '%b' '\U000E923')
UPDATES_FILE=${UPDATES_FILE:-/var/cache/kayra/package-updates.json}
CHECK_PERIOD=5
STALE_SECONDS=21600
DOWNLOAD_RETRY=3600

command -v jq >/dev/null || { echo "jq not found" >&2; exit 1; }
mkdir -p "${XDG_CACHE_HOME:-$HOME/.cache}/kayra" 2>/dev/null || true

emit() {
    jq -cn --arg text "$1" --arg tooltip "$2" --arg class "$3" \
        '{text: $text, tooltip: $tooltip, class: $class}'
}

auto_update_enabled() {
    [[ "$(conf_get auto_update | head -n1)" == "true" ]]
}

auto_download_enabled() {
    [[ "$(conf_get auto_download | head -n1)" == "true" ]]
}

cache_get() {
    [[ -r "$UPDATES_FILE" ]] && cat "$UPDATES_FILE" 2>/dev/null || printf '{}\n'
}

cache_age() {
    local updated now
    [[ -r "$UPDATES_FILE" ]] || { echo 999999999; return; }
    updated=$(jq -r '.updated // empty' "$UPDATES_FILE" 2>/dev/null)
    [[ -n "$updated" ]] || { echo 999999999; return; }
    now=$(date +%s)
    updated=$(date -d "$updated" +%s 2>/dev/null || echo 0)
    echo $(( now - updated ))
}

refresh_async() {
    (
        flock -n 9 || exit 0
        package_refresh >/dev/null 2>&1
    ) 9>"${XDG_CACHE_HOME:-$HOME/.cache}/kayra/package-refresh.lock" &
}

download_async() {
    (
        flock -n 9 || exit 0
        package_download >/dev/null 2>&1
    ) 9>"${XDG_CACHE_HOME:-$HOME/.cache}/kayra/package-download.lock" &
}

last_download_attempt=0
last_json=""

package_ops_busy() {
    package_state_busy || xbps_busy
}

publish() {
    local data count updates new source held stale service_down tooltip text class json

    # While the package service or a native XBPS command is running, hide the
    # update icon: the lock/status module already shows the operation.
    if package_ops_busy; then
        json=$(emit "" "" "none")
        [[ "$json" == "$last_json" ]] && return 0
        last_json=$json
        printf '%s\n' "$json"
        return 0
    fi

    data=$(cache_get)
    updates=$(jq -r '.counts.updates // 0' <<<"$data" 2>/dev/null)
    new=$(jq -r '.counts.new // 0' <<<"$data" 2>/dev/null)
    source=$(jq -r '.counts.source // 0' <<<"$data" 2>/dev/null)
    held=$(jq -r '.counts.held // 0' <<<"$data" 2>/dev/null)
    stale=$(jq -r '.stale // false' <<<"$data" 2>/dev/null)
    count=$(( ${updates:-0} + ${new:-0} + ${source:-0} ))

    service_down=false
    package_service_available || service_down=true

    if (( count > 0 )); then
        text=$ICON
        class=updates
        tooltip=$(i18n_template "${MSG[UPDATES_TITLE]}" COUNT="$count")
        tooltip+=$'\n'"$(i18n_template "${MSG[UPDATES_BREAKDOWN]}" \
            UPDATES="$updates" NEW="$new" SOURCE="$source")"
        (( held > 0 )) && tooltip+=$'\n'"$(i18n_template "${MSG[UPDATE_HELD]}" COUNT="$held")"
        [[ "$stale" == "true" ]] && tooltip+=$'\n'"${MSG[UPDATE_STALE]}"
        [[ "$service_down" == "true" ]] && tooltip+=$'\n'"${MSG[SERVICE_DOWN]}"
    else
        text=""
        class=none
        tooltip=""
        [[ "$service_down" == "true" ]] && tooltip="${MSG[SERVICE_DOWN]}"
    fi

    json=$(emit "$text" "$tooltip" "$class")
    [[ "$json" == "$last_json" ]] && return 0
    last_json=$json
    printf '%s\n' "$json"
}

# Initial state: hidden when update tracking is disabled.
if auto_update_enabled; then
    publish
else
    last_json=$(emit "" "" "none")
    printf '%s\n' "$last_json"
fi

refresh_attempt=$(( $(date +%s) - STALE_SECONDS + 60 ))

while :; do
    conf_wait_change "$CHECK_PERIOD" || true

    if ! auto_update_enabled; then
        json=$(emit "" "" "none")
        if [[ "$json" != "$last_json" ]]; then
            last_json=$json
            printf '%s\n' "$json"
        fi
        continue
    fi

    if package_ops_busy; then
        publish
        continue
    fi

    now=$(date +%s)
    age=$(cache_age)
    if (( age > STALE_SECONDS && now - refresh_attempt > 300 )); then
        refresh_attempt=$now
        refresh_async
    fi

    data=$(cache_get)
    pending=$(( $(jq -r '.counts.updates // 0' <<<"$data" 2>/dev/null || echo 0) +
                $(jq -r '.counts.new // 0' <<<"$data" 2>/dev/null || echo 0) ))
    if auto_download_enabled &&
        [[ "$(jq -r '.downloaded_at // empty' <<<"$data" 2>/dev/null)" == "" ]] &&
        (( pending > 0 )) &&
        (( now - last_download_attempt > DOWNLOAD_RETRY )); then
        last_download_attempt=$now
        download_async
    fi

    publish
done
