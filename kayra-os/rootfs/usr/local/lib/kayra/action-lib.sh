#!/usr/bin/env bash
#
# action-lib.sh - Shared helpers for the Kayra action manager (source it).
#
# The action manager receives values from clipboard watchers and other
# applications, evaluates the action scripts listed in actions.json, runs the
# automatic actions and stores the manual matches in a live action list.
#
# Paths (override only for tests):
#   ACTION_DB               system action information (/usr/local/share/kayra/data/actions.json)
#   ACTION_SYSTEM_SETTINGS  system per-action settings (/usr/local/share/kayra/data/action-settings.json)
#   ACTION_USER_DB          user action information (~/.config/kayra/actions.json)
#   ACTION_USER_SETTINGS    user per-action settings for system and user actions
#                            (~/.config/kayra/action-settings.json)
#   ACTION_OVERRIDES        compatibility alias for ACTION_USER_SETTINGS
#   ACTION_STATE_DIR        runtime state directory ($XDG_RUNTIME_DIR/kayra/actions)
#   ACTION_SOCKET           manager Unix socket ($ACTION_STATE_DIR/manager.sock)
#   ACTION_SCRIPT_DIR       system action scripts (/usr/local/bin)
#   ACTION_USER_SCRIPT_DIR  user action scripts (~/.local/share/kayra/actions)
#   KAYRA_LIB_DIR           Kayra library directory (/usr/local/lib/kayra)
#
# Precedence for enabled/modes/confirm:
#   user action settings > system action settings (system actions only) > info
#
# Action script contract:
#   script diagnose   reads a value on stdin, exit 0 = match, 1 = no match
#   script describe   prints one localized label line for the live list
#   script action     runs the action with the value on stdin
#
# Used commands: jq, flock, date, sha256sum, head, cat, sed, printf, pkill
#

KAYRA_LIB_DIR=${KAYRA_LIB_DIR:-/usr/local/lib/kayra}

# shellcheck source=/dev/null
. "$KAYRA_LIB_DIR/settings-conf.sh" 2>/dev/null || true

ACTION_DB=${ACTION_DB:-/usr/local/share/kayra/data/actions.json}
ACTION_SYSTEM_SETTINGS=${ACTION_SYSTEM_SETTINGS:-/usr/local/share/kayra/data/action-settings.json}
ACTION_USER_DB=${ACTION_USER_DB:-${XDG_CONFIG_HOME:-$HOME/.config}/kayra/actions.json}
ACTION_USER_SETTINGS=${ACTION_USER_SETTINGS:-${XDG_CONFIG_HOME:-$HOME/.config}/kayra/action-settings.json}
# Compatibility name used by the menu and older callers.
ACTION_OVERRIDES=${ACTION_OVERRIDES:-$ACTION_USER_SETTINGS}
ACTION_LEGACY_OVERRIDES=${ACTION_LEGACY_OVERRIDES:-${XDG_CONFIG_HOME:-$HOME/.config}/kayra/actions-overrides.json}
ACTION_STATE_DIR=${ACTION_STATE_DIR:-${XDG_RUNTIME_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}}/kayra/actions}
ACTION_SOCKET=${ACTION_SOCKET:-$ACTION_STATE_DIR/manager.sock}
ACTION_SCRIPT_DIR=${ACTION_SCRIPT_DIR:-/usr/local/bin}
ACTION_USER_SCRIPT_DIR=${ACTION_USER_SCRIPT_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/kayra/actions}
ACTION_LIST_FILE=$ACTION_STATE_DIR/list.json
ACTION_LIST_LOCK=$ACTION_STATE_DIR/list.lock
ACTION_VALUES_DIR=$ACTION_STATE_DIR/values
ACTION_SUPPRESS_FILE=$ACTION_STATE_DIR/clipboard-suppress
ACTION_WAYBAR_SIGNAL=9
ACTION_MAX_BYTES=65536
ACTION_MAX_ENTRIES=50

# Create the private runtime directories and an empty list when missing.
action_state_init() {
    mkdir -p -- "$ACTION_STATE_DIR" || return 1
    mkdir -p -- "$ACTION_VALUES_DIR" || return 1
    chmod 0700 -- "$ACTION_STATE_DIR" "$ACTION_VALUES_DIR" 2>/dev/null || true
    if [ ! -e "$ACTION_LIST_FILE" ]; then
        printf '%s\n' '{"version":1,"entries":[]}' >"$ACTION_LIST_FILE" || return 1
    fi
    chmod 0600 -- "$ACTION_LIST_FILE" 2>/dev/null || true
    if [ ! -e "$ACTION_LIST_LOCK" ]; then
        : >"$ACTION_LIST_LOCK" || return 1
    fi
    chmod 0600 -- "$ACTION_LIST_LOCK" 2>/dev/null || true
    return 0
}

# Acquire the live-list lock. The caller must pair this with action_state_unlock.
action_state_lock() {
    action_state_init || return 1
    exec 8>"$ACTION_LIST_LOCK" || return 1
    flock -w 3 8 || return 1
    return 0
}

action_state_unlock() {
    flock -u 8 2>/dev/null || true
    exec 8>&- 2>/dev/null || true
}

# Print the live list. Missing or invalid files are treated as an empty list.
action_state_read_list() {
    if [ -r "$ACTION_LIST_FILE" ] && jq -e . "$ACTION_LIST_FILE" >/dev/null 2>&1; then
        cat -- "$ACTION_LIST_FILE"
    else
        printf '%s\n' '{"version":1,"entries":[]}'
    fi
}

# Replace the live list atomically. Expects valid JSON.
action_state_write_list() {
    local json=$1 tmp
    jq -e . >/dev/null 2>&1 <<<"$json" || return 1
    tmp="$ACTION_LIST_FILE.tmp.$$"
    printf '%s\n' "$json" >"$tmp" || return 1
    chmod 0600 -- "$tmp" 2>/dev/null || true
    mv -f -- "$tmp" "$ACTION_LIST_FILE" || {
        rm -f -- "$tmp"
        return 1
    }
    return 0
}

# Remove one value file, but only inside the private values directory.
action_value_remove() {
    local file=${1:-}
    case "$file" in
        "$ACTION_VALUES_DIR"/*) ;;
        *) return 0 ;;
    esac
    [ -e "$file" ] && rm -f -- "$file"
    return 0
}

# Create a private value file and print its path.
action_value_create() {
    local id=$1 value=$2 path
    [[ $id =~ ^[A-Za-z0-9._-]+$ ]] || return 1
    path="$ACTION_VALUES_DIR/$id"
    (
        umask 077
        printf '%s' "$value" >"$path"
    ) || return 1
    chmod 0600 -- "$path" 2>/dev/null || true
    printf '%s\n' "$path"
}

# True when the path is an existing file inside the values directory.
action_value_path_valid() {
    case "${1:-}" in
        "$ACTION_VALUES_DIR"/*) [ -f "$1" ] ;;
        *) return 1 ;;
    esac
}

# Remove expired entries and their value files. Caller holds the list lock.
action_state_prune_locked() {
    local list now file
    list=$(action_state_read_list) || return 1
    now=$(date +%s)
    while IFS= read -r file; do
        [ -n "$file" ] && action_value_remove "$file"
    done < <(jq -r --argjson now "$now" '
        .entries[] | select(.expires != 0 and .expires <= $now) | .value_file // empty
    ' <<<"$list" 2>/dev/null)
    list=$(jq -c --argjson now "$now" '
        .entries |= map(select(.expires == 0 or .expires > $now))
    ' <<<"$list") || return 1
    action_state_write_list "$list"
}

# Add one entry, merging a duplicate action+value and moving it to the new
# request group. Caller holds the list lock.
action_list_add_entry_locked() {
    local entry=$1 list now action hash existing old_id old_file new_file
    list=$(action_state_read_list) || return 1
    now=$(date +%s)
    action=$(jq -r '.action // empty' <<<"$entry") || return 1
    hash=$(jq -r '.value_hash // empty' <<<"$entry") || return 1
    [ -n "$action" ] && [ -n "$hash" ] || return 1

    existing=$(jq -c --arg a "$action" --arg h "$hash" --argjson now "$now" '
        [.entries[] | select(.action == $a and .value_hash == $h
            and (.expires == 0 or .expires > $now))] | .[0] // empty
    ' <<<"$list" | head -n1)

    if [ -n "$existing" ]; then
        old_file=$(jq -r '.value_file // empty' <<<"$existing")
        if [ -n "$old_file" ] && action_value_path_valid "$old_file"; then
            new_file=$(jq -r '.value_file // empty' <<<"$entry")
            if [ -n "$new_file" ] && [ "$new_file" != "$old_file" ]; then
                action_value_remove "$new_file"
            fi
            old_id=$(jq -r '.id // empty' <<<"$existing")
            list=$(jq -c --argjson e "$entry" --arg old "$old_id" '
                .entries |= map(
                    if .id == $old then
                        .created = $e.created |
                        .expires = $e.expires |
                        .request_id = $e.request_id |
                        .order = $e.order |
                        .label = $e.label |
                        .icon = $e.icon |
                        .sources = (((.sources // []) + $e.sources) | unique)
                    else . end
                )
            ' <<<"$list") || return 1
        else
            # The old value file disappeared; drop the stale entry and append.
            old_id=$(jq -r '.id // empty' <<<"$existing")
            list=$(jq -c --arg id "$old_id" '
                .entries |= map(select(.id != $id))
            ' <<<"$list") || return 1
            existing=""
        fi
    fi

    if [ -z "$existing" ]; then
        local dropped
        dropped=$(jq -r --argjson max "$ACTION_MAX_ENTRIES" '
            .entries | sort_by(.created) |
            if length >= $max then .[0:(length - $max + 1)][] | .value_file // empty
            else empty end
        ' <<<"$list" 2>/dev/null)
        list=$(jq -c --argjson e "$entry" --argjson max "$ACTION_MAX_ENTRIES" '
            .entries += [$e] |
            .entries |= (sort_by(.created) |
                if length > $max then .[-$max:] else . end)
        ' <<<"$list") || return 1
        while IFS= read -r file; do
            [ -n "$file" ] && action_value_remove "$file"
        done <<<"$dropped"
    fi

    action_state_write_list "$list"
}

# Remove one entry by id and delete its value file. Caller holds the lock.
action_list_remove_entry_locked() {
    local id=$1 list file
    list=$(action_state_read_list) || return 1
    file=$(jq -r --arg id "$id" '.entries[] | select(.id == $id) | .value_file // empty' <<<"$list" | head -n1)
    list=$(jq -c --arg id "$id" '.entries |= map(select(.id != $id))' <<<"$list") || return 1
    action_state_write_list "$list" || return 1
    [ -n "$file" ] && action_value_remove "$file"
    return 0
}

# Remove every entry and value file. Caller holds the lock.
action_list_clear_locked() {
    local list file
    list=$(action_state_read_list) || return 1
    while IFS= read -r file; do
        [ -n "$file" ] && action_value_remove "$file"
    done < <(jq -r '.entries[].value_file // empty' <<<"$list" 2>/dev/null)
    action_state_write_list '{"version":1,"entries":[]}'
}

# Apply one timeout value to every entry in the live list. Caller holds the lock.
action_list_reapply_timeout_locked() {
    local secs=${1:-0} list expires now
    [[ $secs =~ ^[0-9]+$ ]] || return 1
    list=$(action_state_read_list) || return 1
    if [ "$secs" -eq 0 ]; then
        expires=0
    else
        now=$(date +%s)
        expires=$((now + secs))
    fi
    list=$(jq -c --argjson e "$expires" '.entries |= map(.expires = $e)' <<<"$list") || return 1
    action_state_write_list "$list"
}

# Print entries sorted for the menu: newest request first, then request group,
# then the order inside the request.
action_list_sorted() {
    local list
    list=$(action_state_read_list) || return 1
    jq -c '.entries | sort_by([-.created, .request_id, .order])' <<<"$list"
}

action_waybar_signal() {
    pkill -SIGRTMIN+"$ACTION_WAYBAR_SIGNAL" -x waybar 2>/dev/null || true
}

# Read a boolean user setting, printing true or false.
action_setting_bool() {
    local key=$1 default=$2 value
    value=$(conf_get "$key" 2>/dev/null | head -n1) || value=""
    [ -n "$value" ] || value=$default
    if [ "$value" = "true" ]; then
        printf 'true\n'
    else
        printf 'false\n'
    fi
}

# Write a boolean user setting, creating the file/key when missing.
action_setting_set_bool() {
    local key=$1 value=$2
    [ -n "${CONFIG_FILE:-}" ] || return 1
    mkdir -p -- "$(dirname -- "$CONFIG_FILE")" || return 1
    [ -f "$CONFIG_FILE" ] || : >"$CONFIG_FILE" || return 1
    if grep -q "^${key}=" "$CONFIG_FILE" 2>/dev/null; then
        conf_set "$key" "$value"
    else
        printf '%s="%s"\n' "$key" "$value" >>"$CONFIG_FILE"
    fi
}

# Write a user setting value, creating the file/key when missing.
action_setting_set_value() {
    local key=$1 value=$2
    [ -n "${CONFIG_FILE:-}" ] || return 1
    mkdir -p -- "$(dirname -- "$CONFIG_FILE")" || return 1
    [ -f "$CONFIG_FILE" ] || : >"$CONFIG_FILE" || return 1
    if grep -q "^${key}=" "$CONFIG_FILE" 2>/dev/null; then
        conf_set "$key" "$value"
    else
        printf '%s="%s"\n' "$key" "$value" >>"$CONFIG_FILE"
    fi
}

# Read a user setting value, or print the default.
action_setting_value() {
    local key=$1 default=$2 value
    value=$(conf_get "$key" 2>/dev/null | head -n1) || value=""
    [ -n "$value" ] || value=$default
    printf '%s\n' "$value"
}

# Create the user action settings file when it is missing. An existing
# invalid file is left untouched; callers must report the error instead of
# overwriting it.
action_overrides_init() {
    local dir
    dir=$(dirname -- "$ACTION_OVERRIDES")
    mkdir -p -- "$dir" || return 1
    if [ ! -e "$ACTION_OVERRIDES" ]; then
        # Migrate the previous user override file when it is valid.
        if [ -r "$ACTION_LEGACY_OVERRIDES" ] &&
           jq -e 'type == "object" and ((.actions // {}) | type == "object")' \
               "$ACTION_LEGACY_OVERRIDES" >/dev/null 2>&1; then
            cp -- "$ACTION_LEGACY_OVERRIDES" "$ACTION_OVERRIDES" || return 1
        else
            printf '%s\n' '{"version":1,"actions":{}}' >"$ACTION_OVERRIDES" || return 1
        fi
        chmod 0644 -- "$ACTION_OVERRIDES" 2>/dev/null || true
    fi
    jq -e 'type == "object" and ((.actions // {}) | type == "object")'         "$ACTION_OVERRIDES" >/dev/null 2>&1
}


# Read the action array from an information file. Invalid files are empty.
action_info_actions() {
    local file=$1
    if [ -r "$file" ] &&
       jq -e 'type == "object" and (.actions | type == "array")'            "$file" >/dev/null 2>&1; then
        jq -c '.actions' "$file"
    else
        printf '[]\n'
    fi
}

# Read the per-action settings object from a settings file.
action_settings_actions() {
    local file=$1
    if [ -r "$file" ] &&
       jq -e 'type == "object" and ((.actions // {}) | type == "object")'            "$file" >/dev/null 2>&1; then
        jq -c '.actions // {}' "$file"
    else
        printf '{}\n'
    fi
}

# Print every action with system and user settings applied. System action
# information comes from ACTION_DB, user action information from ACTION_USER_DB.
# System settings apply to system actions only; user settings apply to both.
action_db_all_entries() {
    local sys usr sysset usrset
    sys=$(action_info_actions "$ACTION_DB")
    usr=$(action_info_actions "$ACTION_USER_DB")
    sysset=$(action_settings_actions "$ACTION_SYSTEM_SETTINGS")
    usrset=$(action_settings_actions "$ACTION_OVERRIDES")
    jq -cn --argjson sys "$sys" --argjson usr "$usr" \
        --argjson sysset "$sysset" --argjson usrset "$usrset" '
        ($sys | map(. + {scope:"system"})) as $ss |
        ($ss | map(.id)) as $sids |
        ($usr | map(select(((.id as $id | $sids | index($id)) == null)))
             | map(. + {scope:"user"})) as $us |
        ($ss + $us) |
        map(
            . as $a |
            (if $a.scope == "system" then ($sysset[$a.id] // {}) else {} end) as $s |
            ($usrset[$a.id] // {}) as $u |
            $a + {
                enabled: (if ($u | has("enabled")) then $u.enabled
                          elif ($s | has("enabled")) then $s.enabled
                          elif ($a | has("enabled")) then $a.enabled
                          else true end),
                modes: (if ($u | has("modes")) then $u.modes
                        elif ($s | has("modes")) then $s.modes
                        elif ($a | has("modes")) then $a.modes
                        else [] end),
                confirm: (if ($u | has("confirm")) then $u.confirm
                          elif ($s | has("confirm")) then $s.confirm
                          elif ($a | has("confirm")) then $a.confirm
                          else false end)
            }
        ) | .[]
    '
}

# Print enabled actions with user overrides applied.
action_db_entries() {
    action_db_all_entries | jq -c 'select(.enabled != false)'
}

# Print one effective action entry by id.
action_db_entry() {
    local id=${1:-}
    [ -n "$id" ] || return 1
    action_db_all_entries |
        jq -c --arg id "$id" 'select(.id == $id)' | head -n1
}

# Resolve an action script name for a system or user action.
action_script_path() {
    local script=${1:-} scope=${2:-system} path
    [[ $script =~ ^kayra-action-[a-z0-9-]+\.sh$ ]] || return 1
    if [ "$scope" = "user" ]; then
        path="$ACTION_USER_SCRIPT_DIR/$script"
    else
        path="$ACTION_SCRIPT_DIR/$script"
    fi
    [ -f "$path" ] || return 1
    printf '%s\n' "$path"
}

# Set one override value. The value must already be valid JSON.
action_override_set() {
    local id=$1 key=$2 value=$3 tmp
    [[ $id =~ ^[A-Za-z0-9._-]+$ ]] || return 1
    [[ $key =~ ^[A-Za-z0-9_]+$ ]] || return 1
    action_overrides_init || return 1
    tmp=$(mktemp "${ACTION_OVERRIDES}.XXXXXX") || return 1
    if jq --arg id "$id" --arg key "$key" --argjson value "$value" '
        .version = 1 |
        .actions = (.actions // {}) |
        .actions[$id] = ((.actions[$id] // {}) + {($key): $value})
    ' "$ACTION_OVERRIDES" >"$tmp"; then
        chmod 0644 -- "$tmp" 2>/dev/null || true
        mv -f -- "$tmp" "$ACTION_OVERRIDES"
    else
        rm -f -- "$tmp"
        return 1
    fi
}

# Remove one override key (return to the database default).
action_override_unset() {
    local id=$1 key=$2 tmp
    [[ $id =~ ^[A-Za-z0-9._-]+$ ]] || return 1
    [[ $key =~ ^[A-Za-z0-9_]+$ ]] || return 1
    action_overrides_init || return 1
    tmp=$(mktemp "${ACTION_OVERRIDES}.XXXXXX") || return 1
    if jq --arg id "$id" --arg key "$key" '
        del(.actions[$id][$key]) |
        if (.actions[$id] // {}) == {} then del(.actions[$id]) else . end
    ' "$ACTION_OVERRIDES" >"$tmp"; then
        chmod 0644 -- "$tmp" 2>/dev/null || true
        mv -f -- "$tmp" "$ACTION_OVERRIDES"
    else
        rm -f -- "$tmp"
        return 1
    fi
}

# Print a safe one-line preview without control characters.
action_preview() {
    local value=${1:-}
    value=${value//$'\r'/ }
    value=${value//$'\n'/ }
    value=$(printf '%s' "$value" | sed 's/[[:cntrl:]]/ /g')
    printf '%s' "${value:0:120}"
}

# Print a Nerd Font glyph from a hexadecimal codepoint such as F040A.
action_icon_glyph() {
    local hex=${1:-F040A} code
    [[ $hex =~ ^[0-9A-Fa-f]{4,6}$ ]] || hex=F040A
    code=$(printf '%d' "0x$hex" 2>/dev/null) || return 1
    printf '%b' "\\U$(printf '%08X' "$code")"
}

# Suppress the next clipboard query for a value written by an action.
action_clipboard_suppress_next() {
    local hash
    hash=$(printf '%s' "${1:-}" | sha256sum | cut -d' ' -f1) || return 1
    (umask 077; printf '%s\t%s\n' "$hash" "$(date +%s)" >"$ACTION_SUPPRESS_FILE")
}

# True when the value was written by an action a few seconds ago.
action_clipboard_is_suppressed() {
    local hash stored ts now
    [ -r "$ACTION_SUPPRESS_FILE" ] || return 1
    read -r stored ts <"$ACTION_SUPPRESS_FILE" || return 1
    now=$(date +%s)
    hash=$(printf '%s' "${1:-}" | sha256sum | cut -d' ' -f1) || return 1
    if [ "$hash" = "$stored" ] && [ -n "$ts" ] && [ $((now - ts)) -le 5 ]; then
        rm -f -- "$ACTION_SUPPRESS_FILE"
        return 0
    fi
    return 1
}

# Copy a value to the clipboard and suppress the resulting query.
action_copy_to_clipboard() {
    local value=${1:-}
    action_clipboard_suppress_next "$value" || return 1
    if ! printf '%s' "$value" | wl-copy; then
        rm -f -- "$ACTION_SUPPRESS_FILE" 2>/dev/null || true
        return 1
    fi
    return 0
}

# Load the UI libraries only for describe/action, keeping diagnose light.
action_load_ui() {
    [ "${_ACTION_UI_LOADED:-0}" = 1 ] && return 0
    # i18n.sh is sourced at top level by the action scripts: sourcing it here
    # would make the language arrays local to this function.
    # shellcheck source=/dev/null
    . "$KAYRA_LIB_DIR/notify.sh" 2>/dev/null || true
    # shellcheck source=/dev/null
    . "$KAYRA_LIB_DIR/klog.sh" 2>/dev/null || true
    _ACTION_UI_LOADED=1
    return 0
}

# Read a bounded value from stdin into ACTION_VALUE.
action_read_value() {
    ACTION_VALUE=$(head -c $((ACTION_MAX_BYTES + 1)))
    cat >/dev/null 2>&1 || true
    if [ "${#ACTION_VALUE}" -gt "$ACTION_MAX_BYTES" ]; then
        ACTION_VALUE=""
        return 1
    fi
    return 0
}

action_usage() {
    printf 'Usage: %s {diagnose|describe|action}\n' "${0##*/}" >&2
}

# Standard action script entry point.
action_main() {
    local cmd=${1:-}
    action_read_value || {
        printf 'action: input is too large\n' >&2
        return 2
    }
    case "$cmd" in
        diagnose)
            declare -F diagnose >/dev/null || {
                printf 'action: %s does not define diagnose()\n' "${0##*/}" >&2
                return 2
            }
            diagnose
            ;;
        describe)
            action_load_ui
            declare -F describe >/dev/null || {
                printf 'action: %s does not define describe()\n' "${0##*/}" >&2
                return 2
            }
            describe
            ;;
        action)
            action_load_ui
            declare -F action >/dev/null || {
                printf 'action: %s does not define action()\n' "${0##*/}" >&2
                return 2
            }
            action
            ;;
        *)
            action_usage
            return 2
            ;;
    esac
}
