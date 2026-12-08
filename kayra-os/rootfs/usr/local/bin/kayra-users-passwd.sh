#!/usr/bin/env bash
#
# kayra-users-passwd.sh - change another user's password in a real terminal.
#
# Opened from the Users menu. The current user is never a target; self-service
# stays in kayra-change-passwd.sh. The new password is read by passwd(1) from
# the alacritty terminal and never passes through an argument, environment
# variable, IPC message or log.
#
# The root part is a fixed helper:
#   pkexec /usr/local/libexec/kayra-group-services/passwd-helper <user>
#
# 50-kayra-users.rules allows only kayra-admin members to run that helper, and
# the helper re-checks the caller and the target. The helper writes only its
# numeric exit code to the temporary result file.
#
# Usage: kayra-users-passwd.sh [user] [fuzzel parameters...]
#
# Used commands: alacritty, pkexec, bash, mktemp, head, rm, id (via
#                users-client.sh), fuzzel, pkill, notify-send (via notify.sh)
#

set -uo pipefail
export LC_ALL=C.UTF-8

source /usr/local/lib/kayra/admin.sh
require_kayra_admin

source /usr/local/lib/kayra/i18n.sh
declare -n MSG=i18n_USERS

source /usr/local/lib/kayra/klog.sh
source /usr/local/lib/kayra/notify.sh
source /usr/local/lib/kayra/users-client.sh

HELPER="/usr/local/libexec/kayra-group-services/passwd-helper"

msg_text() {
    local value="${MSG[$1]}"
    [ -n "$value" ] || value="$2"
    printf '%s' "$value"
}

# ------------------------------------------------------------------
# Resolve and validate the target user
# ------------------------------------------------------------------
TARGET_USER=""
if [ -n "${1:-}" ]; then
    TARGET_USER=$1
    shift
else
    if TARGET_USER=$(users_pick_other \
        "$(msg_text PROMPT_SELECT_USER 'Select user: ')"); then
        :
    else
        RC=$?
        if [ "$RC" -eq 2 ]; then
            log INFO "No other regular users found"
            notify_info "${MSG[TITLE]}" \
                "$(msg_text MSG_NO_OTHER_USERS 'No other users available.')"
        fi
        exit 0
    fi
fi

if ! users_valid_other "$TARGET_USER"; then
    if [ "$TARGET_USER" = "$(id -un)" ]; then
        log WARN "Refusing to change the current user's password here"
        notify_error "${MSG[TITLE]}" \
            "$(msg_text MSG_SELF_NOT_ALLOWED 'You cannot manage your own account from this menu.')"
    else
        log WARN "Invalid target user: ${TARGET_USER:-<empty>}"
        notify_error "${MSG[TITLE]}" \
            "$(msg_text MSG_TARGET_INVALID 'The selected user cannot be managed.')"
    fi
    exit 1
fi

if [ ! -x "$HELPER" ]; then
    log ERROR "Password helper is missing: $HELPER"
    notify_error "${MSG[TITLE]}" \
        "$(i18n_template "$(msg_text MSG_SCRIPT_MISSING 'Menu command not found: {SCRIPT}')" \
            SCRIPT="$HELPER")"
    exit 1
fi

if ! RESULT_FILE=$(mktemp /tmp/kayra-users-passwd.XXXXXX); then
    log ERROR "Could not create the password result file"
    notify_error "${MSG[TITLE]}" \
        "$(msg_text MSG_TERMINAL_FAILED 'The terminal could not be opened.')"
    exit 1
fi

cleanup() {
    rm -f "$RESULT_FILE"
}
trap cleanup EXIT

log INFO "Password change started for user $TARGET_USER"

alacritty --title "$(i18n_template "$(msg_text WINDOW_TITLE 'Change password: {USER}')" USER="$TARGET_USER")" -e \
    bash -c 'pkexec "$1" "$2"; rc=$?; printf "%s\n" "$rc" > "$3"; exit "$rc"' \
    _ "$HELPER" "$TARGET_USER" "$RESULT_FILE"
ALACRITTY_STATUS=$?

STATUS=""
if [ -s "$RESULT_FILE" ]; then
    STATUS=$(head -n1 "$RESULT_FILE")
fi

if [[ ! $STATUS =~ ^[0-9]+$ ]]; then
    if [ "$ALACRITTY_STATUS" -ne 0 ]; then
        log ERROR "Could not open the terminal for the password change"
        notify_error "${MSG[TITLE]}" \
            "$(msg_text MSG_TERMINAL_FAILED 'The terminal could not be opened.')"
    else
        log INFO "Password change cancelled or terminal closed: $TARGET_USER"
        notify_info "${MSG[TITLE]}" \
            "$(msg_text MSG_PASSWORD_CANCELLED 'Password change cancelled.')"
    fi
    exit 1
fi

if [ "$STATUS" -eq 0 ]; then
    log INFO "Password changed for user $TARGET_USER"
    notify_ok "${MSG[TITLE]}" \
        "$(i18n_template "$(msg_text MSG_PASSWORD_SUCCESS "Password changed for '{USER}'.")" \
            USER="$TARGET_USER")"
    exit 0
fi

if [ "$STATUS" -eq 125 ] || [ "$STATUS" -eq 126 ] || [ "$STATUS" -eq 127 ]; then
    log ERROR "pkexec authorization failed for user $TARGET_USER (exit $STATUS)"
    notify_error "${MSG[TITLE]}" \
        "$(msg_text MSG_AUTH_FAILED 'Authorization failed. The password was not changed.')"
    exit 1
fi

log ERROR "Password change failed for user $TARGET_USER (exit $STATUS)"
notify_error "${MSG[TITLE]}" \
    "$(i18n_template "$(msg_text MSG_PASSWORD_FAILED "Could not change the password for '{USER}'.")" \
        USER="$TARGET_USER")"
exit "$STATUS"
