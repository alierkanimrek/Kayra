#!/usr/bin/env bash
#
# kayra-xbps-menu.sh - Kayra OS software menu.
#
# Read-only view: installed packages, repository packages and the source
# catalog maintained by kayra-package-services are merged into one fuzzel
# menu. Repository names come from /var/cache/kayra/package-repo.list; when the
# cache is missing the menu asks the package service to build it and shows a
# notification. If the local repository data is absent as well, the menu asks
# for a normal refresh (xbps-install -S) before rebuilding it. The menu itself
# never runs a repository query. Installed packages carry a leading check icon;
# the translated [installed] and [source] text labels remain for search and
# accessibility. The fuzzel width is calculated from the longest rendered line.
# The package list stays hidden until the user starts typing. The source/binary
# distinction is shown as information only; the package service decides how a
# package is installed. The menu is available to kayra-admin members only.
#
# Used commands: xbps-query -l, jq, awk, sort, printf, pkill, fuzzel,
#                readlink, socat (via package-client.sh), notify-send (via notify.sh)
#
# Usage: kayra-xbps-menu.sh

set -uo pipefail
export LC_ALL=C.UTF-8

SCRIPT_DIR=$(dirname "$(readlink -f "$0")")
CATALOG_FILE=${CATALOG_FILE:-/var/cache/kayra/package-catalog.json}
REPO_CATALOG_FILE=${REPO_CATALOG_FILE:-/var/cache/kayra/package-repo.list}

source /usr/local/lib/kayra/i18n.sh
declare -n MSG=i18n_XBPS_MANAGER

source /usr/local/lib/kayra/admin.sh
require_kayra_admin

source /usr/local/lib/kayra/klog.sh
source /usr/local/lib/kayra/notify.sh
source /usr/local/lib/kayra/package-client.sh

# Symbols Nerd Font Mono "check": only installed packages carry a leading icon.
ICON_INSTALLED=$(printf '%b' '\U000F012C')

# Strip the revision and version from a pkgver without spawning a subshell per
# package. The old menu called a helper in $(...) for every repository entry,
# which made right-click startup take several seconds on a full repository.
declare -A INSTALLED=()
declare -A IN_REPO=()
declare -A IN_SOURCE=()
declare -a PKGVER_LIST=()

mapfile -t PKGVER_LIST < <(xbps-query -l 2>/dev/null | awk '{ print $2 }')
for pkgver in "${PKGVER_LIST[@]}"; do
    [[ -n "$pkgver" ]] || continue
    name=${pkgver%_*}
    INSTALLED["${name%-*}"]=1
done

if [[ ! -s "$REPO_CATALOG_FILE" ]]; then
    if ! package_service_available; then
        notify_error "${MSG[APP_NAME]}" "${MSG[SERVICE_DOWN]}"
        log ERROR "Package service is not available; cannot prepare the catalog"
        exit 1
    fi

    notify_info "${MSG[APP_NAME]}" "${MSG[CATALOG_PREPARING]}"
    package_repo_catalog
    rc=$?
    if [[ "$rc" -eq 2 ]]; then
        notify_warn "${MSG[APP_NAME]}" "${MSG[SERVICE_BUSY]}"
        exit 1
    fi

    if [[ "$rc" -ne 0 || ! -s "$REPO_CATALOG_FILE" ]]; then
        data=$(package_result_data)
        if [[ "$rc" -eq 0 ]] &&
            jq -e '.code == "catalog_empty"' <<<"$data" >/dev/null 2>&1; then
            # The local repodata is absent. Ask for a normal repository
            # refresh (xbps-install -S) and rebuild the catalog once.
            notify_info "${MSG[APP_NAME]}" "${MSG[REPO_DATA_MISSING]}"
            package_refresh
            rc=$?
            if [[ "$rc" -eq 2 ]]; then
                notify_warn "${MSG[APP_NAME]}" "${MSG[SERVICE_BUSY]}"
                exit 1
            fi
            if [[ "$rc" -ne 0 ]] || ! package_result_ok ||
                [[ ! -s "$REPO_CATALOG_FILE" ]]; then
                notify_error "${MSG[APP_NAME]}" "${MSG[CATALOG_FAILED]}"
                log ERROR "Repository refresh did not produce a catalog"
                exit 1
            fi
        else
            notify_error "${MSG[APP_NAME]}" "${MSG[CATALOG_FAILED]}"
            log ERROR "Repository catalog could not be prepared"
            exit 1
        fi
    fi
fi

if [[ ! -s "$CATALOG_FILE" ]]; then
    if package_service_available; then
        notify_info "${MSG[APP_NAME]}" "${MSG[SOURCE_CATALOG_PREPARING]}"
        package_source_catalog
        rc=$?
        if [[ "$rc" -eq 2 ]]; then
            notify_warn "${MSG[APP_NAME]}" "${MSG[SERVICE_BUSY]}"
        elif [[ "$rc" -ne 0 || ! -s "$CATALOG_FILE" ]]; then
            notify_warn "${MSG[APP_NAME]}" "${MSG[SOURCE_CATALOG_FAILED]}"
            log WARN "Source catalog could not be prepared"
        fi
    else
        notify_warn "${MSG[APP_NAME]}" "${MSG[SOURCE_CATALOG_FAILED]}"
    fi
fi

# The package service writes this sorted name list with the repository
# metadata. The menu never queries the repository itself.
mapfile -t PKGVER_LIST < "$REPO_CATALOG_FILE"
for name in "${PKGVER_LIST[@]}"; do
    [[ -n "$name" ]] || continue
    IN_REPO["$name"]=1
done

if [[ -r "$CATALOG_FILE" ]]; then
    mapfile -t PKGVER_LIST < <(jq -r '.packages[]?.name // empty' \
        "$CATALOG_FILE" 2>/dev/null || true)
    for name in "${PKGVER_LIST[@]}"; do
        [[ -n "$name" ]] || continue
        IN_SOURCE["$name"]=1
    done
fi

declare -a LINES=()
declare -a IDS=()
MAX_WIDTH=0

while IFS= read -r name; do
    [[ -n "$name" ]] || continue

    if [[ -n "${INSTALLED[$name]:-}" ]]; then
        line="$ICON_INSTALLED $name"
        # The icon is one Unicode character but roughly three columns wide.
        display_width=$(( ${#line} + 2 ))
    else
        line="$name"
        display_width=${#line}
    fi

    if [[ -n "${INSTALLED[$name]:-}" ]]; then
        line+=" ${MSG[TAG_INSTALLED]}"
        display_width=$(( display_width + ${#MSG[TAG_INSTALLED]} + 1 ))
    fi
    if [[ -n "${IN_SOURCE[$name]:-}" && -z "${IN_REPO[$name]:-}" ]]; then
        line+=" ${MSG[TAG_SOURCE]}"
        display_width=$(( display_width + ${#MSG[TAG_SOURCE]} + 1 ))
    fi

    (( display_width > MAX_WIDTH )) && MAX_WIDTH=$display_width
    LINES+=("$line")
    IDS+=("$name")
done < <(
    {
        printf '%s\n' "${!INSTALLED[@]}"
        printf '%s\n' "${!IN_REPO[@]}"
        printf '%s\n' "${!IN_SOURCE[@]}"
    } | sed '/^$/d' | sort -u
)

if [[ ${#LINES[@]} -eq 0 ]]; then
    notify_info "${MSG[APP_NAME]}" "${MSG[NO_DATA]}"
    log WARN "No packages found in the repositories or the source catalog"
    exit 0
fi

log INFO "Loaded ${#INSTALLED[@]} installed, ${#IN_REPO[@]} repository and ${#IN_SOURCE[@]} source packages"

pkill -x fuzzel 2>/dev/null || true

SELECTED=$(printf '%s\n' "${LINES[@]}" |
    fuzzel --dmenu --anchor=top-left --log-no-syslog \
        --hide-before-typing \
        --width="$MAX_WIDTH" --prompt="${MSG[PACKAGES_PROMPT]}: ") || true
[[ -n "$SELECTED" ]] || exit 0

selected_id=""
for i in "${!LINES[@]}"; do
    if [[ "${LINES[$i]}" == "$SELECTED" ]]; then
        selected_id=${IDS[$i]}
        break
    fi
done
[[ -n "$selected_id" ]] || exit 0

"$SCRIPT_DIR/kayra-xbps.sh" "$selected_id"
exit 0
