#!/bin/bash
#
# handler.sh - job handler of the Kayra package service
#              (kayra-package-services).
#
# socat-link.sh starts one handler per job socket connection, with the job
# lock already held. The handler reads one NDJSON request, validates the
# command and performs the XBPS/source operation. It runs as root; source
# builds are delegated to the unprivileged kayra-builder user.
#
# Supported commands:
#   ping
#   status
#   plan <action> [target]
#   refresh | download | apply
#   repo-catalog
#   source-catalog
#   install <pkg> [expected]
#   remove <pkg> safe|recursive
#   update <pkg> [expected]
#   sysupdate full|download|apply [expected]
#   hold <pkg> on|off
#   clean cache|orphans|repo
#   check <pkg|all>
#   reconfigure <pkg|all> [force]
#   alternatives list|set <pkg> [group]
#   source-init
#   source-refresh [full]
#
# Response codes:
#   0 success, 1 not found, 2 busy, 3 operation failed, 4 invalid request,
#   6 unsupported
#
# Used commands: jq, logger, xbps-install, xbps-remove, xbps-query,
#                xbps-pkgdb, xbps-reconfigure, xbps-alternatives, xbps-rindex,
#                xbps-checkvers, xbps-uhelper, runuser, git, timeout, df, du,
#                awk, sort, comm, printf, date, nproc
#

set -uo pipefail
trap '' PIPE

export LC_ALL=C.UTF-8
PATH=/usr/bin:/usr/sbin:/bin:/sbin
umask 027

# shellcheck source=/dev/null
COMMON_LIB=${COMMON_LIB:-/usr/local/libexec/kayra-package-services/common.sh}
. "$COMMON_LIB"

if ! command -v jq >/dev/null 2>&1; then
    logger -t kayra-package-services -p user.err \
        "jq is not installed" 2>/dev/null || true
    exit 1
fi

# ------------------------------------------------------------------
# Request parsing
# ------------------------------------------------------------------
IFS= read -r -t 10 -n 4097 req || exit 0
(( ${#req} <= 4096 )) || {
    log_svc warn "Request is too large"
    exit 0
}

req_type=$(json_value "$req" '.type // empty')
[ "$req_type" = "req" ] || exit 0

JOB_ID=$(json_value "$req" '.id // empty')
[[ $JOB_ID =~ ^[A-Za-z0-9._-]{1,64}$ ]] || JOB_ID="$(date +%s%N)-$$"
JOB_OWNER=$(json_value "$req" '.owner // "unknown"')
JOB_CMD=$(json_value "$req" '.cmd // empty')
JOB_PARM=$(jq -c 'if (.parm | type) == "array" then .parm else [] end' <<<"$req" 2>/dev/null)
[[ -n "$JOB_PARM" ]] || JOB_PARM='[]'

if ! [[ $JOB_CMD =~ ^[a-z][a-z-]*$ ]]; then
    respond false 4 "Invalid command"
    exit 0
fi

case "$JOB_CMD" in
    ping|status) need=0 ;;
    plan) need=-1 ;;
    install|update) need=-1 ;;
    remove) need=2 ;;
    sysupdate) need=-1 ;;
    hold) need=2 ;;
    clean|check|source-init) need=1 ;;
    reconfigure|source-refresh) need=-1 ;;
    alternatives) need=-1 ;;
    refresh|download|apply|repo-catalog|source-catalog) need=0 ;;
    *) respond false 4 "Invalid command"; exit 0 ;;
esac

plen=$(parm_len "$JOB_PARM")
if (( need >= 0 && plen != need )); then
    respond false 4 "Invalid request parameters"
    exit 0
fi
if (( plen < 0 || plen > 3 )); then
    respond false 4 "Invalid request parameters"
    exit 0
fi

# ------------------------------------------------------------------
# Job state helpers
# ------------------------------------------------------------------
on_exit() {
    local rc=$?

    if (( JOB_DONE == 0 )); then
        state_write failed "$JOB_ID" "$JOB_CMD" "$JOB_OWNER" failed \
            "Job ended unexpectedly" null \
            "$(jq -cn --arg code "internal" --arg msg "Job ended unexpectedly" \
                '{code:$code,msg:$msg}')" false 2>/dev/null || true
        emit_event "$SL_LVL_ERR" job_failed "Job ended unexpectedly" \
            '{"code":"internal"}' 2>/dev/null || true
        respond false 3 "Job ended unexpectedly" '{"code":"internal"}' 2>/dev/null || true
    fi
    exit "$rc"
}

job_begin() {
    JOB_STARTED=$(date -u +%FT%TZ)
    rm -f "${RUN_DIR}/reboot-required" 2>/dev/null || true
    if ! job_log_init "$JOB_ID"; then
        respond false 3 "Cannot create job log" '{}'
        exit 0
    fi
    printf 'cmd=%s owner=%s parm=%s\n' "$JOB_CMD" "$JOB_OWNER" "$JOB_PARM" >>"$JOB_LOG"
    state_write running "$JOB_ID" "$JOB_CMD" "$JOB_OWNER" planning \
        "Preparing" null null false || true
    emit_event "$SL_LVL_INFO" job_started "Job started" \
        "$(jq -cn --arg cmd "$JOB_CMD" '{cmd:$cmd}')" || true
    trap on_exit EXIT
}

finish_ok() {  # finish_ok <code> <message> [data]
    local code=$1 message=$2 data=${3:-'{}'}

    JOB_DONE=1
    state_write done "$JOB_ID" "$JOB_CMD" "$JOB_OWNER" done "$message" null null \
        "$([[ -e "${RUN_DIR}/reboot-required" ]] && echo true || echo false)" \
        2>/dev/null || true
    emit_event "$SL_LVL_INFO" job_done "$message" "$data" || true
    respond true "$code" "$message" "$data"
    exit 0
}

refresh_after_transaction() {
    # The installed set and the available-update list changed. Use the
    # on-disk repository data; a full network sync is not needed here.
    cache_refresh 0 >/dev/null 2>&1 || true
}

finish_fail() {  # finish_fail <code> <message> [data]
    local code=$1 message=$2 data=${3:-'{}'}

    JOB_DONE=1
    state_write failed "$JOB_ID" "$JOB_CMD" "$JOB_OWNER" failed "$message" null \
        "$(jq -cn --arg code "failed" --arg msg "$message" '{code:$code,msg:$msg}')" \
        false 2>/dev/null || true
    emit_event "$SL_LVL_ERR" job_failed "$message" "$data" || true
    respond false "$code" "$message" "$data"
    exit 0
}

# ------------------------------------------------------------------
# Plans
# ------------------------------------------------------------------
plan_common() {  # plan_common <action> <backend> <installed> <available> <update> <packages-json> <source-json> <held-json>
    local action=$1 backend=$2 installed=$3 available=$4 update=$5
    local packages=${6:-[]} source=${7:-[]} held=${8:-[]}
    local summary fp disk

    summary=$(plan_summary "$packages")
    fp=$(jq -r \
        --argjson source "$source" \
        '[.[] | "\(.pkgver)|\(.action)"] + ($source | map("source|" + .)) |
         sort | join(";")' <<<"$packages" 2>/dev/null || true)
    local source_flag=0
    [[ "$(jq 'length' <<<"$source" 2>/dev/null || echo 0)" -gt 0 ]] && source_flag=1
    disk=$(disk_check \
        "$(jq -r '.sizes.download // 0' <<<"$summary")" \
        "$(jq -r '.sizes.install // 0' <<<"$summary")" \
        "$source_flag")

    jq -cn \
        --arg action "$action" --arg backend "$backend" \
        --argjson installed "$installed" --argjson available "$available" \
        --argjson update "$update" --argjson summary "$summary" \
        --argjson source "$source" --argjson held "$held" \
        --arg fingerprint "$fp" --argjson disk "$disk" \
        '{action:$action,backend:$backend,installed:$installed,
          available:$available,has_update:$update,
          packages:$summary.packages,counts:$summary.counts,sizes:$summary.sizes,
          source:$source,held:$held,fingerprint:$fingerprint,disk:$disk}'
}

plan_install() {  # plan_install <pkg>
    local pkg=$1 packages source held summary

    held=$(held_pkgs | sort -u | jq -R -s 'split("\n") | map(select(length > 0))')
    if is_installed "$pkg"; then
        plan_update "$pkg"
        return
    fi

    if in_repo "$pkg"; then
        packages=$(dry_run_install "$pkg" 0)
        source='[]'
        plan_common install binary false true false "$packages" "$source" "$held"
        return
    fi

    if source_template_exists "$pkg"; then
        source=$(jq -cn --arg pkg "$pkg" '[$pkg]')
        plan_common install source false true true '[]' "$source" "$held"
        return
    fi

    jq -cn --arg pkg "$pkg" \
        '{action:"install",found:false,backend:"none",installed:false,
          available:false,has_update:false,packages:[],source:[],held:[],
          counts:{updates:0,new:0,removes:0,total:0},
          sizes:{download:0,install:0},fingerprint:"",disk:null}'
}

plan_update() {  # plan_update <pkg>
    local pkg=$1 packages source held local_src

    if ! is_installed "$pkg"; then
        jq -cn --arg pkg "$pkg" \
            '{action:"update",found:false,backend:"none",installed:false,
              available:false,has_update:false,packages:[],source:[],held:[],
              counts:{updates:0,new:0,removes:0,total:0},
              sizes:{download:0,install:0},fingerprint:"",disk:null}'
        return
    fi

    held=$(held_pkgs | sort -u | jq -R -s 'split("\n") | map(select(length > 0))')
    if held_pkgs | grep -qxF "$pkg"; then
        plan_common update binary true true false '[]' '[]' "$held"
        return
    fi

    packages=$(dry_run_install "$pkg" 1)
    if jq -e 'length > 0' <<<"$packages" >/dev/null 2>&1; then
        plan_common update binary true true true "$packages" '[]' "$held"
        return
    fi

    local_src=$(local_source_pkgs | sort -u)
    local checkvers
    checkvers=""
    if printf '%s\n' "$local_src" | grep -qxF "$pkg" && source_template_exists "$pkg"; then
        checkvers=$(runuser -u "$BUILDER_USER" -- env HOME="$BUILD_HOME" \
            "$XBPS_CHECKVERS" -I -m "$pkg" -D "$PACKAGES_DIR" \
            -f '%n' 2>/dev/null || true)
    fi
    if [[ -n "$checkvers" ]]; then
        source=$(jq -cn --arg pkg "$pkg" '[$pkg]')
        plan_common update source true true true '[]' "$source" "$held"
        return
    fi

    plan_common update binary true true false '[]' '[]' "$held"
}

plan_remove() {  # plan_remove <pkg>
    local pkg=$1 packages revdeps summary held

    if ! is_installed "$pkg"; then
        jq -cn --arg pkg "$pkg" \
            '{action:"remove",found:false,backend:"binary",installed:false,
              available:false,has_update:false,packages:[],source:[],held:[],
              revdeps:[],counts:{updates:0,new:0,removes:0,total:0},
              sizes:{download:0,install:0},fingerprint:"",disk:null}'
        return
    fi

    packages=$(dry_run_remove "$pkg")
    revdeps=$("$XBPS_QUERY" -X "$pkg" 2>/dev/null |
        awk '{ print $1 }' | sort -u |
        jq -R -s 'split("\n") | map(select(length > 0))')
    held=$(held_pkgs | sort -u | jq -R -s 'split("\n") | map(select(length > 0))')
    summary=$(plan_summary "$packages")
    jq -cn \
        --argjson packages "$packages" --argjson revdeps "$revdeps" \
        --argjson held "$held" --argjson summary "$summary" \
        '{action:"remove",backend:"binary",installed:true,available:true,
          has_update:false,packages:$packages,counts:$summary.counts,
          sizes:$summary.sizes,source:[],held:$held,revdeps:$revdeps,
          fingerprint:([$packages[] | "\(.pkgver)|\(.action)"] | sort | join(";")),
          disk:null}'
}

plan_sysupdate() {  # plan_sysupdate [mode]
    local mode=${1:-full} packages source held summary

    packages=$(dry_run_install "" 1)
    source=$(source_updates | sort -u | jq -R -s 'split("\n") | map(select(length > 0))')
    held=$(held_pkgs | sort -u | jq -R -s 'split("\n") | map(select(length > 0))')
    plan_common "$mode" binary true true true "$packages" "$source" "$held"
}

# ------------------------------------------------------------------
# Commands
# ------------------------------------------------------------------
handle_plan() {
    local action target data

    action=$(parm_str "$JOB_PARM" 0)
    target=$(parm_str "$JOB_PARM" 1)

    case "$action" in
        install)
            pkg_valid "$target" || { respond false 4 "Invalid package"; exit 0; }
            data=$(plan_install "$target")
            ;;
        update)
            pkg_valid "$target" || { respond false 4 "Invalid package"; exit 0; }
            data=$(plan_update "$target")
            ;;
        remove)
            pkg_valid "$target" || { respond false 4 "Invalid package"; exit 0; }
            data=$(plan_remove "$target")
            ;;
        sysupdate)
            data=$(plan_sysupdate "$([ -n "$target" ] && echo "$target" || echo full)")
            ;;
        *)
            respond false 4 "Invalid plan action"
            exit 0
            ;;
    esac

    if [[ -z "$data" ]]; then
        respond false 3 "Cannot build plan"
        exit 0
    fi
    respond true 0 "plan" "$data"
    exit 0
}

handle_status() {
    local state lock busy source cache

    state=$( [ -r "$STATE_FILE" ] && cat "$STATE_FILE" || echo '{}' )
    jq -e . >/dev/null 2>&1 <<<"$state" || state='{}'
    if xbps_busy; then busy=true; else busy=false; fi
    if source_ready; then source=true; else source=false; fi
    if [[ -r "$UPDATES_FILE" ]]; then cache=true; else cache=false; fi

    respond true 0 "status" "$(jq -cn \
        --argjson state "$state" --argjson busy "$busy" \
        --argjson source "$source" --argjson cache "$cache" \
        '{state:$state,xbps_busy:$busy,source_ready:$source,updates_cache:$cache}')"
    exit 0
}

handle_refresh() {
    if cache_refresh; then
        finish_ok 0 "Package metadata refreshed" '{}'
    else
        finish_fail 3 "Repository refresh failed" '{"code":"offline"}'
    fi
}

handle_repo_catalog() {
    phase_event catalog "Preparing the repository package list"
    if ! repo_catalog_write; then
        finish_fail 3 "Repository catalog could not be written" \
            '{"code":"catalog_failed"}'
    fi
    if [[ ! -s "$REPO_CATALOG_FILE" ]]; then
        finish_fail 3 "Repository catalog is empty" \
            '{"code":"catalog_empty"}'
    fi
    finish_ok 0 "Repository catalog ready" '{}'
}

handle_source_catalog() {
    if ! source_tree_ready; then
        phase_event source_download "Preparing package source data"
        if ! source_init; then
            finish_fail 3 "Package source data could not be prepared" \
                '{"code":"source_init_failed"}'
        fi
    fi

    phase_event catalog "Preparing the source package list"
    if ! catalog_write; then
        finish_fail 3 "Source catalog could not be written" \
            '{"code":"catalog_failed"}'
    fi
    if [[ ! -s "$CATALOG_FILE" ]]; then
        finish_fail 3 "Source catalog is empty" \
            '{"code":"catalog_empty"}'
    fi
    finish_ok 0 "Source catalog ready" '{}'
}

handle_download() {
    local packages

    packages=$(dry_run_install "" 1)
    if [[ "$(jq 'length' <<<"$packages")" -eq 0 ]]; then
        finish_ok 0 "No updates to download" '{}'
    fi
    phase_event downloading "Downloading package updates"
    if ! run_logged "$TIMEOUT" 1800 "$XBPS_INSTALL" -D -uy; then
        finish_fail 3 "Download failed" '{"code":"download_failed"}'
    fi
    if [[ -r "$UPDATES_FILE" ]]; then
        jq --arg ts "$(date -u +%FT%TZ)" '.downloaded_at=$ts' "$UPDATES_FILE" \
            >"$UPDATES_FILE.tmp" && mv -f "$UPDATES_FILE.tmp" "$UPDATES_FILE" || true
    fi
    finish_ok 0 "Updates downloaded" '{}'
}

handle_install() {
    local pkg expected actual data

    pkg=$(parm_str "$JOB_PARM" 0)
    expected=$(parm_str "$JOB_PARM" 1)
    pkg_valid "$pkg" || finish_fail 4 "Invalid package" '{}'

    if is_installed "$pkg"; then
        finish_fail 1 "Package is already installed" "$(jq -cn --arg pkg "$pkg" '{pkg:$pkg,installed:true}')"
    fi

    if in_repo "$pkg"; then
        data=$(plan_install "$pkg")
        actual=$(jq -r '.fingerprint' <<<"$data")
        if [[ -n "$expected" && "$expected" != "$actual" ]]; then
            finish_fail 3 "Package plan changed" "$(jq -cn --arg expected "$expected" --arg actual "$actual" '{code:"plan_changed",expected:$expected,actual:$actual}')"
        fi
        if jq -e '.disk.low == true' <<<"$data" >/dev/null 2>&1; then
            finish_fail 3 "Not enough free space" "$(jq -c '{code:"disk_low",disk:.disk}' <<<"$data")"
        fi
        phase_event installing "Installing $pkg" "$(pkg_data "$pkg")"
        if run_logged "$XBPS_INSTALL" -Sy "$pkg"; then
            refresh_after_transaction
            finish_ok 0 "Package installed" "$(jq -cn --arg pkg "$pkg" '{pkg:$pkg,backend:"binary"}')"
        else
            finish_fail 3 "Package installation failed" "$(jq -cn --arg pkg "$pkg" '{pkg:$pkg,code:"install_failed"}')"
        fi
    fi

    if source_template_exists "$pkg"; then
        data=$(plan_install "$pkg")
        actual=$(jq -r '.fingerprint' <<<"$data")
        if [[ -n "$expected" && "$expected" != "$actual" ]]; then
            finish_fail 3 "Package plan changed" "$(jq -cn --arg expected "$expected" --arg actual "$actual" '{code:"plan_changed",expected:$expected,actual:$actual}')"
        fi
        if build_source "$pkg" 0; then
            refresh_after_transaction
            finish_ok 0 "Package installed from source" "$(jq -cn --arg pkg "$pkg" '{pkg:$pkg,backend:"source"}')"
        else
            finish_fail 3 "Source build failed" "$(jq -cn --arg pkg "$pkg" '{pkg:$pkg,code:"build_failed"}')"
        fi
    fi

    finish_fail 1 "Package not found" "$(jq -cn --arg pkg "$pkg" '{pkg:$pkg}')"
}

handle_update() {
    local pkg expected data actual

    pkg=$(parm_str "$JOB_PARM" 0)
    expected=$(parm_str "$JOB_PARM" 1)
    pkg_valid "$pkg" || finish_fail 4 "Invalid package" '{}'
    is_installed "$pkg" || finish_fail 1 "Package is not installed" '{}'

    if held_pkgs | grep -qxF "$pkg"; then
        finish_fail 3 "Package is held" '{"code":"held"}'
    fi

    data=$(plan_update "$pkg")
    actual=$(jq -r '.fingerprint' <<<"$data")
    if [[ -n "$expected" && "$expected" != "$actual" ]]; then
        finish_fail 3 "Package plan changed" "$(jq -cn --arg expected "$expected" --arg actual "$actual" '{code:"plan_changed",expected:$expected,actual:$actual}')"
    fi

    if [[ "$(jq -r '.backend' <<<"$data")" == "source" ]]; then
        if build_source "$pkg" 1; then
            refresh_after_transaction
            finish_ok 0 "Package updated from source" "$(jq -cn --arg pkg "$pkg" '{pkg:$pkg,backend:"source"}')"
        else
            finish_fail 3 "Source build failed" "$(jq -cn --arg pkg "$pkg" '{pkg:$pkg,code:"build_failed"}')"
        fi
    fi

    if [[ "$(jq -r '.has_update' <<<"$data")" != "true" ]]; then
        finish_ok 0 "Package is up to date" "$(jq -cn --arg pkg "$pkg" '{pkg:$pkg}')"
    fi
    phase_event installing "Updating $pkg" "$(pkg_data "$pkg")"
    if run_logged "$XBPS_INSTALL" -Suy "$pkg"; then
        refresh_after_transaction
        finish_ok 0 "Package updated" "$(jq -cn --arg pkg "$pkg" '{pkg:$pkg,backend:"binary"}')"
    else
        finish_fail 3 "Package update failed" "$(jq -cn --arg pkg "$pkg" '{pkg:$pkg,code:"update_failed"}')"
    fi
}

handle_remove() {
    local pkg mode data revdeps

    pkg=$(parm_str "$JOB_PARM" 0)
    mode=$(parm_str "$JOB_PARM" 1)
    pkg_valid "$pkg" || finish_fail 4 "Invalid package" '{}'
    [[ "$mode" == "safe" || "$mode" == "recursive" ]] ||
        finish_fail 4 "Invalid remove mode" '{}'
    is_installed "$pkg" || finish_fail 1 "Package is not installed" '{}'

    data=$(plan_remove "$pkg")
    revdeps=$(jq -r '.revdeps | join(" ")' <<<"$data")

    if [[ "$mode" == "safe" && -n "$revdeps" ]]; then
        finish_fail 3 "Package has reverse dependencies" \
            "$(jq -c '{code:"revdeps",revdeps:.revdeps}' <<<"$data")"
    fi

    phase_event removing "Removing $pkg" "$(pkg_data "$pkg")"
    if [[ "$mode" == "recursive" ]]; then
        run_logged "$XBPS_REMOVE" -R -y "$pkg" ||
            finish_fail 3 "Package removal failed" "$(jq -c '{code:"remove_failed",revdeps:.revdeps}' <<<"$data")"
    else
        run_logged "$XBPS_REMOVE" -y "$pkg" ||
            finish_fail 3 "Package removal failed" "$(jq -c '{code:"remove_failed"}' <<<"$data")"
    fi
    refresh_after_transaction
    finish_ok 0 "Package removed" "$(jq -cn --arg pkg "$pkg" '{pkg:$pkg}')"
}

handle_sysupdate() {
    local mode expected data actual source_list failed=0 reboot=false pkg
    local mode_arg

    mode_arg=$(parm_str "$JOB_PARM" 0)
    mode=${mode_arg:-full}
    expected=$(parm_str "$JOB_PARM" 1)

    case "$mode" in
        full|download|apply) ;;
        *) finish_fail 4 "Invalid sysupdate mode" '{}' ;;
    esac

    if [[ "$mode" == "download" ]]; then
        handle_download
    fi

    rm -f "${RUN_DIR}/reboot-required" 2>/dev/null || true

    if [[ "$mode" == "full" ]]; then
        phase_event refresh "Refreshing package metadata"
        run_logged "$TIMEOUT" 300 "$XBPS_INSTALL" -S ||
            finish_fail 3 "Repository sync failed" '{"code":"offline"}'
    fi

    data=$(plan_sysupdate "$mode")
    actual=$(jq -r '.fingerprint' <<<"$data")
    if [[ -n "$expected" && "$expected" != "$actual" ]]; then
        finish_fail 3 "System update plan changed" \
            "$(jq -cn --arg expected "$expected" --arg actual "$actual" \
                '{code:"plan_changed",expected:$expected,actual:$actual}')"
    fi
    if jq -e '.disk.low == true' <<<"$data" >/dev/null 2>&1; then
        finish_fail 3 "Not enough free space" "$(jq -c '{code:"disk_low",disk:.disk}' <<<"$data")"
    fi

    phase_event installing "Updating the system"
    if [[ "$(jq '.packages | length' <<<"$data")" -gt 0 ]]; then
        run_logged "$XBPS_INSTALL" -uy ||
            finish_fail 3 "System update failed" '{"code":"update_failed"}'
    fi

    source_list=$(jq -r '.source[]' <<<"$data")
    for pkg in $source_list; do
        if held_pkgs | grep -qxF "$pkg"; then
            continue
        fi
        if ! build_source "$pkg" 1; then
            failed=$((failed + 1))
        fi
    done

    if reboot_required_from_plan "$(jq -c '.packages' <<<"$data")"; then
        reboot=true
        install -d -m 0755 -o root -g root "$RUN_DIR" || true
        : >"${RUN_DIR}/reboot-required"
    fi

    refresh_after_transaction

    if (( failed > 0 )); then
        finish_fail 3 "System updated with failures" \
            "$(jq -cn --argjson failed "$failed" --argjson reboot "$reboot" \
                '{code:"partial",failed:$failed,reboot_required:$reboot}')"
    fi
    finish_ok 0 "System updated" \
        "$(jq -cn --argjson reboot "$reboot" '{reboot_required:$reboot}')"
}

handle_hold() {
    local pkg mode

    pkg=$(parm_str "$JOB_PARM" 0)
    mode=$(parm_str "$JOB_PARM" 1)
    pkg_valid "$pkg" || finish_fail 4 "Invalid package" '{}'
    [[ "$mode" == "on" || "$mode" == "off" ]] ||
        finish_fail 4 "Invalid hold mode" '{}'
    is_installed "$pkg" || finish_fail 1 "Package is not installed" '{}'

    if [[ "$mode" == "on" ]]; then
        run_logged "$XBPS_PKGDB" -m hold "$pkg" ||
            finish_fail 3 "Cannot hold package" '{}'
        refresh_after_transaction
        finish_ok 0 "Package held" "$(jq -cn --arg pkg "$pkg" '{pkg:$pkg,hold:true}')"
    else
        run_logged "$XBPS_PKGDB" -m unhold "$pkg" ||
            finish_fail 3 "Cannot unhold package" '{}'
        refresh_after_transaction
        finish_ok 0 "Package unheld" "$(jq -cn --arg pkg "$pkg" '{pkg:$pkg,hold:false}')"
    fi
}

handle_clean() {
    local mode before after

    mode=$(parm_str "$JOB_PARM" 0)
    before=$(du -sb /var/cache/xbps 2>/dev/null | awk '{print $1}')
    [[ -n "$before" ]] || before=0

    case "$mode" in
        cache)
            phase_event cleaning "Cleaning the package cache"
            run_logged "$XBPS_REMOVE" -O -y || true
            run_logged "$XBPS_REMOVE" -O -O -y || true
            rm -rf /var/cache/xbps/* 2>/dev/null || true
            ;;
        orphans)
            phase_event cleaning "Removing orphan packages"
            run_logged "$XBPS_REMOVE" -o -y ||
                finish_fail 3 "Orphan removal failed" '{}'
            ;;
        repo)
            phase_event cleaning "Cleaning the local package repository"
            "$XBPS_RINDEX" -c "$STAGING_REPO" >>"$JOB_LOG" 2>&1 || true
            ;;
        *)
            finish_fail 4 "Invalid clean mode" '{}'
            ;;
    esac

    after=$(du -sb /var/cache/xbps 2>/dev/null | awk '{print $1}')
    [[ -n "$after" ]] || after=0
    finish_ok 0 "Cleanup finished" \
        "$(jq -cn --argjson before "$before" --argjson after "$after" \
            '{freed:($before - $after)}')"
}

handle_check() {
    local target

    target=$(parm_str "$JOB_PARM" 0)
    [[ "$target" == "all" ]] || pkg_valid "$target" ||
        finish_fail 4 "Invalid package" '{}'

    phase_event checking "Checking package database"
    if [[ "$target" == "all" ]]; then
        run_logged "$XBPS_PKGDB" -a --checks files,dependencies,alternatives,pkgdb
    else
        run_logged "$XBPS_PKGDB" --checks files,dependencies,alternatives,pkgdb "$target"
    fi || finish_fail 3 "Package database check reported errors" \
        "$(jq -cn --arg log "$JOB_LOG" '{code:"check_failed",log:$log}')"
    finish_ok 0 "Package database check finished" \
        "$(jq -cn --arg log "$JOB_LOG" '{log:$log}')"
}

handle_reconfigure() {
    local pkg force=0

    pkg=$(parm_str "$JOB_PARM" 0)
    [[ $(parm_str "$JOB_PARM" 1) == "force" ]] && force=1
    [[ "$pkg" == "all" ]] || pkg_valid "$pkg" ||
        finish_fail 4 "Invalid package" '{}'

    if reconfigure_pkg "$pkg" "$force"; then
        finish_ok 0 "Reconfigure finished" \
            "$(jq -cn --arg pkg "$pkg" '{pkg:$pkg}')"
    else
        finish_fail 3 "Reconfigure failed" \
            "$(jq -cn --arg pkg "$pkg" --arg log "$JOB_LOG" '{pkg:$pkg,log:$log}')"
    fi
}

handle_alternatives() {
    local action pkg group

    action=$(parm_str "$JOB_PARM" 0)
    pkg=$(parm_str "$JOB_PARM" 1)
    group=$(parm_str "$JOB_PARM" 2)

    case "$action" in
        list)
            phase_event reading "Listing alternatives"
            run_logged "$XBPS_ALTERNATIVES" -l ${pkg:+"$pkg"} ||
                finish_fail 3 "Cannot list alternatives" '{}'
            finish_ok 0 "Alternatives listed" \
                "$(jq -cn --arg log "$JOB_LOG" '{log:$log}')"
            ;;
        set)
            pkg_valid "$pkg" || finish_fail 4 "Invalid package" '{}'
            phase_event configuring "Setting alternatives for $pkg" "$(pkg_data "$pkg")"
            if [[ -n "$group" ]]; then
                run_logged "$XBPS_ALTERNATIVES" -s "$pkg" -g "$group" ||
                    finish_fail 3 "Cannot set alternatives" '{}'
            else
                run_logged "$XBPS_ALTERNATIVES" -s "$pkg" ||
                    finish_fail 3 "Cannot set alternatives" '{}'
            fi
            finish_ok 0 "Alternatives set" "$(jq -cn --arg pkg "$pkg" '{pkg:$pkg}')"
            ;;
        *) finish_fail 4 "Invalid alternatives action" '{}' ;;
    esac
}

handle_source_init() {
    if source_init; then
        finish_ok 0 "Package source data ready" '{}'
    else
        finish_fail 3 "Package source setup failed" '{"code":"source_failed"}'
    fi
}

handle_source_refresh() {
    local full=0
    [[ $(parm_str "$JOB_PARM" 0) == "full" ]] && full=1

    if source_refresh "$full"; then
        finish_ok 0 "Package source data refreshed" '{}'
    else
        finish_fail 3 "Package source refresh failed" '{"code":"source_failed"}'
    fi
}

# ------------------------------------------------------------------
# Dispatch
# ------------------------------------------------------------------
case "$JOB_CMD" in
    ping)
        respond true 0 "pong" '{"service":"kayra-package-services","v":1}'
        ;;
    status)
        handle_status
        ;;
    plan)
        handle_plan
        ;;
    refresh)
        job_begin
        handle_refresh
        ;;
    repo-catalog)
        job_begin
        handle_repo_catalog
        ;;
    source-catalog)
        job_begin
        handle_source_catalog
        ;;
    download)
        job_begin
        handle_download
        ;;
    apply)
        job_begin
        handle_sysupdate apply
        ;;
    install)
        job_begin
        handle_install
        ;;
    remove)
        job_begin
        handle_remove
        ;;
    update)
        job_begin
        handle_update
        ;;
    sysupdate)
        job_begin
        handle_sysupdate "$(parm_str "$JOB_PARM" 0)"
        ;;
    hold)
        job_begin
        handle_hold
        ;;
    clean)
        job_begin
        handle_clean
        ;;
    check)
        job_begin
        handle_check
        ;;
    reconfigure)
        job_begin
        handle_reconfigure
        ;;
    alternatives)
        job_begin
        handle_alternatives
        ;;
    source-init)
        job_begin
        handle_source_init
        ;;
    source-refresh)
        job_begin
        handle_source_refresh
        ;;
    *)
        respond false 4 "Invalid command"
        ;;
esac
