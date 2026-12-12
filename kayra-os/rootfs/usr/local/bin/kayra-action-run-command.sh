#!/usr/bin/env bash
#
# kayra-action-run-command.sh - Run a copied install command in a terminal.
#
# The action manager calls this script with the clipboard value on stdin.
# diagnose() accepts a single-line command whose first word is in a
# conservative allowlist of package and download tools. action() opens
# Alacritty with --hold so the window stays open after the command exits, and
# runs the command through a login shell so user PATH entries (brew, bun, nvm)
# are available.
#
# The command is passed to the terminal as the KAYRA_ACTION_COMMAND environment
# variable, not as an argument, so it does not appear in the process argv. The
# full command is shown in the confirmation notification (the manager labels
# the action with describe()).
#
# Usage: kayra-action-run-command.sh {diagnose|describe|action}
#
# Used commands: alacritty, bash, printf, sed (via action_preview)
# Used libraries: action-lib.sh, i18n.sh

set -uo pipefail
export LC_ALL=C.UTF-8

KAYRA_LIB_DIR=${KAYRA_LIB_DIR:-/usr/local/lib/kayra}
# shellcheck source=/dev/null
. "$KAYRA_LIB_DIR/action-lib.sh"
. "$KAYRA_LIB_DIR/i18n.sh"

COMMAND_MAX_LENGTH=100

# Print the normalized clipboard command. Clipboard text often ends with a
# newline; leading and trailing whitespace is removed. Internal control
# characters (including a second line and ANSI escapes) are rejected so the
# confirmation cannot hide part of the command.
command_normalize() {
    local value=${ACTION_VALUE:-}
    [ -n "$value" ] || return 1

    value=${value#"${value%%[![:space:]]*}"}
    value=${value%"${value##*[![:space:]]}"}
    [ -n "$value" ] || return 1

    [[ $value != *[[:cntrl:]]* ]] || return 1
    [ "${#value}" -le "$COMMAND_MAX_LENGTH" ] || return 1

    printf '%s\n' "$value"
}

# Print the first whitespace-separated word of the normalized command.
command_first_word() {
    local value
    value=$(command_normalize) || return 1
    printf '%s\n' "${value%%[[:space:]]*}"
}

diagnose() {
    local first
    first=$(command_first_word) || return 1

    case "$first" in
        curl|wget|\
        npm|pnpm|yarn|bun|npx|deno|\
        pip|pip3|pipx|uv|poetry|\
        cargo|rustup|go|gem|composer|\
        brew|paru|yay|pacman|\
        xbps-install|xbps-remove|xbps-pkgdb|\
        flatpak|snap)
            return 0
            ;;
        *)
            return 1
            ;;
    esac
}

describe() {
    action_load_ui
    declare -n MSG=i18n_ACTIONS
    local value
    value=$(command_normalize) || return 1
    i18n_template "${MSG[COMMAND_LABEL]}" COMMAND="$(action_preview "$value")"
}

action() {
    action_load_ui
    declare -n MSG=i18n_ACTIONS

    local value first
    value=$(command_normalize) || {
        notify_error "${MSG[COMMAND_TITLE]}" "${MSG[ACTION_FAILED]}"
        return 1
    }
    diagnose || {
        notify_error "${MSG[COMMAND_TITLE]}" "${MSG[ACTION_FAILED]}"
        return 1
    }
    first=${value%%[[:space:]]*}

    # Run through a login shell so user PATH entries (brew, bun, nvm) work.
    # --hold keeps the window open after the command exits. The command is not
    # part of the argv; it is inherited through the environment.
    KAYRA_ACTION_COMMAND=$value \
        alacritty --hold --working-directory "${HOME:-/}" \
            --title "${MSG[COMMAND_TITLE]}" \
            -e bash -lc 'exec bash -c "$KAYRA_ACTION_COMMAND"' \
            >/dev/null 2>&1 &

    log INFO "Command action started: $first" >&2
    return 0
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
    action_main "$@"
fi
