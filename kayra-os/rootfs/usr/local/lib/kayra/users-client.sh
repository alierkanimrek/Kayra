#!/usr/bin/env bash
#
# users-client.sh - local regular-user enumeration and selection helpers
#                   (source it; do not execute it).
#
# The library is for the administrator user menu. It reads /etc/passwd via
# getent; it does not talk to a service. The service validates every target
# again, so these helpers are a UI pre-check, not an authorization boundary.
#
# API
#   users_valid_name <name>
#       Returns 0 for a syntactically valid new account name.
#   users_valid_regular <name>
#       Returns 0 for an existing regular user (UID_MIN..UID_MAX, not root).
#   users_valid_other <name>
#       Like users_valid_regular, but rejects the current user.
#   users_list_regular
#       Prints "<name><TAB><uid>" for every regular user, sorted by name.
#   users_list_other
#       Like users_list_regular without the current user.
#   users_pick <prompt> [fuzzel args...]
#       Shows a fuzzel user list and prints the selected name. Returns 1 on
#       cancel and 2 when there are no regular users.
#   users_pick_other <prompt> [fuzzel args...]
#       Like users_pick, but the current user is not offered.
#
# Used commands: getent, id, awk, cut, sort, fuzzel, pkill, printf
#

UID_MIN=$(awk '$1 == "UID_MIN" { print $2; exit }' /etc/login.defs 2>/dev/null)
UID_MAX=$(awk '$1 == "UID_MAX" { print $2; exit }' /etc/login.defs 2>/dev/null)
[[ $UID_MIN =~ ^[0-9]+$ ]] || UID_MIN=1000
[[ $UID_MAX =~ ^[0-9]+$ ]] || UID_MAX=65533

users_valid_name() {  # users_valid_name <name>
    local name=${1:-}

    [[ $name =~ ^[a-z_][a-z0-9_-]*$ ]] || return 1
    (( ${#name} <= 32 )) || return 1
    return 0
}

users_valid_regular() {  # users_valid_regular <name>
    local name=${1:-} uid

    users_valid_name "$name" || return 1
    uid=$(getent passwd "$name" 2>/dev/null |
        awk -F: -v user="$name" '$1 == user { print $3; exit }')
    [ -n "$uid" ] || return 1
    (( uid != 0 )) || return 1
    (( uid >= UID_MIN && uid <= UID_MAX ))
}

users_valid_other() {  # users_valid_other <name>
    local name=${1:-}

    users_valid_regular "$name" || return 1
    [ "$name" != "$(id -un)" ]
}

users_list_regular() {
    getent passwd 2>/dev/null |
        awk -F: -v min="$UID_MIN" -v max="$UID_MAX" \
            '$3 >= min && $3 <= max &&
             $1 ~ /^[a-z_][a-z0-9_-]*$/ && length($1) <= 32 {
                 print $1 "\t" $3
             }' |
        sort -t$'\t' -k1,1
}

users_list_other() {
    local me

    me=$(id -un)
    users_list_regular |
        awk -F'\t' -v me="$me" '$1 != me'
}

_users_pick_from_list() {  # _users_pick_from_list <prompt> <list-function> [args...]
    local prompt=$1 list_function=$2
    shift 2

    local -a names=()
    mapfile -t names < <("$list_function" | cut -f1)
    (( ${#names[@]} > 0 )) || return 2

    local max_width selected
    max_width=$(printf '%s\n' "${names[@]}" |
        awk '{ n = length($0) - 1 + 3; if (n > m) m = n } END { print m+0 }')

    pkill -x fuzzel 2>/dev/null || true
    selected=$(printf '%s\n' "${names[@]}" |
        fuzzel --dmenu --log-no-syslog --prompt="$prompt" \
            --width="$max_width" "$@") || true

    [ -n "$selected" ] || return 1
    printf '%s\n' "$selected"
}

users_pick() {  # users_pick <prompt> [fuzzel args...]
    local prompt=${1:?prompt required}
    shift

    _users_pick_from_list "$prompt" users_list_regular "$@"
}

users_pick_other() {  # users_pick_other <prompt> [fuzzel args...]
    local prompt=${1:?prompt required}
    shift

    _users_pick_from_list "$prompt" users_list_other "$@"
}
