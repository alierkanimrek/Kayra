#!/bin/bash
#
# settings-conf.sh - Kayra OS settings file helper (source it; do not execute).
#
# Reads/writes the key=value settings in ~/.config/kayra/settings.conf.
#
# Usage in a script:
#   source /usr/local/lib/kayra/settings-conf.sh
#   conf_get  key            # prints the value (without quotes)
#   conf_set  key "value"    # rewrites the key line as key="value"
#   conf_wait_change [secs]  # blocks until settings.conf changes or timeout
#   system_conf_get key      # prints the value from /etc/default/kayra.conf
#
# Note: conf_set needs the file to already exist; create it first.

# Path of the settings file. $HOME may be unset in a root service context where
# only the system wide file (system_conf_get) is used; the empty default keeps
# "set -u" happy and conf_get never reads the file in that case.
CONFIG_FILE="${HOME:-}/.config/kayra/settings.conf"

# Path of the system wide defaults file (root owned, world readable). It holds
# system settings such as required_groups, not user preferences.
SYSTEM_CONFIG_FILE="/etc/default/kayra.conf"

# Prints the value of the given key
conf_get() {
    local key="$1"
    if [ -f "$CONFIG_FILE" ]; then
        grep "^${key}=" "$CONFIG_FILE" | cut -d'=' -f2- | sed 's/^"//;s/"$//'
    fi
}

# Prints the value of the given key from the system wide defaults file.
# Prints nothing when the file or the key is missing.
system_conf_get() {
    local key="$1"
    if [ -f "$SYSTEM_CONFIG_FILE" ]; then
        grep "^${key}=" "$SYSTEM_CONFIG_FILE" | cut -d'=' -f2- | sed 's/^"//;s/"$//'
    fi
}

# Updates the value of the given key
conf_set() {
    local key="$1"
    local value="$2"
    local esc
    # Values come from user input and must stay on one line: a newline would
    # inject an extra key=value line into the settings file.
    value=${value//$'\r'/}
    value=${value//$'\n'/}
    if [ -f "$CONFIG_FILE" ]; then
        esc=$(printf '%s' "$value" | sed -e 's/[\/&\\]/\\&/g')
        if grep -q "^${key}=" "$CONFIG_FILE"; then
            sed -i "s/^${key}=.*/${key}=\"${esc}\"/" "$CONFIG_FILE"
        else
            printf '%s="%s"\n' "$key" "$value" >> "$CONFIG_FILE"
        fi
    fi
}

# Blocks until the settings file changes, or until <seconds> pass.
# Returns 0 when the file changed, 1 on timeout (and when inotifywait is
# missing, where it simply sleeps). The directory is watched, not the file,
# because editors (sed -i) replace the file with a rename. Monitor mode is used
# so that a quick "create temp file, rename over" sequence is not missed.
#
# Typical use, to react to changes without busy waiting:
#   while :; do
#       value=$(conf_get key)
#       ... do something ...
#       conf_wait_change 5 || true
#   done
conf_wait_change() {
    local timeout="${1:-5}"
    local dir base line remaining deadline rc=1

    dir="$(dirname "$CONFIG_FILE")"
    base="$(basename "$CONFIG_FILE")"

    command -v inotifywait >/dev/null 2>&1 || { sleep "$timeout"; return 1; }

    coproc CONF_WATCH {
        exec inotifywait -m -q -e close_write,create,moved_to,moved_from \
            --format '%f' "$dir" 2>/dev/null
    }
    local fd="${CONF_WATCH[0]}" wpid="$CONF_WATCH_PID"

    deadline=$(( $(date +%s) + timeout ))
    while :; do
        remaining=$(( deadline - $(date +%s) ))
        (( remaining <= 0 )) && break
        if IFS= read -r -t "$remaining" line <&"$fd"; then
            [[ "$line" == "$base" ]] && { rc=0; break; }
        else
            break
        fi
    done

    kill "$wpid" 2>/dev/null
    wait "$wpid" 2>/dev/null
    return "$rc"
}
