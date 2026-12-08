#!/usr/bin/env bash
#
# kayra-xbps-updates-menu.sh - Fuzzel menu of available package updates.
#
# The list comes from /var/cache/kayra/package-updates.json, maintained by
# kayra-package-services. Source rebuilds are shown with an informational
# "(source)" tag; they are not a separate choice. "Check for updates" hands
# over to the normal update flow, which asks the service for a fresh plan.
# The menu is only available to kayra-admin members; other users exit silently.
#
# Usage: kayra-xbps-updates-menu.sh
#
# Used commands: jq, awk, printf, pkill, swaymsg, fuzzel, socat (via package-client.sh)
#

set -uo pipefail
export LC_ALL=C.UTF-8

SCRIPT_DIR=$(dirname "$(readlink -f "$0")")
UPDATES_FILE=${UPDATES_FILE:-/var/cache/kayra/package-updates.json}

source /usr/local/lib/kayra/i18n.sh
declare -n MSG=i18n_XBPS_MANAGER

source /usr/local/lib/kayra/admin.sh
require_kayra_admin

source /usr/local/lib/kayra/klog.sh
source /usr/local/lib/kayra/notify.sh
source /usr/local/lib/kayra/package-client.sh

if ! package_service_available; then
    notify_error "${MSG[APP_NAME]}" "${MSG[SERVICE_DOWN]}"
    exit 1
fi

if [[ ! -r "$UPDATES_FILE" ]]; then
    package_refresh
    rc=$?
    if [[ "$rc" -eq 2 ]]; then
        notify_warn "${MSG[APP_NAME]}" "${MSG[SERVICE_BUSY]}"
        exit 0
    fi
fi

if [[ ! -r "$UPDATES_FILE" ]]; then
    notify_error "${MSG[APP_NAME]}" "${MSG[NO_UPDATE_DATA]}"
    exit 0
fi

declare -a LINES=()
declare -a IDS=()

LINES+=("$(printf '%b' '\U000E923') ${MSG[CHECK_UPDATES]}")
IDS+=("")

while IFS=$'\t' read -r name kind; do
    [[ -n "$name" ]] || continue
    if [[ "$kind" == "source" ]]; then
        LINES+=("$name ${MSG[UPDATES_SOURCE_TAG]}")
    else
        LINES+=("$name")
    fi
    IDS+=("$name")
done < <(
    jq -r '.repo[]? | select(.action == "update" or .action == "install") |
        "\(.pkgver)\t\(.action)"' "$UPDATES_FILE" 2>/dev/null |
        while IFS=$'\t' read -r pkgver action; do
            [[ -n "$pkgver" ]] || continue
            name=${pkgver%_*}
            name=${name%-*}
            printf '%s\trepo\n' "$name"
        done
    jq -r '.source[]? | "\(.)\tsource"' "$UPDATES_FILE" 2>/dev/null
)

MAX_WIDTH=$(printf '%s\n' "${LINES[@]}" |
    awk '{ n = length($0) - 1 + 3; if (n > m) m = n } END { print m+0 }')

pkill -x fuzzel 2>/dev/null || true; [[ ${KAYRA_MOVE_POINTER:-0} == 1 ]] && swaymsg seat - cursor move 0 50 >/dev/null 2>&1 || true

SELECTED=$(printf '%s\n' "${LINES[@]}" |
    fuzzel --dmenu --anchor=top-left --log-no-syslog \
        --width="$MAX_WIDTH" --prompt="${MSG[UPDATES_PROMPT]}: ") || true
unset KAYRA_MOVE_POINTER
[[ -n "$SELECTED" ]] || exit 0

selected_id="__none__"
for i in "${!LINES[@]}"; do
    if [[ "${LINES[$i]}" == "$SELECTED" ]]; then
        selected_id=${IDS[$i]}
        break
    fi
done
[[ "$selected_id" == "__none__" ]] && exit 0

if [[ -z "$selected_id" ]]; then
    log INFO "Handing over to kayra-xbps-update.sh"
    exec "$SCRIPT_DIR/kayra-xbps-update.sh"
fi

log INFO "Opening package action for: $selected_id"
exec "$SCRIPT_DIR/kayra-xbps.sh" "$selected_id"
