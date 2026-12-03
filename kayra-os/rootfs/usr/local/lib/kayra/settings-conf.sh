#!/bin/bash
#
# settings-conf.sh - Kayra OS settings file helper (source it; do not execute).
#
# Reads/writes the key=value settings in ~/.config/kayra/settings.conf.
#
# System settings use two files:
#   /etc/default/kayra.conf   shipped defaults, replaced on update
#   /etc/kayra/kayra.conf     administrator overrides, kept on update
# A key in the override file takes precedence over the same key in the
# defaults file. A value replaces the default completely; lists are not
# merged. Remove the key from the override file to return to the default.
# The files are data, not shell scripts: one key="value" per line, no inline
# comments and no command substitution.
#
# Usage in a script:
#   source /usr/local/lib/kayra/settings-conf.sh
#   conf_get  key            # prints the value from the user settings file
#   conf_set  key "value"    # rewrites the key line as key="value"
#   conf_wait_change [secs]  # blocks until settings.conf changes or timeout
#   system_conf_get key      # prints the value from the system settings
#   system_conf_set_many key=value [key=value ...]
#                            # writes keys to /etc/kayra/kayra.conf (root only)
#   system_conf_unset_many key [key ...]
#                            # removes keys from /etc/kayra/kayra.conf (root only)
#
# system_conf_get() returns 0 when the key was found, 1 when it was not and
# 2 for an invalid key. system_conf_set_many() and system_conf_unset_many()
# validate every argument before writing; on any error nothing is written.
# They return 0 on success, 1 on invalid input, 2 when not run as root and
# 3 on a write error. Concurrent writers are not serialized: the last complete
# write wins. The files are replaced atomically, so readers never see a
# partially written file.
#
# Examples:
#   system_conf_get required_groups
#   system_conf_set_many required_groups="users network audio video" \
#       protected_services="dbus greetd polkitd kayra-system-services"
#   system_conf_unset_many auto_suspend_battery_minutes
#
# Note: conf_set needs the file to already exist; create it first.

# Path of the settings file. $HOME may be unset in a root service context where
# only the system wide files (system_conf_get) are used; the empty default
# keeps "set -u" happy and conf_get never reads the file in that case.
CONFIG_FILE="${HOME:-}/.config/kayra/settings.conf"

# Path of the system wide defaults file (root owned, world readable). It is
# shipped with Kayra OS and replaced on update, so it must not be edited.
SYSTEM_DEFAULTS_FILE="/etc/default/kayra.conf"

# Path of the administrator override file. It is created once and kept across
# updates; only keys that differ from the defaults belong here.
SYSTEM_OVERRIDE_FILE="/etc/kayra/kayra.conf"

# Deprecated alias kept for scripts that still refer to the old name.
SYSTEM_CONFIG_FILE="$SYSTEM_DEFAULTS_FILE"

# Prints the value of the given key
conf_get() {
    local key="$1"
    if [ -f "$CONFIG_FILE" ]; then
        grep "^${key}=" "$CONFIG_FILE" | cut -d'=' -f2- | sed 's/^"//;s/"$//'
    fi
}

# _system_conf_value <file> <key>
# Prints the value of the given key from one system settings file.
# Returns 0 when the key exists (an empty value is still a hit), 1 otherwise.
_system_conf_value() {
    local file="$1" key="$2" line
    [ -r "$file" ] || return 1
    line=$(grep -m1 "^${key}=" "$file" 2>/dev/null) || return 1
    printf '%s\n' "${line#*=}" | sed 's/^"//;s/"$//'
}

# Prints the value of the given key from the system settings.
# The administrator override takes precedence over the shipped defaults.
# Prints nothing when the key is missing from both files.
system_conf_get() {
    local key="${1:-}"
    [[ $key =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || return 2
    _system_conf_value "$SYSTEM_OVERRIDE_FILE" "$key" && return 0
    _system_conf_value "$SYSTEM_DEFAULTS_FILE" "$key"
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

# system_conf_set_many key=value [key=value ...]
# Writes one or more keys to the administrator override file. Every argument is
# validated first; a bad argument leaves the file untouched. A value replaces
# the default completely, so write the whole new value. Use key= for an empty
# value. Double quotes, CR and LF are rejected in values; tabs and the usual
# text characters are allowed.
system_conf_set_many() {
    local arg key value i
    local -a keys=() values=()
    local dir src updates out

    if (( EUID != 0 )); then
        printf 'system_conf_set_many: must be run as root\n' >&2
        return 2
    fi
    if (( $# == 0 )); then
        printf 'system_conf_set_many: usage: system_conf_set_many key=value [key=value ...]\n' >&2
        return 1
    fi

    # Validate every argument before touching the file.
    for arg in "$@"; do
        if [[ $arg != *=* ]]; then
            printf 'system_conf_set_many: expected key=value, got: %s\n' "$arg" >&2
            return 1
        fi

        key=${arg%%=*}
        value=${arg#*=}

        if [[ ! $key =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]]; then
            printf 'system_conf_set_many: invalid key: %s\n' "$key" >&2
            return 1
        fi
        if [[ $value == *'"'* ]]; then
            printf 'system_conf_set_many: value for %s must not contain a double quote\n' "$key" >&2
            return 1
        fi
        case "$value" in
            *$'\n'*|*$'\r'*)
                printf 'system_conf_set_many: value for %s must be a single line\n' "$key" >&2
                return 1
                ;;
        esac

        keys+=("$key")
        values+=("$value")
    done

    (
        dir=$(dirname -- "$SYSTEM_OVERRIDE_FILE")

        if [[ ! -d $dir ]]; then
            mkdir -m 0755 -p -- "$dir" || {
                printf 'system_conf_set_many: cannot create %s\n' "$dir" >&2
                exit 3
            }
        fi

        src=$(mktemp "$dir/.kayra.conf.XXXXXX") || {
            printf 'system_conf_set_many: cannot create a temporary file in %s\n' "$dir" >&2
            exit 3
        }
        updates=$(mktemp "$dir/.kayra-updates.XXXXXX") || {
            rm -f -- "$src"
            printf 'system_conf_set_many: cannot create a temporary file in %s\n' "$dir" >&2
            exit 3
        }
        out=$(mktemp "$dir/.kayra.conf.XXXXXX") || {
            rm -f -- "$src" "$updates"
            printf 'system_conf_set_many: cannot create a temporary file in %s\n' "$dir" >&2
            exit 3
        }
        trap 'rm -f -- "$src" "$updates" "$out"' EXIT

        # The updates file holds one key line followed by one value line per
        # argument. This avoids delimiter guessing for values with spaces.
        for ((i = 0; i < ${#keys[@]}; i++)); do
            printf '%s\n%s\n' "${keys[i]}" "${values[i]}" >>"$updates"
        done

        if [[ -f $SYSTEM_OVERRIDE_FILE ]]; then
            cp -- "$SYSTEM_OVERRIDE_FILE" "$src" || {
                printf 'system_conf_set_many: cannot read %s\n' "$SYSTEM_OVERRIDE_FILE" >&2
                exit 3
            }
        else
            printf '%s\n' \
                '# Kayra OS administrator overrides.' \
                '# Written by system_conf_set_many(); see /etc/default/kayra.conf for defaults.' \
                >"$src" || exit 3
        fi

        # Replace the first active line of each key, drop later duplicates and
        # append keys that are not in the file yet. Values are inserted with
        # awk string concatenation, so &, / and \ need no escaping.
        awk '
            NR == FNR {
                key = $0
                if ((getline value) <= 0)
                    value = ""
                val[key] = value
                order[++n] = key
                next
            }
            {
                eq = index($0, "=")
                if (eq > 0) {
                    key = substr($0, 1, eq - 1)
                    if (key in val) {
                        if (!(key in seen)) {
                            print key "=\"" val[key] "\""
                            seen[key] = 1
                        }
                        next
                    }
                }
                print
            }
            END {
                for (i = 1; i <= n; i++) {
                    key = order[i]
                    if (!(key in seen)) {
                        print key "=\"" val[key] "\""
                        seen[key] = 1
                    }
                }
            }
        ' "$updates" "$src" >"$out" || {
            printf 'system_conf_set_many: cannot update %s\n' "$SYSTEM_OVERRIDE_FILE" >&2
            exit 3
        }

        chmod 0644 "$out" || exit 3
        chown root:root "$out" || exit 3
        mv -f -- "$out" "$SYSTEM_OVERRIDE_FILE" || {
            printf 'system_conf_set_many: cannot replace %s\n' "$SYSTEM_OVERRIDE_FILE" >&2
            exit 3
        }
    )
}

# system_conf_unset_many key [key ...]
# Removes the given keys from the administrator override file. Only keys that
# differ from the defaults belong there, so removing a key returns it to the
# shipped default. Every argument is validated before the file is touched.
# Returns 0 on success, 1 on invalid input, 2 when not run as root and 3 on a
# write error.
system_conf_unset_many() {
    local arg key
    local -a keys=()
    local dir src keyfile out

    if (( EUID != 0 )); then
        printf 'system_conf_unset_many: must be run as root\n' >&2
        return 2
    fi
    if (( $# == 0 )); then
        printf 'system_conf_unset_many: usage: system_conf_unset_many key [key ...]\n' >&2
        return 1
    fi

    for arg in "$@"; do
        key=$arg
        if [[ ! $key =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]]; then
            printf 'system_conf_unset_many: invalid key: %s\n' "$key" >&2
            return 1
        fi
        keys+=("$key")
    done

    # Nothing to remove when there is no override file.
    [[ -f $SYSTEM_OVERRIDE_FILE ]] || return 0

    (
        dir=$(dirname -- "$SYSTEM_OVERRIDE_FILE")
        src=$(mktemp "$dir/.kayra.conf.XXXXXX") || {
            printf 'system_conf_unset_many: cannot create a temporary file in %s\n' "$dir" >&2
            exit 3
        }
        keyfile=$(mktemp "$dir/.kayra-unset.XXXXXX") || {
            rm -f -- "$src"
            printf 'system_conf_unset_many: cannot create a temporary file in %s\n' "$dir" >&2
            exit 3
        }
        out=$(mktemp "$dir/.kayra.conf.XXXXXX") || {
            rm -f -- "$src" "$keyfile"
            printf 'system_conf_unset_many: cannot create a temporary file in %s\n' "$dir" >&2
            exit 3
        }
        trap 'rm -f -- "$src" "$keyfile" "$out"' EXIT

        printf '%s\n' "${keys[@]}" >"$keyfile" || exit 3
        cp -- "$SYSTEM_OVERRIDE_FILE" "$src" || {
            printf 'system_conf_unset_many: cannot read %s\n' "$SYSTEM_OVERRIDE_FILE" >&2
            exit 3
        }

        # Drop every active line whose key is in the unset list. Comments and
        # unrelated keys are kept unchanged.
        awk '
            NR == FNR {
                drop[$0] = 1
                next
            }
            {
                eq = index($0, "=")
                if (eq > 0) {
                    key = substr($0, 1, eq - 1)
                    if (key in drop)
                        next
                }
                print
            }
        ' "$keyfile" "$src" >"$out" || {
            printf 'system_conf_unset_many: cannot update %s\n' "$SYSTEM_OVERRIDE_FILE" >&2
            exit 3
        }

        if cmp -s -- "$out" "$src"; then
            exit 0
        fi

        chmod 0644 "$out" || exit 3
        chown root:root "$out" || exit 3
        mv -f -- "$out" "$SYSTEM_OVERRIDE_FILE" || {
            printf 'system_conf_unset_many: cannot replace %s\n' "$SYSTEM_OVERRIDE_FILE" >&2
            exit 3
        }
    )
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
