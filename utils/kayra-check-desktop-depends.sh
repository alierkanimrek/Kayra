#!/bin/bash
#
# kayra-check-desktop-depends.sh - compare kayra-desktop depends with packages.txt.
#
# kayra-desktop is a meta package: its run_depends must be kayra-base plus
# every package in kayra-os/packages.txt (comments and duplicates removed).
# The package must already be present in the local repository.
#
# Usage: kayra-check-desktop-depends.sh
#
# Used libraries: none.
# Used commands: grep, sed, sort, tr, comm, printf, xbps-query
#

export LC_ALL=C.UTF-8
set -uo pipefail

REPO_ROOT=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
PACKAGES_FILE=$REPO_ROOT/kayra-os/packages.txt
REPO=${KAYRA_DESKTOP_REPO:-/var/lib/kayra/xbps/hostdir/binpkgs/kayra}

[ -r "$PACKAGES_FILE" ] || {
	printf 'kayra-check-desktop-depends: missing %s\n' "$PACKAGES_FILE" >&2
	exit 1
}

expected=$({
	printf '%s\n' kayra-base kayra-repo
	grep -vE '^[[:space:]]*(#|$)' "$PACKAGES_FILE"
} | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' |
	grep -vE '^$|^kayra-desktop$' |
	LC_ALL=C sort -u)

actual=$(xbps-query --repository="$REPO" -R -p run_depends kayra-desktop 2>/dev/null |
	sed 's/>=.*//; s/^[[:space:]]*//; s/[[:space:]]*$//' |
	grep -vE '^$' | LC_ALL=C sort -u)

if [ -z "$actual" ]; then
	printf 'kayra-check-desktop-depends: kayra-desktop is not in %s\n' "$REPO" >&2
	exit 1
fi

missing=$(comm -23 <(printf '%s\n' "$expected") <(printf '%s\n' "$actual"))
extra=$(comm -13 <(printf '%s\n' "$expected") <(printf '%s\n' "$actual"))

if [ -n "$missing" ] || [ -n "$extra" ]; then
	[ -z "$missing" ] || {
		printf 'kayra-desktop: missing dependencies:\n'
		printf '%s\n' "$missing" | sed 's/^/  - /'
	}
	[ -z "$extra" ] || {
		printf 'kayra-desktop: unexpected dependencies:\n'
		printf '%s\n' "$extra" | sed 's/^/  - /'
	}
	exit 1
fi

printf 'kayra-check-desktop-depends: %s packages match packages.txt\n' \
	"$(printf '%s\n' "$expected" | wc -l)"
exit 0
