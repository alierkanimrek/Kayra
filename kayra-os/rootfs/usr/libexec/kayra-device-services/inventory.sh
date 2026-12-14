#!/bin/bash
#
# inventory.sh - inventory refresh and read helpers for kayra-device-services.
#
# The service keeps a runtime snapshot in /run/kayra-device-services/
# inventory.json (0644 root:root). User tools may read it, but they can also
# build their own cache with the same device-inventory.sh library.
#
# Used commands: mktemp, jq, chmod, chown, mv, cat, date
#

inventory_refresh() {
    local tmp version

    mkdir -p "$RUN_DIR" 2>/dev/null || return 1
    tmp=$(mktemp "$RUN_DIR/.inventory.XXXXXX") || return 1

    if ! inv_all_json > "$tmp" 2>/dev/null; then
        rm -f "$tmp"
        return 1
    fi

    version=$(date +%s)
    if ! jq --argjson version "$version" '. + {version: $version}' \
        "$tmp" > "$tmp.new" 2>/dev/null; then
        rm -f "$tmp" "$tmp.new"
        return 1
    fi
    mv -f "$tmp.new" "$tmp" || { rm -f "$tmp" "$tmp.new"; return 1; }
    chmod 0644 "$tmp" 2>/dev/null || true
    chown root:root "$tmp" 2>/dev/null || true
    mv -f "$tmp" "$INVENTORY_FILE" || { rm -f "$tmp"; return 1; }
}

inventory_get() {
    if [ -s "$INVENTORY_FILE" ]; then
        cat "$INVENTORY_FILE"
        return 0
    fi
    inventory_refresh || return 1
    cat "$INVENTORY_FILE"
}

inventory_version() {
    if [ -r "$INVENTORY_FILE" ]; then
        jq -r '.version // 0' "$INVENTORY_FILE" 2>/dev/null
    else
        printf '0\n'
    fi
}
