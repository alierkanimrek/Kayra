#!/usr/bin/env bash
#
# lkddb.sh - LKDDb download, cache and lookup for Kayra Hardware Inspector
#            (source it; do not execute it).
#
# LKDDb is the Linux Kernel Driver Database, generated automatically from
# kernel sources. It maps bus/device IDs to kernel config options, driver
# source files and module names. It is not an API: the per-kernel .list files
# are plain text and can be used offline after they are downloaded.
#
# Source:
#   https://github.com/linuxhw/Drivers/tree/master/kernel/lkddb-<series>.list
#
# No list is shipped with Kayra. The first lookup for a kernel series downloads
# it into the user cache and the user repeats the lookup afterwards.
#
# API
#   lkddb_series                 Print the running kernel series (6.18).
#   lkddb_cache_file <series>    Print the cached .list.xz path.
#   lkddb_have <series>          Return 0 when the series is cached.
#   lkddb_download <series>      Download and cache one series.
#   lkddb_download_async <series>
#                                Download in a detached background process.
#   lkddb_lookup <bus> <vid> <pid>
#                                Print exact-ID module names (canonical kernel
#                                names with underscores), one per line.
#   lkddb_lookup_series <series> <bus> <vid> <pid>
#                                Same lookup in a specific cached series.
#   lkddb_module_config <module>
#                                Print the CONFIG_* symbol of the module;
#                                accepts '-' or '_' in the module name.
#   lkddb_latest_series          Print the newest available series.
#
# Used commands: curl, xz, xzcat, awk, jq, uname, mkdir, mktemp, mv, rm,
#                stat, date, setsid, grep
#

LKDDB_CACHE_DIR=${LKDDB_CACHE_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/kayra/lkddb}
LKDDB_RAW_BASE=${LKDDB_RAW_BASE:-https://raw.githubusercontent.com/linuxhw/Drivers/master/kernel}
LKDDB_API_URL=${LKDDB_API_URL:-https://api.github.com/repos/linuxhw/Drivers/contents/kernel}
LKDDB_USER_AGENT=${LKDDB_USER_AGENT:-Kayra-OS/1.0}

lkddb_series() {
    uname -r | sed -E 's/^([0-9]+\.[0-9]+).*/\1/'
}

lkddb_cache_file() {
    printf '%s/lkddb-%s.list.xz\n' "$LKDDB_CACHE_DIR" "$1"
}

lkddb_have() {
    local file

    file=$(lkddb_cache_file "$1")
    [ -s "$file" ] && xz -t "$file" >/dev/null 2>&1
}

# lkddb_download <series>
# Returns 0 on success, 1 on network/download/format error.
lkddb_download() {
    local series=$1 url tmp file

    [[ "$series" =~ ^[0-9]+\.[0-9]+$ ]] || return 1
    mkdir -p "$LKDDB_CACHE_DIR" 2>/dev/null || return 1

    file=$(lkddb_cache_file "$series")
    lkddb_have "$series" && return 0

    url="$LKDDB_RAW_BASE/lkddb-$series.list"
    tmp=$(mktemp "$LKDDB_CACHE_DIR/.lkddb.XXXXXX") || return 1

    if ! curl -fsSL --connect-timeout 5 --max-time 120 \
        -A "$LKDDB_USER_AGENT" "$url" -o "$tmp"; then
        rm -f "$tmp"
        return 1
    fi

    # A valid list always contains module lines; reject HTML error pages and
    # truncated downloads before caching them.
    if ! grep -q '^module ' "$tmp"; then
        rm -f "$tmp"
        return 1
    fi

    if ! xz -z -c "$tmp" > "$tmp.xz" 2>/dev/null; then
        rm -f "$tmp" "$tmp.xz"
        return 1
    fi
    chmod 0644 "$tmp.xz" 2>/dev/null || true
    mv -f "$tmp.xz" "$file" || { rm -f "$tmp" "$tmp.xz"; return 1; }
    rm -f "$tmp"
}

# Download in a detached process so the fuzzel UI can close immediately.
lkddb_download_async() {
    local series=$1

    lkddb_have "$series" && return 0
    if command -v setsid >/dev/null 2>&1; then
        setsid bash -c '
            . /usr/lib/kayra/lkddb.sh
            lkddb_download "$1"
        ' _ "$series" >/dev/null 2>&1 &
    else
        ( lkddb_download "$series" >/dev/null 2>&1 ) &
    fi
}

# lkddb_lookup_series <series> <bus> <vendor-id> <product-id>
# Exact ID match only. Generic wildcard entries (for example class drivers)
# are deliberately ignored here: they are not a device-specific driver.
lkddb_lookup_series() {
    local series=$1 bus=$2 vid=$3 pid=$4 file

    file=$(lkddb_cache_file "$series")
    lkddb_have "$series" || return 1

    # Two passes: build the config -> module map first, then match the device.
    # Module lines are usually before the device lines, but the format does not
    # guarantee that ordering.
    awk -v bus="$bus" -v vid="$vid" -v pid="$pid" '
        FNR == NR {
            if ($1 == "module") {
                # module <name> "<description>" : CONFIG_X : path
                # The description contains spaces, so parse after the closing
                # quote instead of using a fixed field number.
                if (match($0, /" : /)) {
                    rest = substr($0, RSTART + RLENGTH)
                    split(rest, parts, /[[:space:]]+/)
                    mod[parts[1]] = $2
                    gsub(/-/, "_", mod[parts[1]])
                }
            }
            next
        }
        $1 == bus {
            if (tolower($2) != tolower(vid) || tolower($3) != tolower(pid))
                next
            start = 0
            for (i = 4; i <= NF; i++) {
                if ($i == ":") { start = i + 1; break }
            }
            if (start == 0) next
            for (i = start; i <= NF && $i != ":"; i++) {
                if ($i in mod) print mod[$i]
            }
        }
    ' <(xzcat "$file") <(xzcat "$file") | sort -u
}

# lkddb_lookup <bus> <vendor-id> <product-id>
lkddb_lookup() {
    lkddb_lookup_series "$(lkddb_series)" "$1" "$2" "$3"
}

# lkddb_module_config <module>
lkddb_module_config() {
    local module=${1//-/_} series file

    series=$(lkddb_series)
    file=$(lkddb_cache_file "$series")
    lkddb_have "$series" || return 1

    xzcat "$file" |
        awk -v module="$module" '
            $1 == "module" {
                name = $2
                gsub(/-/, "_", name)
                if (name != module) next
                if (match($0, /" : /)) {
                    rest = substr($0, RSTART + RLENGTH)
                    split(rest, parts, /[[:space:]]+/)
                    print parts[1]
                    exit
                }
            }
        '
}

# Newest series available in linuxhw/Drivers. Cached for one day to avoid
# hammering the GitHub API when several unknown devices are inspected.
lkddb_latest_series() {
    local cache tmp now mtime

    mkdir -p "$LKDDB_CACHE_DIR" 2>/dev/null || return 1
    cache="$LKDDB_CACHE_DIR/latest-series"
    now=$(date +%s)

    if [ -s "$cache" ]; then
        mtime=$(stat -c %Y "$cache" 2>/dev/null || echo 0)
        if (( now - mtime < 86400 )); then
            cat "$cache"
            return 0
        fi
    fi

    tmp=$(mktemp "$LKDDB_CACHE_DIR/.latest.XXXXXX") || return 1
    if ! curl -fsSL --connect-timeout 5 --max-time 20 \
        -A "$LKDDB_USER_AGENT" "$LKDDB_API_URL" |
        jq -r '.[].name' 2>/dev/null |
        sed -n 's/^lkddb-\([0-9][0-9]*\.[0-9][0-9]*\)\.list$/\1/p' |
        sort -V | tail -n1 > "$tmp"; then
        rm -f "$tmp"
        return 1
    fi

    if [ ! -s "$tmp" ]; then
        rm -f "$tmp"
        return 1
    fi

    chmod 0644 "$tmp" 2>/dev/null || true
    mv -f "$tmp" "$cache" || { rm -f "$tmp"; return 1; }
    cat "$cache"
}
