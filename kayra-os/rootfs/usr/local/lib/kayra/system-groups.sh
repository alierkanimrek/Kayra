#!/usr/bin/env bash
#
# system-groups.sh - canonical privileged group list for Kayra account creation
#                    (source it; do not execute).
#
# Administrator accounts and the first-run installation user receive the
# groups in required_groups plus KAYRA_ADMIN_GROUPS. Normal accounts receive
# required_groups minus KAYRA_ADMIN_GROUPS. This keeps the automatic group
# policy in one place and makes the administrator account match the first-run
# user.
#
# Keep desktop and device groups (for example gamemode, network, audio) in
# required_groups, not here. Only add a group here when normal users must not
# receive it automatically.
#
# Usage:
#   source /usr/local/lib/kayra/system-groups.sh
#   printf '%s\n' "${KAYRA_ADMIN_GROUPS[@]}"
#
# Used by: kayra-group-services/handler.sh, kayra-first-run-groups.sh
#

KAYRA_ADMIN_GROUPS=(
    kayra-admin
    wheel
    disk
    storage
    input
    usbmon
    socklog
)
