#!/bin/bash
#
# kayra-check-translations.sh - compare the language catalogs with en.sh.
#
# Every file in the language directory must define the same associative array
# keys as the English reference file. The check prints missing and extra
# "array.key" entries and duplicate keys, and exits non-zero when a catalog is
# incomplete. It is meant for CI and local pre-commit checks.
#
# Usage: kayra-check-translations.sh
#
# Used libraries: none.
# Used commands: awk, basename, comm, printf, sed, sort, uniq
#

export LC_ALL=C.UTF-8
set -u

LANG_DIR=${LANG_DIR:-/usr/local/share/kayra/lang}
REFERENCE=${REFERENCE:-en.sh}

[ -d "$LANG_DIR" ] || {
    printf 'kayra-check-translations: no language directory: %s\n' "$LANG_DIR" >&2
    exit 1
}
[ -r "$LANG_DIR/$REFERENCE" ] || {
    printf 'kayra-check-translations: missing reference file: %s/%s\n' \
        "$LANG_DIR" "$REFERENCE" >&2
    exit 1
}

# Prints one "array.key" entry per line, sorted.
extract_keys() {
    awk '
        /^[[:space:]]*declare[[:space:]]+-A[[:space:]]+[A-Za-z0-9_]+/ {
            name = $0
            sub(/^.*declare[[:space:]]+-A[[:space:]]+/, "", name)
            sub(/=.*/, "", name)
            next
        }
        /^[[:space:]]*\)/ { name = ""; next }
        name != "" {
            line = $0
            if (match(line, /^[[:space:]]*\[[A-Za-z0-9_]+\]=/)) {
                sub(/^[[:space:]]*\[/, "", line)
                sub(/\]=.*/, "", line)
                print name "." line
            }
        }
    ' "$1" | sort
}

check_duplicates() {
    local file=$1 duplicates

    duplicates=$(extract_keys "$file" | uniq -d)
    [ -z "$duplicates" ] || {
        printf '%s: duplicate keys:\n' "$(basename "$file")"
        printf '%s\n' "$duplicates" | sed 's/^/  - /'
        return 1
    }
}

REFERENCE_KEYS="$LANG_DIR/$REFERENCE"
status=0

check_duplicates "$REFERENCE_KEYS" || status=1

for file in "$LANG_DIR"/*.sh; do
    [ "$(basename "$file")" = "$REFERENCE" ] && continue

    check_duplicates "$file" || status=1

    missing=$(comm -23 \
        <(extract_keys "$REFERENCE_KEYS") \
        <(extract_keys "$file"))
    extra=$(comm -13 \
        <(extract_keys "$REFERENCE_KEYS") \
        <(extract_keys "$file"))

    if [ -n "$missing" ]; then
        printf '%s: missing %s key(s):\n' \
            "$(basename "$file")" "$(printf '%s\n' "$missing" | wc -l)"
        printf '%s\n' "$missing" | sed 's/^/  - /'
        status=1
    fi
    if [ -n "$extra" ]; then
        printf '%s: extra %s key(s):\n' \
            "$(basename "$file")" "$(printf '%s\n' "$extra" | wc -l)"
        printf '%s\n' "$extra" | sed 's/^/  - /'
        status=1
    fi
done

if [ "$status" -eq 0 ]; then
    printf 'kayra-check-translations: catalogs are in sync\n'
fi
exit "$status"
