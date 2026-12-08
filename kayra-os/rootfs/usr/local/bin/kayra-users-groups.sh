#!/usr/bin/env bash
#
# kayra-users-groups.sh - manage the groups of another user.
#
# Opened from the Users menu. The current user is never a target. The group
# list comes from the kayra-group-services job socket; changes use the same
# usermod/gpasswd backend as the existing group tools.
#
# Privileged groups require a confirmation:
#   kayra-admin  add and remove (remove uses the controlled remove-admin job)
#   wheel        add and remove
#   disk storage input usbmon socklog  add and remove
#
# The service refuses to remove the last kayra-admin member. Primary groups and
# internal "_" groups are never offered. Changes take effect at the target
# user's next login.
#
# Usage: kayra-users-groups.sh [user] [fuzzel parameters...]
#
# Used commands: fuzzel, pkill, id, sort, awk, printf (via groups-client.sh:
#                socat, flock, jq), users-client.sh (getent, fuzzel, pkill),
#                notify-send (via notify.sh)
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
source /usr/local/lib/kayra/system-groups.sh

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

group_in_admin_list() {
    local group=$1 item

    for item in "${KAYRA_ADMIN_GROUPS[@]}"; do
        [ "$item" = "$group" ] && return 0
    done
    return 1
}

terminal_event() {
    local line event result=""

    for line in "${GROUPS_EVENTS[@]}"; do
        event=$("${GROUPS_JQ:-jq}" -r '.event // empty' <<<"$line" 2>/dev/null)
        case "$event" in
            added|removed|unchanged|protected|notfound|failed) result=$event ;;
        esac
    done
    printf '%s' "$result"
}

ask_confirm() {  # ask_confirm <body> <action-id> <action-label>
    local body=$1 action_id=$2 action_label=$3 result

    result=$(notify_action "${MSG[TITLE]}" "$body" \
        "$action_id=$action_label" \
        "cancel=$(msg_text ACTION_CANCEL 'Cancel')") || result=""
    printf '%s' "$result"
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
        log WARN "Refusing to manage the current user's groups"
        notify_error "${MSG[TITLE]}" \
            "$(msg_text MSG_SELF_NOT_ALLOWED 'You cannot manage your own account from this menu.')"
    else
        log WARN "Invalid target user: ${TARGET_USER:-<empty>}"
        notify_error "${MSG[TITLE]}" \
            "$(msg_text MSG_TARGET_INVALID 'The selected user cannot be managed.')"
    fi
    exit 1
fi

# ------------------------------------------------------------------
# Read the group list from the service
# ------------------------------------------------------------------
if ! GROUP_DATA=$(groups_list "$TARGET_USER"); then
    manager_unavailable
    exit 1
fi

PRIMARY_GROUP=$(id -gn "$TARGET_USER")

ICON_MEMBER=$(printf '%b' '\U000E837')    # radio_button_checked
ICON_UNCHECKED=$(printf '%b' '\U000E836') # radio_button_unchecked

declare -A MEMBER=()
declare -a MENU_LINES=()

while IFS=$'\t' read -r group member hidden; do
    [ -n "$group" ] || continue
    [ "$hidden" = "1" ] && continue
    [ "$group" = "$PRIMARY_GROUP" ] && continue

    MEMBER["$group"]=$member
    if [ "$member" = "1" ]; then
        MENU_LINES+=("$ICON_MEMBER $group")
    else
        MENU_LINES+=("$ICON_UNCHECKED $group")
    fi
done < <(printf '%s\n' "$GROUP_DATA" | sort -t$'\t' -k1,1)

if (( ${#MENU_LINES[@]} == 0 )); then
    log INFO "No manageable groups found for user $TARGET_USER"
    notify_info "${MSG[TITLE]}" \
        "$(msg_text MSG_NO_GROUPS 'No groups available.')"
    exit 0
fi

pkill -x fuzzel 2>/dev/null || true

# Variable-length list: show a search prompt and leave the height to fuzzel.
MAX_WIDTH=$(printf '%s\n' "${MENU_LINES[@]}" | awk '{ n = length($0) - 1 + 3; if (n > m) m = n } END { print m+0 }')

SELECTED=$(printf '%s\n' "${MENU_LINES[@]}" | fuzzel --dmenu \
    --log-no-syslog --prompt="$(msg_text PROMPT_SELECT_GROUP 'Select group: ')" \
    --width="$MAX_WIDTH" "$@") || true

[ -z "$SELECTED" ] && exit 0
SELECTED_GROUP="${SELECTED#* }"
[ -z "$SELECTED_GROUP" ] && exit 0

WAS_MEMBER=${MEMBER[$SELECTED_GROUP]:-0}
ACTION=""

if [ "$WAS_MEMBER" = "1" ]; then
    if [ "$SELECTED_GROUP" = "kayra-admin" ]; then
        CONFIRM=$(ask_confirm \
            "$(i18n_template "$(msg_text MSG_ADMIN_REMOVE_CONFIRM "Removing {USER} from the 'kayra-admin' group removes Kayra administrator access. Continue?")" \
                USER="$TARGET_USER")" remove \
            "$(msg_text ACTION_REMOVE 'Remove')")
        [ "$CONFIRM" = "remove" ] || exit 0
        ACTION="remove-admin"
    elif [ "$SELECTED_GROUP" = "wheel" ]; then
        CONFIRM=$(ask_confirm \
            "$(i18n_template "$(msg_text MSG_WHEEL_REMOVE_CONFIRM "The 'wheel' group grants sudo/polkit access. Removing {USER} from '{GROUP}' removes this access. Continue?")" \
                USER="$TARGET_USER" GROUP="$SELECTED_GROUP")" remove \
            "$(msg_text ACTION_REMOVE 'Remove')")
        [ "$CONFIRM" = "remove" ] || exit 0
        ACTION="remove"
    elif group_in_admin_list "$SELECTED_GROUP"; then
        CONFIRM=$(ask_confirm \
            "$(i18n_template "$(msg_text MSG_PRIVILEGED_REMOVE_CONFIRM "Removing {USER} from '{GROUP}' removes privileged system access. Continue?")" \
                USER="$TARGET_USER" GROUP="$SELECTED_GROUP")" remove \
            "$(msg_text ACTION_REMOVE 'Remove')")
        [ "$CONFIRM" = "remove" ] || exit 0
        ACTION="remove"
    else
        ACTION="remove"
    fi
else
    if [ "$SELECTED_GROUP" = "kayra-admin" ]; then
        CONFIRM=$(ask_confirm \
            "$(i18n_template "$(msg_text MSG_ADMIN_ADD_CONFIRM "Adding {USER} to the 'kayra-admin' group grants full Kayra administrator access. Continue?")" \
                USER="$TARGET_USER")" add \
            "$(msg_text ACTION_ADD 'Add')")
        [ "$CONFIRM" = "add" ] || exit 0
        ACTION="add"
    elif group_in_admin_list "$SELECTED_GROUP"; then
        CONFIRM=$(ask_confirm \
            "$(i18n_template "$(msg_text MSG_PRIVILEGED_ADD_CONFIRM "Adding {USER} to '{GROUP}' grants privileged system access. Continue?")" \
                USER="$TARGET_USER" GROUP="$SELECTED_GROUP")" add \
            "$(msg_text ACTION_ADD 'Add')")
        [ "$CONFIRM" = "add" ] || exit 0
        ACTION="add"
    else
        ACTION="add"
    fi
fi

log INFO "Changing group $SELECTED_GROUP for user $TARGET_USER (action $ACTION)"

case "$ACTION" in
    add)
        if ! groups_add "$TARGET_USER" "$SELECTED_GROUP"; then
            manager_unavailable
            exit 1
        fi
        ;;
    remove)
        if ! groups_remove "$TARGET_USER" "$SELECTED_GROUP"; then
            manager_unavailable
            exit 1
        fi
        ;;
    remove-admin)
        if ! groups_remove_admin "$TARGET_USER"; then
            manager_unavailable
            exit 1
        fi
        ;;
esac

if ! groups_result_ok; then
    CODE=$("${GROUPS_JQ:-jq}" -r '.code // 0' <<<"$GROUPS_RES" 2>/dev/null || echo 0)
    if [ "$CODE" = "7" ]; then
        log WARN "The last Kayra administrator can not be removed: $TARGET_USER"
        notify_warn "${MSG[TITLE]}" \
            "$(msg_text MSG_LAST_ADMIN 'The last Kayra administrator cannot be removed.')"
    else
        log WARN "Failed to change group $SELECTED_GROUP for user $TARGET_USER (code $CODE)"
        notify_error "${MSG[TITLE]}" \
            "$(i18n_template "$(msg_text MSG_GROUP_UPDATE_FAILED "Could not change group '{GROUP}' for '{USER}'.")" \
                USER="$TARGET_USER" GROUP="$SELECTED_GROUP")"
    fi
    exit 1
fi

NEXT_LOGIN="$(msg_text MSG_NEXT_LOGIN "The change takes effect at the user's next login.")"

case "$(terminal_event)" in
    added)
        log INFO "User $TARGET_USER added to group $SELECTED_GROUP"
        notify_ok "${MSG[TITLE]}" \
            "$(i18n_template "$(msg_text MSG_GROUP_ADDED "{USER} added to '{GROUP}' group.")" \
                USER="$TARGET_USER" GROUP="$SELECTED_GROUP") $NEXT_LOGIN"
        ;;
    removed)
        log INFO "User $TARGET_USER removed from group $SELECTED_GROUP"
        notify_ok "${MSG[TITLE]}" \
            "$(i18n_template "$(msg_text MSG_GROUP_REMOVED "{USER} removed from '{GROUP}' group.")" \
                USER="$TARGET_USER" GROUP="$SELECTED_GROUP") $NEXT_LOGIN"
        ;;
    unchanged)
        log INFO "No group change for user $TARGET_USER and group $SELECTED_GROUP"
        notify_info "${MSG[TITLE]}" \
            "$(i18n_template "$(msg_text MSG_GROUP_UNCHANGED "No change: '{GROUP}' membership for {USER} is already as requested.")" \
                USER="$TARGET_USER" GROUP="$SELECTED_GROUP")"
        ;;
    *)
        log INFO "Group change completed for user $TARGET_USER and group $SELECTED_GROUP"
        if [ "$ACTION" = "add" ]; then
            notify_ok "${MSG[TITLE]}" \
                "$(i18n_template "$(msg_text MSG_GROUP_ADDED "{USER} added to '{GROUP}' group.")" \
                    USER="$TARGET_USER" GROUP="$SELECTED_GROUP") $NEXT_LOGIN"
        else
            notify_ok "${MSG[TITLE]}" \
                "$(i18n_template "$(msg_text MSG_GROUP_REMOVED "{USER} removed from '{GROUP}' group.")" \
                    USER="$TARGET_USER" GROUP="$SELECTED_GROUP") $NEXT_LOGIN"
        fi
        ;;
esac
