#!/usr/bin/env bash
#
# kayra-action-api-key-env.sh - Offer to save a copied API key as an env var.
#
# The action manager calls this script with the value on stdin. diagnose()
# recognises a conservative set of common API key prefixes. action() pipes the
# value to kayra-env-settings.sh --value-stdin, which opens the variable
# assignment menu. The key is never placed in argv, logged or shown in a
# notification.
#
# Usage: kayra-action-api-key-env.sh {diagnose|describe|action}
#
# Used commands: kayra-env-settings.sh
# Used libraries: action-lib.sh

set -uo pipefail
export LC_ALL=C.UTF-8

KAYRA_LIB_DIR=${KAYRA_LIB_DIR:-/usr/local/lib/kayra}
# shellcheck source=/dev/null
. "$KAYRA_LIB_DIR/action-lib.sh"
. "$KAYRA_LIB_DIR/i18n.sh"

diagnose() {
    local value=${ACTION_VALUE:-}
    [ -n "$value" ] || return 1
    [[ $value != *$'\n'* ]] || return 1

    case "$value" in
        sk-*)          [ "${#value}" -ge 20 ] ;;
        ghp_*)         [ "${#value}" -ge 20 ] ;;
        gho_*)         [ "${#value}" -ge 20 ] ;;
        ghu_*)         [ "${#value}" -ge 20 ] ;;
        ghs_*)         [ "${#value}" -ge 20 ] ;;
        ghr_*)         [ "${#value}" -ge 20 ] ;;
        github_pat_*)  [ "${#value}" -ge 30 ] ;;
        xoxb-*|xoxp-*|xoxa-*|xoxr-*|xoxs-*) [ "${#value}" -ge 20 ] ;;
        AKIA*)         [[ $value =~ ^AKIA[0-9A-Z]{16}$ ]] ;;
        AIza*)         [[ $value =~ ^AIza[0-9A-Za-z_-]{35}$ ]] ;;
        *)             return 1 ;;
    esac
}

describe() {
    action_load_ui
    declare -n MSG=i18n_ACTIONS
    printf '%s\n' "${MSG[API_KEY_LABEL]}"
}

action() {
    action_load_ui
    printf '%s' "${ACTION_VALUE:-}" |
        /usr/local/bin/kayra-env-settings.sh --value-stdin
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
    action_main "$@"
fi
