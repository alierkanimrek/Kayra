#!/usr/bin/env bash
#
# kayra-action-url.sh - Open a copied web link or copy it as Markdown.
#
# diagnose() accepts a standalone http(s) URL. action() shows an actionable
# notification with "Open" and "Copy as Markdown". The Markdown copy uses the
# clipboard suppression helper so the resulting clipboard event does not start
# another action query loop.
#
# Usage: kayra-action-url.sh {diagnose|describe|action}
#
# Used commands: xdg-open, wl-copy, sed, printf
# Used libraries: action-lib.sh, notify.sh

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
    [[ $value =~ ^https?://[^[:space:]]+$ ]] || return 1
    [[ ${value,,} != javascript:* && ${value,,} != file:* && ${value,,} != data:* ]]
}

describe() {
    action_load_ui
    declare -n MSG=i18n_ACTIONS
    local host
    host=$(printf '%s' "${ACTION_VALUE:-}" | sed -E 's#^[a-zA-Z]+://([^/]+).*#\1#')
    i18n_template "${MSG[URL_LABEL]}" HOST="$host"
}

action() {
    action_load_ui
    declare -n MSG=i18n_ACTIONS

    local url=${ACTION_VALUE:-} body choice markdown
    body=$(i18n_template "${MSG[URL_BODY]}" VALUE="$(action_preview "$url")")
    export NOTIFY_ICON='\U000F040A'
    choice=$(notify_action "${MSG[URL_TITLE]}" --body "$body" \
        "open=${MSG[URL_OPEN]}" "markdown=${MSG[URL_MARKDOWN]}") || choice=""

    case "$choice" in
        open)
            if ! xdg-open -- "$url" >/dev/null 2>&1; then
                log WARN "Could not open the copied URL" >&2
                notify_error "${MSG[URL_TITLE]}" "${MSG[URL_OPEN_FAILED]}"
                return 1
            fi
            ;;
        markdown)
            markdown="[link]($url)"
            if ! action_copy_to_clipboard "$markdown"; then
                notify_error "${MSG[URL_TITLE]}" "${MSG[URL_OPEN_FAILED]}"
                return 1
            fi
            notify_ok "${MSG[URL_TITLE]}" "${MSG[URL_COPIED]}"
            ;;
        *)
            return 0
            ;;
    esac
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
    action_main "$@"
fi
