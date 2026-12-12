#!/usr/bin/env bash
#
# kayra-action-query.sh - Send a value to the Kayra action manager.
#
# The caller pipes a value on stdin and forgets it. The manager evaluates the
# action database, runs automatic actions and adds manual matches to the live
# action list. This command never waits for an action result.
#
# Usage:
#   printf '%s' "$value" | kayra-action-query.sh [--source NAME]
#
# Other applications should use --source with a short, stable name such as
# "clipboard", "filemanager" or "editor". The source is shown in the action
# list; it is not used for authorization.
#
# Used commands: jq, socat, timeout, sha256sum
# Used libraries: action-lib.sh

set -uo pipefail
export LC_ALL=C.UTF-8

KAYRA_LIB_DIR=${KAYRA_LIB_DIR:-/usr/local/lib/kayra}
# shellcheck source=/dev/null
. "$KAYRA_LIB_DIR/action-lib.sh"
export KAYRA_LIB_DIR ACTION_STATE_DIR ACTION_DB ACTION_SYSTEM_SETTINGS ACTION_USER_DB ACTION_OVERRIDES ACTION_USER_SETTINGS ACTION_SOCKET ACTION_SCRIPT_DIR ACTION_USER_SCRIPT_DIR

source_name=unknown
while (($#)); do
    case "$1" in
        --source)
            source_name=${2:-unknown}
            shift 2 || break
            ;;
        *)
            shift
            ;;
    esac
done
[[ $source_name =~ ^[A-Za-z0-9._-]{1,32}$ ]] || source_name=unknown

# wl-paste marks sensitive selections in --watch mode. Never forward those.
if [ "${CLIPBOARD_STATE:-}" = "sensitive" ]; then
    cat >/dev/null 2>&1 || true
    exit 0
fi

action_read_value || exit 0
[ -n "${ACTION_VALUE:-}" ] || exit 0

if [ "$source_name" = "clipboard" ] &&
   action_clipboard_is_suppressed "$ACTION_VALUE"; then
    exit 0
fi

request=$(jq -cn --arg source "$source_name" --arg value "$ACTION_VALUE" \
    '{v:1,source:$source,value:$value}') || exit 0

printf '%s\n' "$request" |
    timeout 1 socat - UNIX-CONNECT:"$ACTION_SOCKET" >/dev/null 2>&1 || true

exit 0
