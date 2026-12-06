#!/bin/bash
#
# common.sh - shared helpers for the Kayra package service (source it; do not
# execute it).
#
# The package service is the only root component that mutates the XBPS
# database. This file keeps the paths, request validation, state/event output
# and the source-build/local-repository helpers in one place so the handler and
# the query/status paths cannot drift apart.
#
# Runtime paths are overridable through the environment. The service uses the
# defaults below; tests set RUN_DIR, PACKAGES_DIR, XBPS_HOSTDIR, ...
#
# Used commands: jq, date, mktemp, mv, chmod, install, xbps-install,
#                xbps-remove, xbps-query, xbps-pkgdb, xbps-reconfigure,
#                xbps-alternatives, xbps-rindex, xbps-checkvers, xbps-uhelper,
#                runuser, git, awk, sed, sort, comm, df, du, find, timeout,
#                logger
#

set -uo pipefail
trap '' PIPE

export LC_ALL=C.UTF-8
PATH=/usr/bin:/usr/sbin:/bin:/sbin
umask 027

RUN_DIR=${RUN_DIR:-/run/kayra-package-services}
STATE_FILE=${STATE_FILE:-$RUN_DIR/state.json}
EVENTS_FILE=${EVENTS_FILE:-$RUN_DIR/events.ndjson}
JOB_LOG_DIR=${JOB_LOG_DIR:-/var/log/kayra-package-services/jobs}
JOB_LOG_MAX_AGE_DAYS=${JOB_LOG_MAX_AGE_DAYS:-30}
PACKAGES_DIR=${PACKAGES_DIR:-/var/spool/void-packages}
XBPS_HOSTDIR=${XBPS_HOSTDIR:-/var/lib/kayra/xbps/hostdir}
XBPS_MASTERDIR=${XBPS_MASTERDIR:-/var/lib/kayra/xbps/masterdir-x86_64}
LOCAL_REPO=${LOCAL_REPO:-$XBPS_HOSTDIR/binpkgs/kayra}
STAGING_REPO=${STAGING_REPO:-/var/lib/kayra/xbps/repo}
CACHE_DIR=${CACHE_DIR:-/var/cache/kayra}
UPDATES_FILE=${UPDATES_FILE:-$CACHE_DIR/package-updates.json}
CATALOG_FILE=${CATALOG_FILE:-$CACHE_DIR/package-catalog.json}
REPO_CATALOG_FILE=${REPO_CATALOG_FILE:-$CACHE_DIR/package-repo.list}
OPTIONS_FILE=${OPTIONS_FILE:-/etc/kayra/xbps-options.conf}
BUILDER_USER=${BUILDER_USER:-kayra-builder}
BUILD_HOME=${BUILD_HOME:-/var/lib/kayra-builder}
XBPS_INSTALL=${XBPS_INSTALL:-/usr/sbin/xbps-install}
XBPS_REMOVE=${XBPS_REMOVE:-/usr/sbin/xbps-remove}
XBPS_QUERY=${XBPS_QUERY:-/usr/sbin/xbps-query}
XBPS_PKGDB=${XBPS_PKGDB:-/usr/sbin/xbps-pkgdb}
XBPS_RECONFIGURE=${XBPS_RECONFIGURE:-/usr/sbin/xbps-reconfigure}
XBPS_ALTERNATIVES=${XBPS_ALTERNATIVES:-/usr/sbin/xbps-alternatives}
XBPS_RINDEX=${XBPS_RINDEX:-/usr/sbin/xbps-rindex}
XBPS_CHECKVERS=${XBPS_CHECKVERS:-/usr/sbin/xbps-checkvers}
XBPS_UHELPER=${XBPS_UHELPER:-/usr/sbin/xbps-uhelper}
RUNUSER=${RUNUSER:-/usr/sbin/runuser}
GIT=${GIT:-/usr/sbin/git}
TIMEOUT=${TIMEOUT:-/usr/sbin/timeout}
LOCK_GRACE=${LOCK_GRACE:-5}
SOURCE_MIN_FREE=${SOURCE_MIN_FREE:-2147483648}

JOB_ID=${JOB_ID:-}
JOB_OWNER=${JOB_OWNER:-}
JOB_CMD=${JOB_CMD:-}
JOB_PARM=${JOB_PARM:-[]}
JOB_LOG=${JOB_LOG:-}
JOB_STARTED=${JOB_STARTED:-}
JOB_DONE=0

SOCAT_LINK_LIB=${SOCAT_LINK_LIB:-/usr/local/lib/kayra/socat-link.sh}
XBPS_LOCK_LIB=${XBPS_LOCK_LIB:-/usr/local/lib/kayra/kayra-xbps-lock.sh}
XBPS_UPDATES_LIB=${XBPS_UPDATES_LIB:-/usr/local/lib/kayra/kayra-xbps-updates.sh}
# shellcheck source=/dev/null
. "$SOCAT_LINK_LIB"
# shellcheck source=/dev/null
. "$XBPS_LOCK_LIB"
# shellcheck source=/dev/null
. "$XBPS_UPDATES_LIB"

log_svc() {  # log_svc <level> <message>
    logger -t kayra-package-services -p "user.$1" -- "$2" 2>/dev/null || true
}

json_value() {  # json_value <json> <jq-filter>
    jq -r "$2" <<<"$1" 2>/dev/null || true
}

pkg_valid() {  # pkg_valid <name>
    local name=${1:-}
    [[ $name =~ ^[A-Za-z0-9][A-Za-z0-9._+-]*$ ]] || return 1
    (( ${#name} <= 128 ))
}

parm_str() {  # parm_str <parm-json> <index>
    jq -r --argjson i "$2" \
        'if (type == "array") then (.[$i] | if type == "string" then . else "" end) else "" end' \
        <<<"$1" 2>/dev/null || true
}

parm_len() {  # parm_len <parm-json>
    jq -r 'if type == "array" then length else -1 end' <<<"$1" 2>/dev/null || echo -1
}

state_write() {  # state_write <state> <job> <cmd> <owner> <phase> <message> [plan] [error] [reboot]
    local state=$1 job=$2 cmd=$3 owner=$4 phase=$5 message=$6
    local plan=${7:-null} error=${8:-null} reboot=${9:-false}
    local tmp started updated

    started=${JOB_STARTED:-}
    updated=$(date -u +%FT%TZ)
    tmp=$(mktemp "$RUN_DIR/.state.XXXXXX") || return 1
    if ! jq -cn \
        --arg state "$state" --arg job "$job" --arg cmd "$cmd" \
        --arg owner "$owner" --arg phase "$phase" --arg message "$message" \
        --arg started "$started" --arg updated "$updated" \
        --argjson plan "$plan" --argjson error "$error" \
        --argjson reboot "$reboot" \
        '{v:1,state:$state,
          job:(if $job == "" then null else $job end),
          cmd:$cmd,owner:$owner,phase:$phase,message:$message,
          started:(if $started == "" then null else $started end),
          updated:$updated,plan:$plan,error:$error,reboot_required:$reboot,
          data:{}}' \
        >"$tmp" 2>/dev/null; then
        rm -f "$tmp"
        return 1
    fi
    chmod 0644 "$tmp" 2>/dev/null || true
    mv -f "$tmp" "$STATE_FILE" || return 1
}

emit_event() {  # emit_event <level> <event> <message> [data-json]
    local level=$1 event=$2 message=$3 data=${4:-'{}'} line

    line=$(sl_msg evt id="$JOB_ID" owner="$JOB_OWNER" cmd="$JOB_CMD" \
        parm="$JOB_PARM" level="$level" event="$event" msg="$message" \
        data="$data") || return 1

    # The event stream is written before the client socket; a disconnected
    # client must not abort the transaction.
    printf '%s\n' "$line" >>"$EVENTS_FILE" 2>/dev/null || true
    printf '%s\n' "$line" 2>/dev/null || true
    return 0
}

respond() {  # respond <ok> <code> <message> [data-json]
    local ok=$1 code=$2 message=$3 data=${4:-'{}'} line

    line=$(sl_msg res id="$JOB_ID" owner="$JOB_OWNER" cmd="$JOB_CMD" \
        parm="$JOB_PARM" ok="$ok" code="$code" msg="$message" \
        data="$data") || return 1
    printf '%s\n' "$line" 2>/dev/null || true
    return 0
}

state_phase() {  # state_phase <phase> <message> [data-json]
    local phase=$1 message=$2 data=${3:-'{}'} tmp updated

    [[ -r "$STATE_FILE" ]] || return 0
    updated=$(date -u +%FT%TZ)
    tmp=$(mktemp "$RUN_DIR/.state.XXXXXX") || return 1
    if ! jq --arg phase "$phase" --arg message "$message" \
        --arg updated "$updated" --arg job "$JOB_ID" --argjson data "$data" '
        if .state == "running" and ((.job // "") == $job) then
            .phase = $phase
            | .message = $message
            | .updated = $updated
            | .data = $data
        else
            .
        end
    ' "$STATE_FILE" >"$tmp" 2>/dev/null; then
        rm -f "$tmp"
        return 1
    fi
    chmod 0644 "$tmp" 2>/dev/null || true
    mv -f "$tmp" "$STATE_FILE" || return 1
    return 0
}

phase_event() {  # phase_event <phase> <message> [data-json]
    local phase=$1 message=$2 data=${3:-'{}'} event_data

    state_phase "$phase" "$message" "$data" 2>/dev/null || true
    event_data=$(jq -cn --arg phase "$phase" --arg message "$message" \
        --argjson extra "$data" '{phase:$phase,message:$message} + $extra' \
        2>/dev/null || true)
    [[ -n "$event_data" ]] || event_data='{}'
    emit_event "$SL_LVL_INFO" phase "$message" "$event_data"
}

pkg_data() {  # pkg_data <pkg>
    jq -cn --arg pkg "${1:-}" '{pkg:$pkg}' 2>/dev/null || printf '{}\n'
}

job_log_prune() {
    local days=${JOB_LOG_MAX_AGE_DAYS:-30}

    case "$days" in ''|*[!0-9]*) return 0 ;; esac
    [ "$days" -ge 1 ] || return 0
    [ -d "$JOB_LOG_DIR" ] || return 0

    # Jobs are serialized by flock, so no active job log is removed here.
    find "$JOB_LOG_DIR" -maxdepth 1 -type f -name '*.log' \
        -mtime +"$days" -delete 2>/dev/null || true
    return 0
}

job_log_init() {  # job_log_init <job-id>
    if (( EUID == 0 )); then
        install -d -m 0750 -o root -g kayra-admin "$JOB_LOG_DIR" || return 1
    else
        install -d -m 0750 "$JOB_LOG_DIR" || return 1
    fi
    job_log_prune
    JOB_LOG="$JOB_LOG_DIR/$1.log"
    : >"$JOB_LOG" || return 1
    chmod 0640 "$JOB_LOG" 2>/dev/null || true
    return 0
}

run_logged() {  # run_logged <command...>
    "$@" >>"$JOB_LOG" 2>&1
}

pkgname_from_pkgver() {  # pkgname_from_pkgver <pkgver>
    local pkgver=${1:-} name

    name=$("$XBPS_UHELPER" getpkgname "$pkgver" 2>/dev/null || true)
    if [[ -n "$name" ]]; then
        printf '%s\n' "$name"
        return 0
    fi
    pkgver=${pkgver%_*}
    printf '%s\n' "${pkgver%-*}"
}

plan_parse() {  # plan_parse <raw dry-run output>
    local raw=${1:-}

    printf '%s\n' "$raw" |
        awk 'NF == 6 {
            printf "%s\t%s\t%s\t%s\t%s\t%s\n", $1, $2, $3, $4, $5, $6
        }' |
        jq -R -s '
            split("\n")
            | map(select(length > 0) | split("\t")
                | {pkgver: .[0], action: .[1], arch: .[2],
                   repository: .[3],
                   install_size: (.[4] | tonumber),
                   download_size: (.[5] | tonumber)})
        '
}

plan_summary() {  # plan_summary <packages-json>
    jq -c '
        . as $p
        | {
            packages: $p,
            counts: {
                updates: ([$p[] | select(.action == "update")] | length),
                new: ([$p[] | select(.action == "install")] | length),
                removes: ([$p[] | select(.action == "remove")] | length),
                total: ($p | length)
            },
            sizes: {
                download: ([$p[].download_size] | add // 0),
                install: ([$p[].install_size] | add // 0)
            }
        }
    ' <<<"$1"
}

plan_fingerprint() {  # plan_fingerprint <packages-json>
    jq -r '
        [.[] | "\(.pkgver)|\(.action)"] | sort | join(";")
    ' <<<"$1" 2>/dev/null || true
}

dry_run_install() {  # dry_run_install <pkg|empty> <update:0|1>
    local pkg=${1:-} update=${2:-0} out
    local -a args=(-n)

    (( update )) && args+=(-u)
    [[ -n "$pkg" ]] && args+=("$pkg")
    out=$("$XBPS_INSTALL" "${args[@]}" 2>/dev/null || true)
    plan_parse "$out"
}

dry_run_remove() {  # dry_run_remove <pkg>
    local out
    out=$("$XBPS_REMOVE" -n "$1" 2>/dev/null || true)
    plan_parse "$out"
}

is_installed() {
    "$XBPS_QUERY" -S "$1" >/dev/null 2>&1
}

in_repo() {
    "$XBPS_QUERY" -R "$1" >/dev/null 2>&1
}

source_template_exists() {
    [[ -e "$PACKAGES_DIR/srcpkgs/$1/template" ]]
}

source_ready() {
    [[ -x "$PACKAGES_DIR/xbps-src" && -f "$XBPS_MASTERDIR/.xbps_chroot_init" ]]
}

source_tree_ready() {
    local first

    [[ -x "$PACKAGES_DIR/xbps-src" && -d "$PACKAGES_DIR/srcpkgs" ]] || return 1
    first=$(find "$PACKAGES_DIR/srcpkgs" -maxdepth 1 -mindepth 1 -print -quit 2>/dev/null)
    [[ -n "$first" ]]
}

held_pkgs() {
    # xbps-query -H prints one pkgver per line (no state or description field).
    "$XBPS_QUERY" -H 2>/dev/null |
        awk '{ print $1 }' |
        while IFS= read -r pkgver; do
            [[ -n "$pkgver" ]] || continue
            pkgname_from_pkgver "$pkgver"
        done
}

source_updates() {  # source_updates -> package names
    local checkvers

    source_ready || return 0
    checkvers=$(runuser -u "$BUILDER_USER" -- env HOME="$BUILD_HOME" \
        "$XBPS_CHECKVERS" -f '%n' -I -D "$PACKAGES_DIR" 2>/dev/null |
        sort -u || true)
    [[ -n "$checkvers" ]] || return 0

    comm -12 \
        <(local_source_pkgs | sort -u) \
        <(printf '%s\n' "$checkvers") |
        while IFS= read -r name; do
            [[ -n "$name" ]] || continue
            if grep -qxF "$name" <<<"$(held_pkgs)"; then
                continue
            fi
            printf '%s\n' "$name"
        done
}

pkg_options() {  # pkg_options <pkg>
    local pkg=$1 opts

    [[ -r "$OPTIONS_FILE" ]] || return 0
    opts=$(awk -F= -v p="$pkg" '$1 == p { print $2; exit }' "$OPTIONS_FILE")
    [[ $opts =~ ^[A-Za-z0-9_+,~.-]*$ ]] || return 0
    printf '%s\n' "$opts"
}

free_bytes() {
    df -Pk "$1" 2>/dev/null | awk 'NR == 2 { print $4 * 1024 }'
}

disk_check() {  # disk_check <download-bytes> <install-bytes> [source:0|1]
    local download=${1:-0} install=${2:-0} source=${3:-0}
    local root_free cache_free required

    root_free=$(free_bytes /)
    cache_free=$(free_bytes "$CACHE_DIR")
    required=$((download + install))

    jq -cn \
        --argjson download "$download" --argjson install "$install" \
        --argjson root_free "$root_free" --argjson cache_free "$cache_free" \
        --argjson source "$source" --argjson source_min "$SOURCE_MIN_FREE" \
        '{download:$download,install:$install,root_free:$root_free,
          cache_free:$cache_free,source_build:($source == 1),
          low:(($root_free < $install) or ($cache_free < $download) or
               (($source == 1) and ($root_free < $source_min)))}'
}

ensure_source() {  # ensure_source -> 0/1
    if ! source_tree_ready; then
        source_init || return 1
    fi
    if ! [[ -f "$XBPS_MASTERDIR/.xbps_chroot_init" ]]; then
        phase_event bootstrap "Preparing the package build environment"
        if ! runuser -u "$BUILDER_USER" -- env HOME="$BUILD_HOME" \
            bash -c 'cd "$1" && exec ./xbps-src -H "$2" -m "$3" binary-bootstrap' _ \
            "$PACKAGES_DIR" "$XBPS_HOSTDIR" "$XBPS_MASTERDIR" >>"$JOB_LOG" 2>&1; then
            log_svc err "binary-bootstrap failed"
            return 1
        fi
    fi
    return 0
}

source_init() {  # source_init -> 0/1
    if ! source_tree_ready; then
        phase_event source_download "Downloading package source data"

        # A failed or interrupted clone can leave a partial directory with
        # xbps-src missing. This tree is a service-managed cache, so clear it
        # before cloning again.
        if [[ -d "$PACKAGES_DIR" ]]; then
            find "$PACKAGES_DIR" -mindepth 1 -maxdepth 1 \
                -exec rm -rf -- {} + 2>/dev/null || true
        fi
        install -d -m 0750 -o "$BUILDER_USER" -g "$BUILDER_USER" \
            "$PACKAGES_DIR" || return 1

        if ! runuser -u "$BUILDER_USER" -- env HOME="$BUILD_HOME" \
            "$GIT" clone https://github.com/void-linux/void-packages.git \
            "$PACKAGES_DIR" >>"$JOB_LOG" 2>&1; then
            log_svc err "void-packages clone failed"
            return 1
        fi
    fi

    if ! grep -qxF 'XBPS_ALLOW_RESTRICTED=yes' "$PACKAGES_DIR/etc/conf" 2>/dev/null; then
        printf '%s\n' 'XBPS_ALLOW_RESTRICTED=yes' >>"$PACKAGES_DIR/etc/conf" ||
            return 1
    fi
    chown root:"$BUILDER_USER" "$PACKAGES_DIR/etc/conf" 2>/dev/null || true
    chmod 0644 "$PACKAGES_DIR/etc/conf" 2>/dev/null || true
    runuser -u "$BUILDER_USER" -- env HOME="$BUILD_HOME" \
        "$GIT" config --global --add safe.directory "$PACKAGES_DIR" \
        >/dev/null 2>&1 || true
    chown -R "$BUILDER_USER:$BUILDER_USER" "$PACKAGES_DIR" 2>/dev/null || true

    ensure_source || return 1
    catalog_write || true
    return 0
}

source_refresh() {  # source_refresh [full:0|1]
    local full=${1:-0} branch head

    source_tree_ready || return 1

    phase_event source_refresh "Refreshing package source data"
    if ! runuser -u "$BUILDER_USER" -- env HOME="$BUILD_HOME" \
        "$GIT" -C "$PACKAGES_DIR" fetch --prune origin >>"$JOB_LOG" 2>&1; then
        log_svc warn "git fetch failed"
        return 1
    fi

    head=$(runuser -u "$BUILDER_USER" -- env HOME="$BUILD_HOME" \
        "$GIT" -C "$PACKAGES_DIR" symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null || true)
    branch=${head#refs/remotes/origin/}
    branch=${branch#origin/}
    [[ -n "$branch" ]] || branch=master

    if ! runuser -u "$BUILDER_USER" -- env HOME="$BUILD_HOME" \
        "$GIT" -C "$PACKAGES_DIR" reset --hard "origin/$branch" >>"$JOB_LOG" 2>&1; then
        log_svc warn "git reset failed"
        return 1
    fi

    if (( full )); then
        phase_event bootstrap_update "Updating the package build environment"
        runuser -u "$BUILDER_USER" -- env HOME="$BUILD_HOME" \
            bash -c 'cd "$1" && exec ./xbps-src -H "$2" -m "$3" bootstrap-update' _ \
            "$PACKAGES_DIR" "$XBPS_HOSTDIR" "$XBPS_MASTERDIR" >>"$JOB_LOG" 2>&1 || true
    fi

    catalog_write || true
    return 0
}

catalog_write() {
    local tmp

    if (( EUID == 0 )); then
        install -d -m 0755 -o root -g root "$CACHE_DIR" || return 1
    else
        install -d -m 0755 "$CACHE_DIR" || return 1
    fi
    tmp=$(mktemp "$CACHE_DIR/.catalog.XXXXXX") || return 1

    if [[ -d "$PACKAGES_DIR/srcpkgs" ]]; then
        # Feed the names through stdin: a 20k-entry shell argument can hit
        # argument-size limits on some systems.
        if ! find "$PACKAGES_DIR/srcpkgs" -maxdepth 1 -mindepth 1 \
            \( -type d -o -type l \) -printf '%f\n' 2>/dev/null |
            sort -u |
            jq -R -s --arg updated "$(date -u +%FT%TZ)" \
                '{v:1,updated:$updated,source_ready:true,
                  packages:(split("\n") | map(select(length > 0)) | map({name:.}))}' \
                >"$tmp" 2>/dev/null; then
            log_svc err "catalog_write: cannot write source catalog"
            rm -f "$tmp"
            return 1
        fi
    else
        if ! jq -cn --arg updated "$(date -u +%FT%TZ)" \
            '{v:1,updated:$updated,source_ready:false,packages:[]}' \
            >"$tmp" 2>/dev/null; then
            log_svc err "catalog_write: cannot write empty source catalog"
            rm -f "$tmp"
            return 1
        fi
    fi
    chmod 0644 "$tmp" 2>/dev/null || true
    mv -f "$tmp" "$CATALOG_FILE" || {
        log_svc err "catalog_write: cannot replace $CATALOG_FILE"
        rm -f "$tmp"
        return 1
    }
}

cache_write() {  # cache_write <repo-json> <source-json> <held-json> <stale-bool>
    local repo=${1:-[]} source=${2:-[]} held=${3:-[]} stale=${4:-false}
    local tmp updated counts sizes

    if (( EUID == 0 )); then
        install -d -m 0755 -o root -g root "$CACHE_DIR" || return 1
    else
        install -d -m 0755 "$CACHE_DIR" || return 1
    fi
    updated=$(date -u +%FT%TZ)
    tmp=$(mktemp "$CACHE_DIR/.updates.XXXXXX") || return 1
    if ! jq -cn \
        --arg updated "$updated" --argjson stale "$stale" \
        --argjson repo "$repo" --argjson source "$source" --argjson held "$held" \
        '{v:1,updated:$updated,stale:$stale,error:null,
          counts:{
            updates:([$repo[] | select(.action == "update")] | length),
            new:([$repo[] | select(.action == "install")] | length),
            source:($source | length),
            held:($held | length)
          },
          sizes:{
            download:([$repo[].download_size] | add // 0),
            install:([$repo[].install_size] | add // 0)
          },
          repo:$repo,source:$source,held:$held,downloaded_at:null}' \
        >"$tmp" 2>/dev/null; then
        rm -f "$tmp"
        return 1
    fi
    chmod 0644 "$tmp" 2>/dev/null || true
    mv -f "$tmp" "$UPDATES_FILE" || return 1
}

repo_catalog_write() {  # write the full repository package-name list
    local tmp

    if (( EUID == 0 )); then
        install -d -m 0755 -o root -g root "$CACHE_DIR" || return 1
    else
        install -d -m 0755 "$CACHE_DIR" || return 1
    fi
    tmp=$(mktemp "$CACHE_DIR/.repo-catalog.XXXXXX") || return 1
    if ! "$XBPS_QUERY" -R -s '' 2>/dev/null |
        awk '$1 ~ /^\[/ { print $2 }' |
        sed -e 's/_[^_]*$//' -e 's/-[^-]*$//' |
        sort -u >"$tmp"; then
        rm -f "$tmp"
        return 1
    fi
    chmod 0644 "$tmp" 2>/dev/null || true
    mv -f "$tmp" "$REPO_CATALOG_FILE" || return 1
    return 0
}

cache_refresh() {  # cache_refresh [sync:1|0] -> 0/1
    local sync=${1:-1} repo_raw source_raw held_raw stale=false

    phase_event refresh "Refreshing package metadata"
    if (( sync )); then
        if ! "$XBPS_INSTALL" -S >>"$JOB_LOG" 2>&1; then
            log_svc warn "repository sync failed"
            stale=true
        fi
    fi

    repo_raw=$("$XBPS_INSTALL" -un 2>/dev/null || true)
    source_raw=$(source_updates | sort -u)
    held_raw=$(held_pkgs | sort -u)

    local repo_json source_json held_json
    repo_json=$(plan_parse "$repo_raw")
    source_json=$(printf '%s\n' "$source_raw" |
        jq -R -s 'split("\n") | map(select(length > 0))')
    held_json=$(printf '%s\n' "$held_raw" |
        jq -R -s 'split("\n") | map(select(length > 0))')

    cache_write "$repo_json" "$source_json" "$held_json" "$stale" || return 1
    repo_catalog_write || return 1
    if [[ -d "$PACKAGES_DIR/srcpkgs" ]]; then
        catalog_write || true
    fi
    if [[ "$stale" == true ]]; then
        return 2
    fi
    return 0
}

stage_repo() {
    local d files

    rm -rf "$STAGING_REPO" || return 1
    install -d -m 0755 -o root -g root "$STAGING_REPO" || return 1
    [[ -d "$LOCAL_REPO" ]] || return 1
    cp -a "$LOCAL_REPO"/. "$STAGING_REPO"/ || return 1
    chown -R root:root "$STAGING_REPO" || return 1

    for d in "$STAGING_REPO" "$STAGING_REPO/nonfree" \
             "$STAGING_REPO/debug" "$STAGING_REPO/multilib"; do
        [[ -d "$d" ]] || continue
        mapfile -d '' files < <(find "$d" -maxdepth 1 -type f -name '*.xbps' -print0)
        (( ${#files[@]} > 0 )) || continue
        "$XBPS_RINDEX" -a "${files[@]}" >>"$JOB_LOG" 2>&1 || return 1
    done
    return 0
}

local_repo_args() {
    local d
    for d in "$STAGING_REPO" "$STAGING_REPO/nonfree" \
             "$STAGING_REPO/debug" "$STAGING_REPO/multilib"; do
        [[ -d "$d" ]] || continue
        compgen -G "$d/*-repodata" >/dev/null || continue
        printf '%s\n' "$d"
    done
}

local_pkgver() {  # local_pkgver <pkg>
    local pkg=$1 d pkgver

    for d in $(local_repo_args); do
        pkgver=$("$XBPS_QUERY" --repository="$d" -R --property=pkgver "$pkg" 2>/dev/null || true)
        if [[ -n "$pkgver" ]]; then
            printf '%s\n' "$pkgver"
            return 0
        fi
    done
    return 1
}

install_local() {  # install_local <pkg> <force:0|1>
    local pkg=$1 force=${2:-0} pkgver
    local -a repo_args=()

    mapfile -t repo_args < <(local_repo_args)
    (( ${#repo_args[@]} > 0 )) || {
        log_svc err "No staged local repository for $pkg"
        return 1
    }

    pkgver=$(local_pkgver "$pkg") || {
        log_svc err "Package not found in staged repository: $pkg"
        return 1
    }

    phase_event installing "Installing $pkg" "$(pkg_data "$pkg")"
    local -a install_args=(-Sy)
    (( force )) && install_args+=(-f)
    for d in "${repo_args[@]}"; do
        install_args+=(-R "$d")
    done
    install_args+=("$pkgver")

    run_logged "$XBPS_INSTALL" "${install_args[@]}" || return 1
    "$XBPS_PKGDB" -m repolock "$pkg" >>"$JOB_LOG" 2>&1 || true
    return 0
}

build_source() {  # build_source <pkg> <force-install:0|1>
    local pkg=$1 force=${2:-0} opts disk

    source_template_exists "$pkg" || {
        log_svc warn "No source template for $pkg"
        return 1
    }
    disk=$(disk_check 0 0 1)
    if jq -e '.low == true' <<<"$disk" >/dev/null 2>&1; then
        log_svc err "Not enough free space for a source build"
        return 1
    fi
    ensure_source || return 1
    source_refresh 0 || return 1

    opts=$(pkg_options "$pkg")
    phase_event building "Building $pkg from source" "$(pkg_data "$pkg")"
    local -a build_args=(-H "$XBPS_HOSTDIR" -m "$XBPS_MASTERDIR" -r kayra)
    build_args+=(-j "$(nproc 2>/dev/null || echo 1)")
    [[ -n "$opts" ]] && build_args+=(-o "$opts")
    build_args+=(pkg "$pkg")

    if ! runuser -u "$BUILDER_USER" -- env HOME="$BUILD_HOME" \
        "$PACKAGES_DIR/xbps-src" "${build_args[@]}" >>"$JOB_LOG" 2>&1; then
        log_svc err "xbps-src pkg failed: $pkg"
        return 1
    fi

    [[ -d "$LOCAL_REPO" ]] || {
        log_svc err "Local repository missing after build: $LOCAL_REPO"
        return 1
    }
    stage_repo || return 1
    install_local "$pkg" "$force" || return 1
    return 0
}

reconfigure_pkg() {  # reconfigure_pkg <pkg|all> <force>
    local pkg=$1 force=${2:-0} limit=900
    local -a args=()

    [[ "$pkg" == "all" ]] || pkg_valid "$pkg" || return 2
    [[ "$pkg" == "glibc-locales" ]] && limit=300
    (( force )) && args+=(-f)
    if [[ "$pkg" == "all" ]]; then
        args+=(-a)
    else
        args+=("$pkg")
    fi
    if [[ "$pkg" == "all" ]]; then
        phase_event configuring "Reconfiguring $pkg"
    else
        phase_event configuring "Reconfiguring $pkg" "$(pkg_data "$pkg")"
    fi
    run_logged "$TIMEOUT" "$limit" "$XBPS_RECONFIGURE" "${args[@]}"
}

reboot_required_from_plan() {  # reboot_required_from_plan <packages-json>
    jq -e '
        [.[] | select(.action == "update" or .action == "install")
         | select(.pkgver | test("^(linux|glibc|nvidia|virtualbox-ose-guest-dkms|mesa)"))]
        | length > 0
    ' <<<"$1" >/dev/null 2>&1
}

service_recover_state() {
    local bad state

    if (( EUID == 0 )); then
        install -d -m 0755 -o root -g root "$RUN_DIR" || return 1
    else
        install -d -m 0755 "$RUN_DIR" || return 1
    fi
    job_log_prune
    bad=$("$XBPS_QUERY" -l 2>/dev/null |
        awk '$1 == "uu" || $1 == "hr" { print $2 }' | head -n1)

    state=idle
    [[ -n "$bad" ]] && state=degraded
    state_write "$state" "" "" "" "idle" \
        "$( [[ -n "$bad" ]] && printf 'Interrupted transaction: %s' "$bad" || true )" \
        null null false || return 1
    return 0
}
