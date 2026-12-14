#!/bin/bash
#
# kayra-check-conf-files.sh - validate the kayra-base conf_files policy.
#
# Every conf_files path must exist in the rootfs tree and must not also be
# managed by the package INSTALL script. Files that are package defaults
# (/etc/default/kayra.conf, /etc/skel, /etc/sv, /etc/runit) must not be marked
# as conf_files.
#
# Usage: kayra-check-conf-files.sh
#
# Used libraries: none.
# Used commands: bash, grep, printf
#

export LC_ALL=C.UTF-8
set -uo pipefail

REPO_ROOT=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
TEMPLATE=$REPO_ROOT/packaging/xbps/kayra-base/template
INSTALL=$REPO_ROOT/packaging/xbps/kayra-base/INSTALL
ROOTFS=$REPO_ROOT/kayra-os/rootfs

[ -r "$TEMPLATE" ] || {
	printf 'kayra-check-conf-files: missing %s\n' "$TEMPLATE" >&2
	exit 1
}

conf_files=$(
	# shellcheck disable=SC1090,SC1091 # template is a controlled local file.
	. "$TEMPLATE"
	# shellcheck disable=SC2086 # intentional word splitting of conf_files.
	printf '%s\n' $conf_files
)

[ -n "$conf_files" ] || {
	printf 'kayra-check-conf-files: conf_files is empty\n' >&2
	exit 1
}

status=0
count=0
for path in $conf_files; do
	count=$((count + 1))
	rel=${path#/}
	if [ ! -e "$ROOTFS$path" ]; then
		printf 'missing in rootfs: %s\n' "$path" >&2
		status=1
	fi
	if grep -qF "$rel" "$INSTALL" 2>/dev/null; then
		printf 'managed by both conf_files and INSTALL: %s\n' "$path" >&2
		status=1
	fi
	case "$path" in
		/etc/default/kayra.conf|/etc/skel|/etc/skel/*|/etc/sv|/etc/sv/*|/etc/runit|/etc/runit/*)
			printf 'must not be a conf_file: %s\n' "$path" >&2
			status=1
			;;
	esac
done

if [ "$status" -ne 0 ]; then
	exit 1
fi

printf 'kayra-check-conf-files: %s conf_files entries valid\n' "$count"
