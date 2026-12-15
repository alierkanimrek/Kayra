#!/bin/bash
#
# kayra-check-paths.sh - reject stale /usr/local paths in the Kayra tree.
#
# Kayra files are packaged under /usr. The only allowed /usr/local references
# are the historical distribution analysis document and the two migration
# helpers that must know the old paths.
#
# Usage: kayra-check-paths.sh
#
# Used libraries: none.
# Used commands: grep, printf
#

export LC_ALL=C.UTF-8
set -u

REPO_ROOT=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
cd "$REPO_ROOT" || exit 1

pattern='/usr/local/(bin|lib/kayra|libexec|share/kayra)'
allow='^(docs/distribution-analysis\.md|kayra-os/rootfs/usr/bin/kayra-migrate-usr-local|utils/kayra-deploy|utils/kayra-check-paths\.sh):'

matches=$(grep -rInE "$pattern" \
    kayra-os/rootfs utils packaging tests \
    README.md CONTRIBUTING.md docs .opencode/agents 2>/dev/null |
    grep -vE "$allow" || true)

if [ -n "$matches" ]; then
    printf 'kayra-check-paths: stale /usr/local paths found:\n%s\n' "$matches" >&2
    printf 'Kayra files must live under /usr; update the paths above.\n' >&2
    exit 1
fi

printf 'kayra-check-paths: no stale /usr/local paths\n'
exit 0
