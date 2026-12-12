#!/usr/bin/env bash
#
# kayra-action-request.sh - Handle one action-manager request.
#
# Reads one NDJSON request from stdin, validates it, evaluates the action
# database and:
#   * runs matching automatic actions in the background,
#   * adds matching manual actions to the live action list.
#
# The client has already disconnected; this handler never writes a response to
# the socket. All logs go to stderr and to the Kayra log file.
#
# Used commands: jq, timeout, date, sha256sum, bash, head, cat
# Used libraries: action-lib.sh, klog.sh

set -uo pipefail
export LC_ALL=C.UTF-8
umask 077
PATH=/usr/local/bin:/usr/bin:/bin

KAYRA_LIB_DIR=${KAYRA_LIB_DIR:-/usr/local/lib/kayra}
# shellcheck source=/dev/null
. "$KAYRA_LIB_DIR/action-lib.sh"
# shellcheck source=/dev/null
. "$KAYRA_LIB_DIR/klog.sh"

export KAYRA_LIB_DIR ACTION_DB ACTION_SYSTEM_SETTINGS ACTION_USER_DB ACTION_OVERRIDES ACTION_USER_SETTINGS ACTION_STATE_DIR ACTION_SOCKET ACTION_SCRIPT_DIR ACTION_USER_SCRIPT_DIR

# The socket is not a response channel. Keep stdout out of it.
exec 1>&2

action_state_init || {
    log ERROR "Cannot create the action state directory: $ACTION_STATE_DIR" >&2
    exit 1
}

request=$(timeout 5 head -c 524289)
timeout 1 cat >/dev/null 2>&1 || true
[ -n "$request" ] || exit 0
[ "${#request}" -le 524288 ] || exit 0

jq -e 'type == "object" and .v == 1 and (.value | type == "string")' \
    >/dev/null 2>&1 <<<"$request" || exit 0

source_name=$(jq -r '.source // "unknown"' <<<"$request") || exit 0
value=$(jq -r '.value // empty' <<<"$request") || exit 0

[[ $source_name =~ ^[A-Za-z0-9._-]{1,32}$ ]] || source_name=unknown
[ -n "$value" ] || exit 0
[ "${#value}" -le "$ACTION_MAX_BYTES" ] || exit 0

watch_on=$(action_setting_bool actions_watch_enabled true)
[ "$watch_on" = "true" ] || exit 0

auto_on=$(action_setting_bool actions_auto_enabled false)
manual_on=$(action_setting_bool actions_manual_enabled true)
if [ "$auto_on" != "true" ] && [ "$manual_on" != "true" ]; then
    exit 0
fi

timeout_sec=$(action_setting_value actions_timeout_seconds 300)
[[ $timeout_sec =~ ^[0-9]+$ ]] || timeout_sec=300
expires=0
if [ "$timeout_sec" -gt 0 ]; then
    expires=$(( $(date +%s) + timeout_sec ))
fi

[ -r "$ACTION_DB" ] || {
    log ERROR "Action database is not readable: $ACTION_DB" >&2
    exit 1
}
jq -e 'type == "object" and (.actions | type == "array")' \
    "$ACTION_DB" >/dev/null 2>&1 || {
    log ERROR "Action database is invalid: $ACTION_DB" >&2
    exit 1
}

req_id="$(date +%s%N)-$$-${RANDOM}"
created=$(date +%s%3N)
value_hash=$(printf '%s' "$value" | sha256sum | cut -d' ' -f1) || exit 0
order=0
declare -a new_entries=()

while IFS= read -r action_json; do
    [ -n "$action_json" ] || continue

    script=$(jq -r '.script // empty' <<<"$action_json" 2>/dev/null) || continue
    scope=$(jq -r '.scope // "system"' <<<"$action_json" 2>/dev/null) || scope=system
    path=$(action_script_path "$script" "$scope") || {
        log WARN "Action script is missing: $script ($scope)" >&2
        continue
    }

    action_id=$(jq -r '.id // empty' <<<"$action_json" 2>/dev/null) || action_id=""
    [ -n "$action_id" ] || action_id=${script%.sh}

    if jq -e 'has("sources")' >/dev/null 2>&1 <<<"$action_json"; then
        jq -e --arg s "$source_name" \
            '.sources | type == "array" and (index($s) != null)' \
            >/dev/null 2>&1 <<<"$action_json" || continue
    fi

    has_auto=$(jq -r '(.modes // ["auto"]) | index("auto") != null' <<<"$action_json") || has_auto=false
    has_manual=$(jq -r '(.modes // ["auto"]) | index("manual") != null' <<<"$action_json") || has_manual=false
    confirm=$(jq -r '.confirm // false' <<<"$action_json" 2>/dev/null) || confirm=false

    printf '%s' "$value" | timeout 2 bash "$path" diagnose >/dev/null 2>&1
    rc=$?
    if [ "$rc" -ne 0 ]; then
        if [ "$rc" -gt 1 ]; then
            log WARN "Action diagnose failed: $action_id (status $rc)" >&2
        fi
        continue
    fi

    label=$(printf '%s' "$value" | timeout 2 bash "$path" describe 2>/dev/null) || label=""
    label=${label%%$'\n'*}
    label=$(printf '%s' "$label" | tr -d '\r' | tr '\n' ' ' | sed 's/[[:cntrl:]]/ /g')
    [ -n "$label" ] || label=$action_id
    label=${label:0:120}

    icon=$(jq -r '.icon // "F040A"' <<<"$action_json" 2>/dev/null) || icon=F040A
    [[ $icon =~ ^[0-9A-Fa-f]{4,6}$ ]] || icon=F040A

    if [ "$auto_on" = "true" ] && [ "$has_auto" = "true" ]; then
        if [ "$confirm" = "true" ]; then
            (
                . "$KAYRA_LIB_DIR/i18n.sh" 2>/dev/null || true
                . "$KAYRA_LIB_DIR/notify.sh" 2>/dev/null || true
                declare -n CFG_MSG=i18n_ACTIONS
                export NOTIFY_ICON="0x$icon"
                choice=$(notify_action "${CFG_MSG[CONFIRM_TITLE]}" --body "$label" \
                    "run=${CFG_MSG[CONFIRM_RUN]}" "cancel=${CFG_MSG[CONFIRM_CANCEL]}") || choice=""
                if [ "$choice" = "run" ]; then
                    printf '%s' "$value" |
                        ACTION_SOURCE="$source_name" CLIP_ACTION_TRIGGER=auto \
                        ACTION_CONFIRMED=1 bash "$path" action
                fi
            ) </dev/null >/dev/null 2>&1 &
            log DEBUG "Automatic action waiting for confirmation: $action_id" >&2
        else
            (
                printf '%s' "$value" |
                    ACTION_SOURCE="$source_name" CLIP_ACTION_TRIGGER=auto \
                    bash "$path" action
            ) </dev/null >/dev/null 2>&1 &
            log DEBUG "Automatic action started: $action_id" >&2
        fi
        continue
    fi

    if [ "$manual_on" = "true" ] && [ "$has_manual" = "true" ]; then
        queue_origin=manual
    elif [ "$manual_on" = "true" ] && [ "$auto_on" != "true" ] && [ "$has_auto" = "true" ]; then
        queue_origin=auto-disabled
    else
        continue
    fi

    entry_id="${req_id}-${order}"
    value_file=$(action_value_create "$entry_id" "$value") || {
        log WARN "Could not store the value for action: $action_id" >&2
        continue
    }

    entry=$(jq -cn \
        --arg id "$entry_id" \
        --argjson created "$created" \
        --argjson expires "$expires" \
        --arg request_id "$req_id" \
        --argjson order "$order" \
        --arg origin "$queue_origin" \
        --arg source "$source_name" \
        --arg scope "$scope" \
        --arg action "$action_id" \
        --arg script "$script" \
        --arg label "$label" \
        --arg icon "$icon" \
        --arg value_hash "$value_hash" \
        --arg value_file "$value_file" \
        '{id:$id, created:$created, expires:$expires,
          request_id:$request_id, order:$order, origin:$origin,
          sources:[$source], scope:$scope, action:$action, script:$script,
          label:$label, icon:$icon, value_hash:$value_hash,
          value_file:$value_file}') || {
        action_value_remove "$value_file"
        continue
    }

    new_entries+=("$entry")
    order=$((order + 1))
done < <(action_db_entries)

((${#new_entries[@]} > 0)) || exit 0

if action_state_lock; then
    action_state_prune_locked || true
    for entry in "${new_entries[@]}"; do
        if ! action_list_add_entry_locked "$entry"; then
            value_file=$(jq -r '.value_file // empty' <<<"$entry" 2>/dev/null)
            [ -n "$value_file" ] && action_value_remove "$value_file"
            log WARN "Could not add an action to the live list" >&2
        fi
    done
    action_state_unlock
    action_waybar_signal
    log DEBUG "Added ${#new_entries[@]} manual action(s) from $source_name" >&2
else
    log WARN "Could not lock the action list" >&2
    for entry in "${new_entries[@]}"; do
        value_file=$(jq -r '.value_file // empty' <<<"$entry" 2>/dev/null)
        [ -n "$value_file" ] && action_value_remove "$value_file"
    done
fi

exit 0
