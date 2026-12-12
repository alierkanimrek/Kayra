#!/usr/bin/env bash
#
# kayra-action-github-clone.sh - Clone a copied GitHub repository.
#
# diagnose() accepts HTTPS and SSH GitHub repository URLs. describe() prints a
# repository-specific label for the live action list. Selecting the action in
# the action menu starts "git clone" directly in a terminal; there is no second
# confirmation notification. The clone target is ~/Projects/<owner>/<repo>.
#
# Usage: kayra-action-github-clone.sh {diagnose|describe|action}
#
# Used commands: git, alacritty, mkdir, bash, printf
# Used libraries: action-lib.sh, notify.sh

set -uo pipefail
export LC_ALL=C.UTF-8

KAYRA_LIB_DIR=${KAYRA_LIB_DIR:-/usr/local/lib/kayra}
# shellcheck source=/dev/null
. "$KAYRA_LIB_DIR/action-lib.sh"
. "$KAYRA_LIB_DIR/i18n.sh"

# Print "owner/repo" for a supported GitHub URL.
parse_repo() {
    local value=${ACTION_VALUE:-} owner repo
    if [[ $value =~ ^https://github\.com/([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+)(\.git)?$ ]]; then
        owner=${BASH_REMATCH[1]}
        repo=${BASH_REMATCH[2]}
    elif [[ $value =~ ^git@github\.com:([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+)(\.git)?$ ]]; then
        owner=${BASH_REMATCH[1]}
        repo=${BASH_REMATCH[2]}
    else
        return 1
    fi
    [[ $owner != "." && $owner != ".." && $repo != "." && $repo != ".." ]] || return 1
    printf '%s/%s\n' "$owner" "$repo"
}

diagnose() {
    parse_repo >/dev/null
}

describe() {
    action_load_ui
    declare -n MSG=i18n_ACTIONS
    local repo
    repo=$(parse_repo) || return 1
    i18n_template "${MSG[GITHUB_LABEL]}" REPO="$repo"
}

action() {
    action_load_ui
    declare -n MSG=i18n_ACTIONS

    local repo owner name target
    repo=$(parse_repo) || return 1
    owner=${repo%%/*}
    name=${repo#*/}
    target="$HOME/Projects/$owner/$name"

    if [ -e "$target" ]; then
        notify_error "${MSG[GITHUB_TITLE]}" \
            "$(i18n_template "${MSG[GITHUB_EXISTS]}" TARGET="$target")"
        return 1
    fi

    mkdir -p -- "$(dirname -- "$target")" || {
        notify_error "${MSG[GITHUB_TITLE]}" "${MSG[GITHUB_FAILED]}"
        return 1
    }

    alacritty -e bash -c '
        git clone "$1" "$2" || printf "\n%s\n" "git clone failed"
        printf "\n%s\n" "Press Enter to close"
        read -r _
    ' _ "${ACTION_VALUE:-}" "$target" >/dev/null 2>&1 &
    return 0
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
    action_main "$@"
fi
