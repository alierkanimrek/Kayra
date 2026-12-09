#!/usr/bin/env bash
#
# kayra-clipboard-watch.sh - Keep the cliphist watchers running for the session.
#
# wl-paste feeds text and image selections to "cliphist store". When a
# watcher exits (for example after a transient compositor error), it is
# started again. The single-instance guard prevents duplicate watchers after
# a session restart or a manual start.
#
# cliphist itself skips CLIPBOARD_STATE=sensitive, so applications that use
# wl-copy --sensitive are not stored.
#
# Usage: kayra-clipboard-watch.sh   (started by the Sway config)
#
# Used commands: wl-paste, cliphist, sleep
# Used libraries: klog.sh, single-instance.sh

set -uo pipefail
export LC_ALL=C.UTF-8

# New cliphist database files are created private.
umask 077

source /usr/local/lib/kayra/klog.sh
source /usr/local/lib/kayra/single-instance.sh
single_instance kayra-clipboard-watch

watch_text() {
    while :; do
        wl-paste --type text --watch cliphist store
        log WARN "Text clipboard watcher exited; restarting" >&2
        sleep 2
    done
}

watch_image() {
    while :; do
        wl-paste --type image --watch cliphist store
        log WARN "Image clipboard watcher exited; restarting" >&2
        sleep 2
    done
}

watch_text &
watch_image &
wait
