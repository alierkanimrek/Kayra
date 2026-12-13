#!/usr/bin/env bash
#
# kayra-xbps.sh - install, remove or update one package through the package
# service.
#
# The script is only a client: it asks kayra-package-services for a plan,
# shows one normal confirmation and sends the selected operation. Protected
# packages get a second removal warning before the request is sent. There is no
# pkexec fallback and no direct xbps-install/xbps-remove/xbps-src call. The
# source/binary distinction is displayed as information; the service decides
# the backend. It is available to kayra-admin members only.
#
# Usage: kayra-xbps.sh <package-name>
#        kayra-xbps.sh -update
#
# Protected packages stay visible in the package list. Their removal flow asks
# for a second, explicit confirmation after the normal removal confirmation;
# the package service does not enforce the protected list.
#
# Used commands: jq, awk, notify-send (via notify.sh),
#                socat (via package-client.sh)
# Used libraries: i18n.sh, admin.sh, klog.sh, notify.sh,
#                 package-client.sh, package-protect.sh
#

set -uo pipefail
export LC_ALL=C.UTF-8

SCRIPT_DIR=$(dirname "$(readlink -f "$0")")

source /usr/local/lib/kayra/i18n.sh
declare -n MSG=i18n_XBPS_MANAGER

source /usr/local/lib/kayra/admin.sh
require_kayra_admin

source /usr/local/lib/kayra/klog.sh
source /usr/local/lib/kayra/notify.sh
source /usr/local/lib/kayra/package-client.sh
source /usr/local/lib/kayra/package-protect.sh

human_size() {
    awk -v b="$1" 'BEGIN {
        if (b < 1000 * 1048576) printf "%.1f MB", b / 1048576
        else                    printf "%.1f GB", b / 1073741824
    }'
}

case "${1:-}" in
    -update|--update)
        exec "$SCRIPT_DIR/kayra-xbps-update.sh"
        ;;
esac

pkg=${1:-}
[[ -n "$pkg" ]] || exit 1
if [[ ! $pkg =~ ^[A-Za-z0-9][A-Za-z0-9._+-]*$ ]] || (( ${#pkg} > 128 )); then
    exit 1
fi

if ! package_service_available; then
    notify_error "${MSG[APP_NAME]}" "${MSG[SERVICE_DOWN]}"
    log ERROR "Package service socket is not available"
    exit 1
fi

service_busy() {
    if [[ "$1" -eq 2 ]]; then
        notify_warn "${MSG[APP_NAME]}" "${MSG[SERVICE_BUSY]}"
        log WARN "Package service is busy"
        return 0
    fi
    if [[ "$1" -ne 0 ]]; then
        notify_error "${MSG[APP_NAME]}" "${MSG[SERVICE_DOWN]}"
        log ERROR "Package service transport error"
        return 0
    fi
    return 1
}

show_failure() {  # show_failure <fallback-message>
    local text=$1 code data

    code=$(package_result_code)
    data=$(package_result_data)
    if [[ "$code" == "2" ]]; then
        notify_warn "${MSG[APP_NAME]}" "${MSG[SERVICE_BUSY]}"
    elif [[ "$code" == "3" ]] && jq -e '.code == "disk_low"' <<<"$data" >/dev/null 2>&1; then
        notify_error "${MSG[APP_NAME]}" "${MSG[DISK_LOW]}"
    else
        notify_error "${MSG[APP_NAME]}" "$text"
    fi
    log ERROR "Package operation failed: $(package_result_msg)"
}

PROTECTED_CONFIRMED=""

protected_remove_guard() {  # protected_remove_guard <pkg> [pkg...]
    local pkg=$1
    shift
    local name action body names
    local -a pending=()

    for name in "$pkg" "$@"; do
        [[ -n "$name" ]] || continue
        package_is_protected "$name" || continue
        [[ "$PROTECTED_CONFIRMED" == *",$name,"* ]] && continue
        pending+=("$name")
    done
    (( ${#pending[@]} > 0 )) || return 0

    names=$(printf '%s\n' "${pending[@]}" |
        awk 'BEGIN { first = 1 } { if (!first) printf ", "; printf "%s", $0; first = 0 }')
    body=$(i18n_template "${MSG[PROTECTED_REMOVE_WARNING]}" PACKAGE="$names")

    action=$(NOTIFY_URGENCY=critical NOTIFY_ICON='\U000F0026' \
        notify_action "${MSG[APP_NAME]}" "$body" \
        "remove=${MSG[ACTION_REMOVE_ANYWAY]}" \
        "cancel=${MSG[ACTION_CANCEL]}") || true

    if [[ "$action" != "remove" ]]; then
        log INFO "Protected package removal cancelled: $names"
        return 1
    fi

    for name in "${pending[@]}"; do
        PROTECTED_CONFIRMED+=",$name,"
    done
    log WARN "Protected package removal confirmed: $names"
    return 0
}

# ---- installed package -----------------------------------------------------
if xbps-query -S "$pkg" >/dev/null 2>&1; then
    package_plan update "$pkg"
    rc=$?
    service_busy "$rc" && exit 0
    if ! package_result_ok; then
        show_failure "${MSG[UPDATE_PKG_FAIL]}"
        exit 0
    fi
    data=$(package_result_data)
    has_update=$(jq -r '.has_update // false' <<<"$data")

    if [[ "$has_update" == "true" ]]; then
        action=$(notify_action "${MSG[APP_NAME]}" \
            "$(i18n_template "${MSG[INSTALLED_CONFIRM]}" PACKAGE="$pkg")" \
            "remove=${MSG[ACTION_REMOVE]}" \
            "update=${MSG[ACTION_UPDATE]}" \
            "sysupdate=${MSG[ACTION_SYS_UPDATE]}") || true
    else
        action=$(notify_action "${MSG[APP_NAME]}" \
            "$(i18n_template "${MSG[REMOVE_CONFIRM]}" PACKAGE="$pkg")" \
            "remove=${MSG[ACTION_REMOVE]}") || true
    fi

    case "$action" in
        remove)
            if ! package_protect_ready; then
                notify_error "${MSG[APP_NAME]}" "${MSG[PROTECTED_LIST_MISSING]}"
                log ERROR "Protected package list is not readable: $PROTECTED_PACKAGES_FILE"
                exit 0
            fi
            if ! protected_remove_guard "$pkg"; then
                exit 0
            fi

            phase_msg=$(i18n_template "${MSG[LOCK_REMOVE]}" PACKAGE="$pkg")
            log INFO "$phase_msg"
            package_remove "$pkg" safe
            rc=$?
            service_busy "$rc" && exit 0
            if package_result_ok; then
                notify_ok "${MSG[APP_NAME]}" "$pkg"$'\n'"${MSG[REMOVE_OK]}"
                log INFO "Package removed: $pkg"
                exit 0
            fi
            code=$(package_result_code)
            data=$(package_result_data)
            if [[ "$code" == "3" ]] &&
                jq -e '.code == "revdeps"' <<<"$data" >/dev/null 2>&1; then
                deps=$(jq -r '.revdeps | join(", ")' <<<"$data")
                action=$(notify_action "${MSG[APP_NAME]}" \
                    "$(i18n_template "${MSG[REVDeps_CONFIRM]}" PACKAGE="$pkg" PACKAGES="$deps")" \
                    "recursive=${MSG[ACTION_REMOVE_DEPS]}" \
                    "cancel=${MSG[ACTION_CANCEL]}") || true
                if [[ "$action" == "recursive" ]]; then
                    mapfile -t revdep_list < <(
                        jq -r '.revdeps[]?' <<<"$data"
                    )
                    if (( ${#revdep_list[@]} > 0 )) &&
                        ! protected_remove_guard "${revdep_list[@]}"; then
                        exit 0
                    fi

                    package_remove "$pkg" recursive
                    rc=$?
                    service_busy "$rc" && exit 0
                    if package_result_ok; then
                        notify_ok "${MSG[APP_NAME]}" "$pkg"$'\n'"${MSG[REMOVE_OK]}"
                        exit 0
                    fi
                    show_failure "${MSG[REMOVE_FAIL]}"
                fi
            else
                show_failure "${MSG[REMOVE_FAIL]}"
            fi
            ;;
        update)
            expected=$(jq -r '.fingerprint // ""' <<<"$data")
            log INFO "$(i18n_template "${MSG[LOCK_INSTALL]}" PACKAGE="$pkg")"
            package_update "$pkg" "$expected"
            rc=$?
            service_busy "$rc" && exit 0
            if package_result_ok; then
                notify_ok "${MSG[APP_NAME]}" "$pkg"$'\n'"${MSG[UPDATE_PKG_OK]}"
                log INFO "Package updated: $pkg"
            else
                show_failure "${MSG[UPDATE_PKG_FAIL]}"
            fi
            ;;
        sysupdate)
            exec "$SCRIPT_DIR/kayra-xbps-update.sh"
            ;;
    esac
    exit 0
fi

# ---- package not installed -------------------------------------------------
package_plan install "$pkg"
rc=$?
service_busy "$rc" && exit 0
if ! package_result_ok; then
    show_failure "${MSG[INSTALL_FAIL]}"
    exit 0
fi
data=$(package_result_data)

if ! jq -e '.available == true' <<<"$data" >/dev/null 2>&1; then
    notify_error "${MSG[APP_NAME]}" "$(i18n_template "${MSG[MSG_NOT_FOUND]}" PACKAGE="$pkg")"
    log WARN "Package not found: $pkg"
    exit 0
fi

backend=$(jq -r '.backend // "binary"' <<<"$data")
download=$(jq -r '.sizes.download // 0' <<<"$data")
install=$(jq -r '.sizes.install // 0' <<<"$data")

if [[ "$backend" == "source" ]]; then
    info=$(i18n_template "${MSG[INFO_SOURCE]}" PACKAGE="$pkg")
else
    info=$(i18n_template "${MSG[INFO_BINARY]}" \
        PACKAGE="$pkg" DOWNLOAD="$(human_size "$download")" INSTALL="$(human_size "$install")")
fi

if jq -e '.disk.low == true' <<<"$data" >/dev/null 2>&1; then
    notify_error "${MSG[APP_NAME]}" "${MSG[DISK_LOW]}"
    exit 0
fi

action=$(notify_action "${MSG[APP_NAME]}" \
    "$(i18n_template "${MSG[INSTALL_CONFIRM]}" PACKAGE="$pkg")"$'\n'"$info" \
    "install=${MSG[ACTION_INSTALL]}" \
    "cancel=${MSG[ACTION_CANCEL]}") || true
[[ "$action" == "install" ]] || exit 0

expected=$(jq -r '.fingerprint // ""' <<<"$data")
log INFO "$(i18n_template "${MSG[LOCK_INSTALL]}" PACKAGE="$pkg")"
package_install "$pkg" "$expected"
rc=$?
service_busy "$rc" && exit 0
if package_result_ok; then
    notify_ok "${MSG[APP_NAME]}" "$pkg"$'\n'"${MSG[INSTALL_OK]}"
    log INFO "Package installed: $pkg"
else
    show_failure "${MSG[INSTALL_FAIL]}"
fi
exit 0
