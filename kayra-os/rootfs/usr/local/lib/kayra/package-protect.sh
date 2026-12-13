#!/usr/bin/env bash
#
# package-protect.sh - protected package list helper (source it; do not
#                      execute it).
#
# The list contains the curated packages that the Kayra software manager
# treats as system packages. The software manager keeps them visible in the
# package list; only the removal flow asks for a second confirmation after the
# normal removal confirmation. The package service does not enforce the list.
#
# API
#   package_protect_ready
#       Return 0 when the protected package file is readable.
#   package_protected_names
#       Print the normalized package names, one per line.
#   package_is_protected <pkg>
#       Return 0 when the package is in the list.
#   package_protected_subset <pkg> [pkg...]
#       Print the protected packages from the arguments, one per line.
#
# GLOBALS
#   PROTECTED_PACKAGES_FILE
#       Protected package list. Default:
#       /usr/local/share/kayra/data/protected-packages.txt
#
# Used commands: awk, sort
#

export LC_ALL=C.UTF-8

PROTECTED_PACKAGES_FILE=${PROTECTED_PACKAGES_FILE:-/usr/local/share/kayra/data/protected-packages.txt}

package_protect_ready() {
    [[ -r "$PROTECTED_PACKAGES_FILE" ]]
}

package_protected_names() {
    package_protect_ready || return 1

    awk '
        {
            sub(/#.*/, "")
            gsub(/\r/, "")
            gsub(/^[[:space:]]+/, "")
            gsub(/[[:space:]]+$/, "")
            if ($0 != "") print $0
        }
    ' "$PROTECTED_PACKAGES_FILE" | sort -u
}

package_is_protected() {  # package_is_protected <pkg>
    local pkg=${1:-}

    [[ -n "$pkg" ]] || return 1
    package_protect_ready || return 1

    awk -v pkg="$pkg" '
        {
            sub(/#.*/, "")
            gsub(/\r/, "")
            gsub(/^[[:space:]]+/, "")
            gsub(/[[:space:]]+$/, "")
        }
        $0 == pkg { found = 1; exit }
        END { exit !found }
    ' "$PROTECTED_PACKAGES_FILE"
}

package_protected_subset() {
    local pkg

    for pkg in "$@"; do
        [[ -n "$pkg" ]] || continue
        if package_is_protected "$pkg"; then
            printf '%s\n' "$pkg"
        fi
    done
}
