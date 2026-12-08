#!/usr/bin/env bash
#
# kayra-users-add.sh - create a regular or administrator user.
#
# Uses the same kayra-group-services job socket as the group tools. The service
# creates the account and applies the automatic group set:
#
#   user   required_groups minus KAYRA_ADMIN_GROUPS
#   admin  required_groups plus KAYRA_ADMIN_GROUPS
#
# Administrator accounts receive required_groups plus KAYRA_ADMIN_GROUPS
# (wheel, kayra-admin and the root-equivalent system groups), matching the
# first-run installation user. The account is created locked; the password is
# set in the next step through kayra-users-passwd.sh.
#
# Usage: kayra-users-add.sh user|admin [fuzzel parameters...]
#
# Used commands: fuzzel, pkill, sed, getent, printf (via groups-client.sh:
#                socat, flock, jq), notify-send (via notify.sh)
#

set -euo pipefail
export LC_ALL=C.UTF-8

source /usr/local/lib/kayra/admin.sh
require_kayra_admin

source /usr/local/lib/kayra/i18n.sh
declare -n MSG=i18n_USERS

source /usr/local/lib/kayra/klog.sh
source /usr/local/lib/kayra/notify.sh
source /usr/local/lib/kayra/groups-client.sh
source /usr/local/lib/kayra/users-client.sh

# Returns the message of a key; the fallback is used when the key is missing.
msg_text() {
    local value="${MSG[$1]}"
    [ -n "$value" ] || value="$2"
    printf '%s' "$value"
}

manager_unavailable() {
    log ERROR "kayra-group-services is not reachable"
    notify_error "${MSG[TITLE]}" \
        "$(msg_text MSG_MANAGER_UNAVAILABLE 'Group service is not running.')"
}

ROLE=${1:-}
case "$ROLE" in
    user|admin) ;;
    *)
        log ERROR "Invalid role: ${ROLE:-<empty>}"
        notify_error "${MSG[TITLE]}" \
            "$(msg_text MSG_TARGET_INVALID 'The selected user cannot be managed.')"
        exit 1
        ;;
esac
shift || true

pkill -x fuzzel 2>/dev/null || true
NAME=$(fuzzel --dmenu --anchor=top-right \
    --prompt-only="$(msg_text PROMPT_USERNAME 'New username: ')" \
    --log-no-syslog --minimal-lines "$@") || true

# Trim surrounding whitespace; internal whitespace is rejected below.
NAME=$(printf '%s' "$NAME" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
[ -z "$NAME" ] && exit 0

if ! users_valid_name "$NAME"; then
    log WARN "Invalid user name: $NAME"
    notify_error "${MSG[TITLE]}" \
        "$(i18n_template "$(msg_text MSG_INVALID_USERNAME 'Invalid username: {USER}')" \
            USER="$NAME")"
    exit 1
fi

if getent passwd "$NAME" >/dev/null 2>&1 ||
    getent group "$NAME" >/dev/null 2>&1; then
    log WARN "User or group already exists: $NAME"
    notify_error "${MSG[TITLE]}" \
        "$(i18n_template "$(msg_text MSG_USER_EXISTS "A user or group named '{USER}' already exists.")" \
            USER="$NAME")"
    exit 1
fi

# Administrator creation grants the authorization boundary groups; require an
# explicit confirmation even though the menu entry is already admin-only.
if [ "$ROLE" = "admin" ]; then
    CONFIRM=$(notify_action "${MSG[TITLE]}" \
        "$(i18n_template "$(msg_text MSG_ADMIN_CREATE_CONFIRM "User '{USER}' will be created with the administrator groups: wheel, kayra-admin and the root-equivalent system groups. Continue?")" \
            USER="$NAME")" \
        "create=$(msg_text ACTION_CREATE 'Create')" \
        "cancel=$(msg_text ACTION_CANCEL 'Cancel')") || CONFIRM=""

    if [ "$CONFIRM" != "create" ]; then
        log INFO "Administrator user creation cancelled: $NAME"
        exit 0
    fi
fi

log INFO "Creating $ROLE user $NAME"

if ! groups_create_user "$NAME" "$ROLE"; then
    manager_unavailable
    exit 1
fi

if ! groups_result_ok; then
    CODE=$("${GROUPS_JQ:-jq}" -r '.code // 0' <<<"$GROUPS_RES" 2>/dev/null || echo 0)
    if [ "$CODE" = "6" ]; then
        log WARN "User or group already exists: $NAME"
        notify_error "${MSG[TITLE]}" \
            "$(i18n_template "$(msg_text MSG_USER_EXISTS "A user or group named '{USER}' already exists.")" \
                USER="$NAME")"
    else
        log ERROR "Failed to create user $NAME (code $CODE)"
        notify_error "${MSG[TITLE]}" \
            "$(i18n_template "$(msg_text MSG_CREATE_FAILED "Could not create user '{USER}'.")" \
                USER="$NAME")"
    fi
    exit 1
fi

if [ "$ROLE" = "admin" ]; then
    notify_ok "${MSG[TITLE]}" \
        "$(i18n_template "$(msg_text MSG_ADMIN_USER_CREATED "Administrator user '{USER}' created.")" \
            USER="$NAME")"
else
    notify_ok "${MSG[TITLE]}" \
        "$(i18n_template "$(msg_text MSG_USER_CREATED "User '{USER}' created.")" \
            USER="$NAME")"
fi

log INFO "Created $ROLE user $NAME"

# Set the initial password immediately. The account remains locked when the
# password dialog is cancelled; the password script reports that result.
/usr/local/bin/kayra-users-passwd.sh "$NAME" || true
