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
# The same text selection is also sent to the action manager through
# kayra-action-query.sh. The clipboard watcher does not know the action
# database or settings; it only forwards the value and forgets it.
#
# Usage: kayra-clipboard-watch.sh   (started by the Sway config)
#
# Used commands: wl-paste, cliphist, kayra-action-query.sh, sleep, id
# Used libraries: klog.sh, single-instance.sh

set -uo pipefail
export LC_ALL=C.UTF-8

# New cliphist database files are created private.
umask 077

source /usr/lib/kayra/klog.sh
source /usr/lib/kayra/single-instance.sh
single_instance kayra-clipboard-watch

cleanup() {
    trap - EXIT
    _si_cleanup
    exit 0
}
trap cleanup TERM INT HUP

wayland_available() {
    local display=${WAYLAND_DISPLAY:-}

    [ -n "$display" ] || return 1
    [ -S "${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/$display" ]
}

watch_text() {
    while :; do
        wl-paste --type text --watch cliphist store
        wayland_available || exit 0
        log WARN "Text clipboard watcher exited; restarting" >&2
        sleep 2
    done
}

watch_image() {
    while :; do
        wl-paste --type image --watch cliphist store
        wayland_available || exit 0
        log WARN "Image clipboard watcher exited; restarting" >&2
        sleep 2
    done
}

# Forward text selections to the action manager. The query is fire-and-forget;
# the manager evaluates the actions and updates the live list independently.
watch_actions() {
    while :; do
        wl-paste --type text --watch /usr/bin/kayra-action-query.sh --source clipboard
        wayland_available || exit 0
        log WARN "Action query watcher exited; restarting" >&2
        sleep 2
    done
}

watch_text &
watch_image &
watch_actions &
wait
