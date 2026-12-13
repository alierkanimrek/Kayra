#!/usr/bin/env bash
#
# kayra-env-settings.sh - Manage the per-user environment variables.
#
# The variables are stored as JSON in ~/.config/kayra/env.json. A shell file,
# ~/.config/kayra/env.sh, is generated from it and sourced by ~/.profile, so
# the values are available to the graphical session and to login shells.
# Only the marked block below is added to ~/.profile; the rest of the file is
# left untouched:
#
#   # >>> kayra-env >>>
#   if [ -r "$HOME/.config/kayra/env.sh" ]; then . "$HOME/.config/kayra/env.sh"; fi
#   # <<< kayra-env <<<
#
# The defaults for new users are shipped in /etc/skel as
# .config/kayra/env.json and .config/kayra/env.sh. The generated shell file
# keeps $HOME and ${HOME} as runtime expansions; every other character is
# escaped for a POSIX sh double-quoted string. A literal "$HOME" text is not
# supported. Names such as $HOMEMADE or $HOME_DIR stay literal because only
# the exact $HOME token expands. Values containing "!" use single-quoted
# segments so interactive bash history expansion cannot change them.
#
# A catalog of common developer variables is shipped in
# /usr/local/share/kayra/data/env-catalog.json. The catalog contains names,
# categories and a secret flag, never values. It is used by the suggested
# variables menu and by the value assignment mode.
#
# Changes take effect at the next login. Values are never written to the log.
#
# Usage:
#   kayra-env-settings.sh [fuzzel parameters...]
#   kayra-env-settings.sh --value VALUE [--allow-empty]
#       Open the assignment menu with VALUE supplied by another program. The
#       user selects a variable from the catalog, an existing variable or a
#       manually entered name. VALUE is never shown in the menu.
#   kayra-env-settings.sh --value-stdin [--allow-empty]
#       Read VALUE from standard input, then open the assignment menu. This is
#       the preferred form for secrets because the value is not in the process
#       argument list.
#   kayra-env-settings.sh --check    verify env.sh matches env.json (no write)
#   kayra-env-settings.sh --set NAME VALUE
#       Store one variable without opening a menu. Intended for scripts that
#       migrate or adapt a value; nothing is notified. Invalid names and values
#       are reported on standard error.
#   kayra-env-settings.sh --set-stdin NAME
#       Read the value from standard input, then store it. Keeps the value out
#       of the process argument list.
#   kayra-env-settings.sh --unset NAME
#       Remove one variable. Removing a missing variable succeeds.
#   kayra-env-settings.sh --help
#
# Used commands: fuzzel, pkill, jq, awk, mktemp, chmod, stat, sh, swaymsg,
#                dbus-update-activation-environment, flock, cat
# Used libraries: i18n.sh, klog.sh, notify.sh
#
set -uo pipefail
export LC_ALL=C.UTF-8

source /usr/local/lib/kayra/i18n.sh
declare -n MSG=i18n_ENV_SETTINGS

source /usr/local/lib/kayra/klog.sh
source /usr/local/lib/kayra/notify.sh
source /usr/local/lib/kayra/kayra-lib.sh

CONFIG_DIR="$HOME/.config/kayra"
ENV_FILE="$CONFIG_DIR/env.json"
ENV_SHELL="$CONFIG_DIR/env.sh"
ENV_LOCK="$CONFIG_DIR/.env.lock"
PROFILE="$HOME/.profile"
CATALOG_FILE=/usr/local/share/kayra/data/env-catalog.json
BLOCK_BEGIN="# >>> kayra-env >>>"
BLOCK_END="# <<< kayra-env <<<"
SOURCE_LINE='if [ -r "$HOME/.config/kayra/env.sh" ]; then . "$HOME/.config/kayra/env.sh"; fi'
MAX_NAME_LENGTH=128
MAX_VALUE_LENGTH=4096

readonly CONFIG_DIR ENV_FILE ENV_SHELL ENV_LOCK PROFILE CATALOG_FILE \
    BLOCK_BEGIN BLOCK_END SOURCE_LINE MAX_NAME_LENGTH MAX_VALUE_LENGTH

ICON_VAR=$(printf '%b' '\U000F0AE7')
ICON_ADD=$(printf '%b' '\U000F0415')
ICON_EDIT=$(printf '%b' '\U000F03EB')
ICON_DELETE=$(printf '%b' '\U000F01B4')
ICON_BACK=$(printf '%b' '\U000F004D')
ICON_CONFIRM=$(printf '%b' '\U000F012C')

FUZZEL_ARGS=()
MENU_RESULT=""
ASK_RESULT=""
ASK_CANCELLED=0
PENDING_VALUE=""
ALLOW_EMPTY=0
declare -A SECRET_VARS=()

show_short_menu() {
    local -a lines=("$@")
    local width out rc

    [[ ${#lines[@]} -gt 0 ]] || return 1
    width=$(menu_width "" 1 "${lines[@]}")

    pkill -x fuzzel 2>/dev/null || true
    out=$(printf '%s\n' "${lines[@]}" |
        fuzzel --dmenu --anchor=top-right --log-no-syslog \
            --minimal-lines --lines="${#lines[@]}" --width="$width" \
             "${FUZZEL_ARGS[@]}" 2>/dev/null)
    rc=$?

    if (( rc != 0 )) || [[ -z $out ]]; then
        MENU_RESULT=""
        return 1
    fi

    MENU_RESULT=$out
    return 0
}

show_search_menu() {
    local prompt=$1
    shift
    local -a lines=("$@")
    local width out rc

    [[ ${#lines[@]} -gt 0 ]] || return 1
    width=$(menu_width "$prompt" 1 "${lines[@]}")

    pkill -x fuzzel 2>/dev/null || true
    out=$(printf '%s\n' "${lines[@]}" |
        fuzzel --dmenu --anchor=top-right --log-no-syslog \
            --width="$width" --prompt="$prompt" "${FUZZEL_ARGS[@]}" 2>/dev/null)
    rc=$?

    if (( rc != 0 )) || [[ -z $out ]]; then
        MENU_RESULT=""
        return 1
    fi

    MENU_RESULT=$out
    return 0
}

# ask_text <prompt> [initial-value] [fill-width]
# Sets ASK_RESULT and ASK_CANCELLED. An empty answer is not a cancellation.
# The initial value is passed with --search and as the single dmenu entry, so
# it is editable input and not a non-editable placeholder. Long values are
# capped to the width of the focused output; the font size is never changed.
# fill-width=1 makes the input use the whole available width.
ask_text() {
    local prompt=$1
    local initial=${2:-}
    local fill_width=${3:-0}
    local -a args=(--dmenu --anchor=top-right --prompt="$prompt"
        --log-no-syslog --lines=0)
    local out rc width screen_px max_cols char_px

    width=$(printf '%s\n' "$prompt" "$initial" |
        KAYRA_MENU_MIN_WIDTH=40 menu_width_stdin "$prompt" 0)

    # A nominal monospace character width is enough for the window cap. The
    # configured font is not read and no font override is passed to Fuzzel.
    char_px=10
    screen_px=1280
    if command -v swaymsg >/dev/null 2>&1; then
        local geometry
        geometry=$(swaymsg -t get_outputs -r 2>/dev/null |
            jq -r '([.[] | select(.focused)][0] // .[0]) | .rect.width' 2>/dev/null)
        [[ $geometry =~ ^[0-9]+$ ]] && screen_px=$geometry
    fi

    # Keep a margin for the Fuzzel padding. Use only 80% of the calculated
    # columns, because the real glyph width may be larger than the nominal
    # character width.
    max_cols=$(awk -v w="$screen_px" -v c="$char_px" \
        'BEGIN { n = int(((w - 80) / c) * 0.8); if (n < 20) n = 20; print n }')

    if (( fill_width )) || (( width > max_cols )); then
        width=$max_cols
    fi

    args+=(--width="$width")
    [[ -n $initial ]] && args+=(--search="$initial")

    pkill -x fuzzel 2>/dev/null || true
    out=$(printf '%s\n' "$initial" | fuzzel "${args[@]}" "${FUZZEL_ARGS[@]}" 2>/dev/null)
    rc=$?

    ASK_RESULT=$out
    if (( rc != 0 )); then
        ASK_CANCELLED=1
    else
        ASK_CANCELLED=0
    fi
}

ensure_config_dir() {
    [[ -d $CONFIG_DIR ]] || mkdir -p -- "$CONFIG_DIR" || return 1
}

# catalog_valid <file>
# Validates the shipped suggestion catalog. The catalog only contains names,
# categories and a secret flag; it never stores values.
catalog_valid() {
    local file=$1

    jq -e '
        .version == 1 and
        (.vars | type == "array") and
        ([.vars[] |
            ((.name | type) == "string") and
            (.name | test("^[A-Za-z_][A-Za-z0-9_]*$")) and
            ((.name | length) <= 128) and
            ((.category | type) == "string") and
            (.category | test("^[A-Z][A-Z0-9_]*$")) and
            ((.secret | type) == "boolean")
        ] | all) and
        (([.vars[].name] | length) == ([.vars[].name] | unique | length))
    ' "$file" >/dev/null 2>&1
}

# load_catalog
# Fills SECRET_VARS with the names marked as secret. Returns 1 when the
# catalog is missing or invalid; callers keep working without suggestions.
load_catalog() {
    local name category secret

    SECRET_VARS=()
    [[ -r $CATALOG_FILE ]] || return 1
    catalog_valid "$CATALOG_FILE" || return 1

    while IFS=$'\t' read -r name category secret; do
        [[ -n $name ]] || continue
        (( secret == 1 )) && SECRET_VARS[$name]=1
    done < <(jq -r '.vars[] |
        [.name, .category, (if .secret then 1 else 0 end)] | @tsv' \
        "$CATALOG_FILE" 2>/dev/null)

    return 0
}

catalog_entries() {
    [[ -r $CATALOG_FILE ]] || return 0
    jq -r '.vars[] | [.name, .category] | @tsv' "$CATALOG_FILE" 2>/dev/null
}

# state_valid <file>
# Rejects malformed JSON, invalid names and values that the shell file cannot
# represent on a single line.
state_valid() {
    local file=$1

    jq -e '
        .version == 1 and
        (.vars | type == "object") and
        ([.vars | to_entries[] |
            ((.key | type) == "string") and
            (.key | test("^[A-Za-z_][A-Za-z0-9_]*$")) and
            ((.key | length) <= 128) and
            ((.value | type) == "string") and
            ((.value | test("[\\n\\r]")) | not) and
            ((.value | contains("\u0000")) | not) and
            ((.value | length) <= 4096)
        ] | all)
    ' "$file" >/dev/null 2>&1
}

# valid_name <name>
# Returns 0 when the name is usable, 2 for an invalid name and 3 for a name
# that is owned by the session.
valid_name() {
    local name=$1

    (( ${#name} <= MAX_NAME_LENGTH )) || return 2
    [[ $name =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || return 2

    case "$name" in
        LANG|LANGUAGE|LC_ALL|HOME|USER|LOGNAME|SHELL)
            return 3
            ;;
        DBUS_SESSION_BUS_ADDRESS|WAYLAND_DISPLAY|DISPLAY|SWAYSOCK|I3SOCK|XDG_*)
            return 3
            ;;
    esac

    return 0
}

# is_secret_name <name>
# Uses the catalog flag first, then a conservative name pattern. Secret values
# are masked in the menu; they are never written to the log.
is_secret_name() {
    local name=$1

    [[ -n ${SECRET_VARS[$name]:-} ]] && return 0
    case "$name" in
        *_API_KEY|*_TOKEN|*_SECRET|*_PASSWORD|*_PASS|*_ACCESS_KEY|*_PRIVATE_KEY)
            return 0
            ;;
    esac
    return 1
}

valid_value() {
    local value=$1

    (( ${#value} <= MAX_VALUE_LENGTH )) || return 1
    case "$value" in
        *$'\n'*|*$'\r'*) return 1 ;;
    esac
    return 0
}

var_exists() {
    local name=$1

    [[ -f $ENV_FILE ]] && jq -e --arg n "$name" '.vars | has($n)' \
        "$ENV_FILE" >/dev/null 2>&1
}

# profile_has_manual_definition <name>
# Returns 0 when ~/.profile defines the variable outside the Kayra block.
profile_has_manual_definition() {
    local name=$1

    [[ -f $PROFILE ]] || return 1
    awk -v begin="$BLOCK_BEGIN" -v end="$BLOCK_END" -v name="$name" '
        $0 == begin { skip = 1; next }
        $0 == end { skip = 0; next }
        !skip {
            line = $0
            sub(/^[[:space:]]*(export[[:space:]]+)?/, "", line)
            if (index(line, name "=") == 1) {
                found = 1
                exit
            }
        }
        END { exit (found ? 0 : 1) }
    ' "$PROFILE"
}

# apply_dbus <name> <value>
# Makes the value visible to newly activated D-Bus services. Existing
# processes keep their old environment until the next login.
apply_dbus() {
    local name=$1 value=$2

    command -v dbus-update-activation-environment >/dev/null 2>&1 || return 0
    dbus-update-activation-environment --systemd "$name=$value" \
        >/dev/null 2>&1 || true
}

# render_env_sh <state-file>
# Prints the shell file for the JSON state. $HOME and ${HOME} stay as runtime
# expansions; other characters are escaped for a POSIX sh double-quoted
# string. Values containing "!" use single-quoted segments because interactive
# bash performs history expansion inside double quotes.
render_env_sh() {
    local state=$1

    printf '%s\n' '# Generated by kayra-env-settings.sh; do not edit.'
    jq -r '
        # \u0001 marks a $HOME/${HOME} expansion while the literal parts are
        # escaped.
        def home_parts:
            gsub("\\$\\{HOME\\}"; "\u0001")
            | gsub("\\$HOME(?![A-Za-z0-9_])"; "\u0001")
            | split("\u0001");
        def quoted_value:
            home_parts
            | map(
                gsub("\\\\"; "\\\\")
                | gsub("\""; "\\\"")
                | gsub("`"; "\\`")
                | gsub("\\$"; "\\$")
              )
            | join("$HOME")
            | "\"\(.)\"";
        def single_quoted_value:
            home_parts
            | map(@sh)
            | join("\"$HOME\"");
        def shell_value:
            if contains("!") then single_quoted_value else quoted_value end;
        .vars | to_entries | sort_by(.key)[] |
        "export \(.key)=\(.value | shell_value)"
    ' "$state"
}

# check_env_files
# Validates env.json and verifies that env.sh is exactly the generated file.
# Prints a message and returns 1 on a mismatch; does not write anything.
check_env_files() {
    local expected actual

    [[ -f $ENV_FILE ]] || {
        printf 'kayra-env-settings.sh: %s is missing\n' "$ENV_FILE" >&2
        return 1
    }
    state_valid "$ENV_FILE" || {
        printf 'kayra-env-settings.sh: %s is invalid\n' "$ENV_FILE" >&2
        return 1
    }
    [[ -f $ENV_SHELL ]] || {
        printf 'kayra-env-settings.sh: %s is missing\n' "$ENV_SHELL" >&2
        return 1
    }
    expected=$(render_env_sh "$ENV_FILE") || return 1
    actual=$(<"$ENV_SHELL") || return 1
    if [[ $expected == "$actual" ]]; then
        return 0
    fi
    printf 'kayra-env-settings.sh: %s is out of date; save a variable from the environment menu to regenerate it\n' "$ENV_SHELL" >&2
    return 1
}

# commit_state <state-file>
# Generates env.sh and updates the marked block in ~/.profile, then installs
# the new JSON state. Every generated file is validated before it replaces the
# live file.
commit_state() {
    local state=$1
    local env_tmp="" profile_tmp="" mode=""

    state_valid "$state" || return 1
    ensure_config_dir || return 1

    env_tmp=$(mktemp "$CONFIG_DIR/.env.sh.XXXXXX") || return 1
    if ! render_env_sh "$state" >"$env_tmp"; then
        rm -f -- "$env_tmp"
        return 1
    fi
    chmod 0600 -- "$env_tmp" 2>/dev/null || {
        rm -f -- "$env_tmp"
        return 1
    }
    if ! sh -n "$env_tmp" 2>/dev/null; then
        rm -f -- "$env_tmp"
        return 1
    fi

    profile_tmp=$(mktemp "$HOME/.profile.XXXXXX") || {
        rm -f -- "$env_tmp"
        return 1
    }

    if [[ -f $PROFILE ]]; then
        if ! awk -v begin="$BLOCK_BEGIN" -v end="$BLOCK_END" \
            -v line="$SOURCE_LINE" '
                $0 == begin { skip = 1; next }
                $0 == end { skip = 0; next }
                !skip { print }
                END {
                    print begin
                    print line
                    print end
                }
            ' "$PROFILE" >"$profile_tmp"; then
            rm -f -- "$env_tmp" "$profile_tmp"
            return 1
        fi
        mode=$(stat -c '%a' "$PROFILE" 2>/dev/null) || mode=""
        [[ -n $mode ]] && chmod "$mode" -- "$profile_tmp" 2>/dev/null || true
    else
        if ! printf '%s\n' "$BLOCK_BEGIN" "$SOURCE_LINE" "$BLOCK_END" \
            >"$profile_tmp"; then
            rm -f -- "$env_tmp" "$profile_tmp"
            return 1
        fi
        chmod 0644 -- "$profile_tmp" 2>/dev/null || true
    fi

    if ! sh -n "$profile_tmp" 2>/dev/null; then
        rm -f -- "$env_tmp" "$profile_tmp"
        return 1
    fi

    mv -f -- "$state" "$ENV_FILE" || return 1
    mv -f -- "$env_tmp" "$ENV_SHELL" || {
        rm -f -- "$env_tmp" "$profile_tmp"
        return 1
    }
    mv -f -- "$profile_tmp" "$PROFILE" || {
        rm -f -- "$profile_tmp"
        return 1
    }
    return 0
}

# lock_env / unlock_env
# Serializes read-modify-write cycles on env.json. The lock file is user owned
# and mode 0600. The kernel releases the lock when the descriptor is closed.
lock_env() {
    ensure_config_dir || return 1
    exec 9>"$ENV_LOCK" || return 1
    chmod 0600 -- "$ENV_LOCK" 2>/dev/null || true
    if ! flock -w 5 9; then
        exec 9>&- 2>/dev/null || true
        return 1
    fi
    return 0
}

unlock_env() {
    exec 9>&- 2>/dev/null || true
}

# store_var <name> <value>
# Returns 0 on success, 2 for an invalid name, 3 for a reserved name,
# 4 for an invalid value and 1 for a write failure. Does not notify.
store_var() {
    local name=$1 value=$2 state rc

    valid_name "$name"
    rc=$?
    (( rc == 0 )) || return "$rc"
    valid_value "$value" || return 4
    ensure_config_dir || return 1
    lock_env || return 1

    state=$(mktemp "$CONFIG_DIR/.env.json.XXXXXX") || {
        unlock_env
        return 1
    }

    if [[ -f $ENV_FILE ]]; then
        if ! jq --arg n "$name" --arg v "$value" '.vars[$n] = $v' \
            "$ENV_FILE" >"$state"; then
            rm -f -- "$state"
            unlock_env
            return 1
        fi
    else
        if ! jq -n --arg n "$name" --arg v "$value" \
            '{version:1, vars:{}} | .vars[$n] = $v' >"$state"; then
            rm -f -- "$state"
            unlock_env
            return 1
        fi
    fi
    chmod 0600 -- "$state" 2>/dev/null || true

    if ! commit_state "$state"; then
        rm -f -- "$state"
        unlock_env
        return 1
    fi
    unlock_env

    apply_dbus "$name" "$value"
    log INFO "Saved environment variable: $name"
    return 0
}

# store_delete_var <name>
# Removes a variable under the same lock. Does not notify.
store_delete_var() {
    local name=$1 state rc

    valid_name "$name"
    rc=$?
    (( rc == 0 )) || return "$rc"
    ensure_config_dir || return 1
    [[ -f $ENV_FILE ]] || return 1
    lock_env || return 1

    state=$(mktemp "$CONFIG_DIR/.env.json.XXXXXX") || {
        unlock_env
        return 1
    }

    if ! jq --arg n "$name" 'del(.vars[$n])' "$ENV_FILE" >"$state"; then
        rm -f -- "$state"
        unlock_env
        return 1
    fi
    chmod 0600 -- "$state" 2>/dev/null || true

    if ! commit_state "$state"; then
        rm -f -- "$state"
        unlock_env
        return 1
    fi
    unlock_env

    log INFO "Deleted environment variable: $name"
    return 0
}

save_var() {
    local name=$1 value=$2 rc body

    store_var "$name" "$value"
    rc=$?

    case $rc in
        0) ;;
        2)
            notify_error "${MSG[NOTIFY_TITLE]}" \
                "$(i18n_template "${MSG[MSG_INVALID_NAME]}" NAME="$name")"
            return 1
            ;;
        3)
            notify_error "${MSG[NOTIFY_TITLE]}" \
                "$(i18n_template "${MSG[MSG_RESERVED_NAME]}" NAME="$name")"
            return 1
            ;;
        4)
            notify_error "${MSG[NOTIFY_TITLE]}" \
                "$(i18n_template "${MSG[MSG_INVALID_VALUE]}" LIMIT="$MAX_VALUE_LENGTH")"
            return 1
            ;;
        *)
            notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_WRITE_FAILED]}"
            return 1
            ;;
    esac

    body=$(i18n_template "${MSG[MSG_SAVED]}" NAME="$name")
    if profile_has_manual_definition "$name"; then
        body+=$'\n'"$(i18n_template "${MSG[MSG_MANUAL_OVERRIDE]}" NAME="$name")"
    fi
    body+=$'\n'"${MSG[MSG_RELOGIN_REQUIRED]}"

    notify_ok "${MSG[NOTIFY_TITLE]}" "$body"
    return 0
}

delete_var() {
    local name=$1 rc

    store_delete_var "$name"
    rc=$?

    case $rc in
        0) ;;
        2)
            notify_error "${MSG[NOTIFY_TITLE]}" \
                "$(i18n_template "${MSG[MSG_INVALID_NAME]}" NAME="$name")"
            return 1
            ;;
        3)
            notify_error "${MSG[NOTIFY_TITLE]}" \
                "$(i18n_template "${MSG[MSG_RESERVED_NAME]}" NAME="$name")"
            return 1
            ;;
        *)
            notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_WRITE_FAILED]}"
            return 1
            ;;
    esac

    notify_ok "${MSG[NOTIFY_TITLE]}" \
        "$(i18n_template "${MSG[MSG_DELETED]}" NAME="$name")"$'\n'"${MSG[MSG_RELOGIN_REQUIRED]}"
    return 0
}

confirm_path_change() {
    local -a lines=(
        "$ICON_CONFIRM ${MSG[ACTION_CONFIRM]}"
        "$ICON_BACK ${MSG[ACTION_CANCEL]}"
    )

    show_search_menu "${MSG[MSG_CONFIRM_PATH]}" "${lines[@]}" || return 1
    [[ ${MENU_RESULT#* } == "${MSG[ACTION_CONFIRM]}" ]]
}

confirm_overwrite() {
    local name=$1
    local -a lines=(
        "$ICON_CONFIRM ${MSG[ACTION_CONFIRM]}"
        "$ICON_BACK ${MSG[ACTION_CANCEL]}"
    )

    show_search_menu \
        "$(i18n_template "${MSG[MSG_ASSIGN_OVERWRITE]}" NAME="$name")" \
        "${lines[@]}" || return 1
    [[ ${MENU_RESULT#* } == "${MSG[ACTION_CONFIRM]}" ]]
}

# suggest_var
# Lists the shipped catalog and asks for a value. Used by the main menu so a
# user can discover a variable without another program supplying a value.
suggest_var() {
    local selected label name key category value catalog_ok=0
    local -a lines=()

    load_catalog && catalog_ok=1
    if (( catalog_ok )); then
        while IFS=$'\t' read -r name category; do
            [[ -n $name ]] || continue
            key="CAT_$category"
            label=${MSG[$key]:-$category}
            lines+=("$ICON_VAR $name ($label)")
        done < <(catalog_entries)
    fi
    lines+=("$ICON_BACK ${MSG[ACTION_CANCEL]}")

    show_search_menu "${MSG[MENU_PROMPT_SUGGESTED]}" "${lines[@]}" || return 0
    selected=$MENU_RESULT
    label=${selected#* }

    [[ $label == "${MSG[ACTION_CANCEL]}" ]] && return 0
    name=${label%% (*}

    if var_exists "$name"; then
        confirm_overwrite "$name" || return 0
    fi
    [[ $name == PATH ]] && { confirm_path_change || return 0; }

    ask_text "$(i18n_template "${MSG[PROMPT_VALUE]}" NAME="$name")" "" 1
    (( ASK_CANCELLED )) && return 0
    value=$ASK_RESULT

    if [[ -z $value ]]; then
        notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_EMPTY_VALUE]}"
        return 0
    fi
    if ! valid_value "$value"; then
        notify_error "${MSG[NOTIFY_TITLE]}" \
            "$(i18n_template "${MSG[MSG_INVALID_VALUE]}" LIMIT="$MAX_VALUE_LENGTH")"
        return 0
    fi

    save_var "$name" "$value"
    return 0
}

# assign_value_menu
# The caller supplied only a value. The user chooses the variable from the
# catalog, an existing variable or a manually entered name. The value is never
# shown in the menu.
assign_value_menu() {
    local selected label name key category catalog_ok=0
    local -a lines=()
    local -A seen=()

    load_catalog && catalog_ok=1

    if [[ -f $ENV_FILE ]] && ! state_valid "$ENV_FILE"; then
        log ERROR "Invalid environment variable file: $ENV_FILE"
        notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_WRITE_FAILED]}"
        return 1
    fi

    while :; do
        lines=("$ICON_ADD ${MSG[ACTION_MANUAL_NAME]}")
        seen=()

        if [[ -f $ENV_FILE ]]; then
            while IFS= read -r name; do
                [[ -n $name ]] || continue
                seen[$name]=1
                lines+=("$ICON_EDIT $name")
            done < <(jq -r '.vars | keys[]' "$ENV_FILE" 2>/dev/null)
        fi

        if (( catalog_ok )); then
            while IFS=$'\t' read -r name category; do
                [[ -n $name ]] || continue
                [[ -n ${seen[$name]:-} ]] && continue
                seen[$name]=1
                key="CAT_$category"
                label=${MSG[$key]:-$category}
                lines+=("$ICON_VAR $name ($label)")
            done < <(catalog_entries)
        fi

        lines+=("$ICON_BACK ${MSG[ACTION_CANCEL]}")

        show_search_menu "${MSG[MENU_PROMPT_ASSIGN_VALUE]}" "${lines[@]}" || return 1
        selected=$MENU_RESULT
        label=${selected#* }

        case "$label" in
            "${MSG[ACTION_CANCEL]}")
                return 1
                ;;
            "${MSG[ACTION_MANUAL_NAME]}")
                ask_text "${MSG[PROMPT_NAME]}"
                (( ASK_CANCELLED )) && return 1
                name=$(trim "$ASK_RESULT")
                [[ -n $name ]] || continue

                valid_name "$name"
                case $? in
                    2)
                        notify_error "${MSG[NOTIFY_TITLE]}" \
                            "$(i18n_template "${MSG[MSG_INVALID_NAME]}" NAME="$name")"
                        continue
                        ;;
                    3)
                        notify_error "${MSG[NOTIFY_TITLE]}" \
                            "$(i18n_template "${MSG[MSG_RESERVED_NAME]}" NAME="$name")"
                        continue
                        ;;
                esac
                ;;
            *)
                name=${label%% (*}
                ;;
        esac

        if var_exists "$name"; then
            confirm_overwrite "$name" || continue
        fi
        [[ $name == PATH ]] && { confirm_path_change || continue; }

        save_var "$name" "$PENDING_VALUE" && return 0
        return 1
    done
}

add_var() {
    local name value current

    ask_text "${MSG[PROMPT_NAME]}"
    (( ASK_CANCELLED )) && return 0

    name=$(trim "$ASK_RESULT")
    [[ -n $name ]] || return 0

    valid_name "$name"
    case $? in
        2)
            notify_error "${MSG[NOTIFY_TITLE]}" \
                "$(i18n_template "${MSG[MSG_INVALID_NAME]}" NAME="$name")"
            return 0
            ;;
        3)
            notify_error "${MSG[NOTIFY_TITLE]}" \
                "$(i18n_template "${MSG[MSG_RESERVED_NAME]}" NAME="$name")"
            return 0
            ;;
    esac

    if var_exists "$name"; then
        notify_error "${MSG[NOTIFY_TITLE]}" \
            "$(i18n_template "${MSG[MSG_DUPLICATE]}" NAME="$name")"
        return 0
    fi

    [[ $name == PATH ]] && { confirm_path_change || return 0; }

    current=""
    [[ -v $name ]] && current=${!name}

    ask_text "$(i18n_template "${MSG[PROMPT_VALUE]}" NAME="$name")" "$current" 1
    (( ASK_CANCELLED )) && return 0
    value=$ASK_RESULT

    if ! valid_value "$value"; then
        notify_error "${MSG[NOTIFY_TITLE]}" \
            "$(i18n_template "${MSG[MSG_INVALID_VALUE]}" LIMIT="$MAX_VALUE_LENGTH")"
        return 0
    fi

    save_var "$name" "$value"
}

edit_var() {
    local name=$1 value

    value=$(jq -r --arg n "$name" '.vars[$n]' "$ENV_FILE" 2>/dev/null)

    ask_text "$(i18n_template "${MSG[PROMPT_VALUE]}" NAME="$name")" "$value" 1
    (( ASK_CANCELLED )) && return 0
    value=$ASK_RESULT

    if ! valid_value "$value"; then
        notify_error "${MSG[NOTIFY_TITLE]}" \
            "$(i18n_template "${MSG[MSG_INVALID_VALUE]}" LIMIT="$MAX_VALUE_LENGTH")"
        return 0
    fi

    save_var "$name" "$value"
}

delete_action() {
    local name=$1
    local -a lines=(
        "$ICON_DELETE ${MSG[ACTION_DELETE]}"
        "$ICON_BACK ${MSG[ACTION_CANCEL]}"
    )

    show_short_menu "${lines[@]}" || return 0
    [[ ${MENU_RESULT#* } == "${MSG[ACTION_DELETE]}" ]] || return 0

    delete_var "$name"
}

var_action() {
    local name=$1
    local -a lines=(
        "$ICON_EDIT ${MSG[ACTION_EDIT]}"
        "$ICON_DELETE ${MSG[ACTION_DELETE]}"
        "$ICON_BACK ${MSG[ACTION_BACK]}"
    )

    show_short_menu "${lines[@]}" || return 0

    case "${MENU_RESULT#* }" in
        "${MSG[ACTION_EDIT]}") edit_var "$name" ;;
        "${MSG[ACTION_DELETE]}") delete_action "$name" ;;
    esac
}

main_menu() {
    local selected label entry name catalog_ok=0
    local -a lines=("$ICON_ADD ${MSG[ACTION_ADD]}")

    load_catalog && catalog_ok=1
    if (( catalog_ok )); then
        lines+=("$ICON_VAR ${MSG[ACTION_SUGGESTED]}")
    fi

    if [[ -f $ENV_FILE ]]; then
        if ! state_valid "$ENV_FILE"; then
            log ERROR "Invalid environment variable file: $ENV_FILE"
            notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_WRITE_FAILED]}"
            return 1
        fi

        while IFS= read -r name; do
            [[ -n $name ]] || continue
            if is_secret_name "$name"; then
                lines+=("$ICON_VAR $name=********")
            else
                entry=$(jq -r --arg n "$name" '.vars[$n]' "$ENV_FILE" 2>/dev/null)
                lines+=("$ICON_VAR $name=$entry")
            fi
        done < <(jq -r '.vars | keys[]' "$ENV_FILE" 2>/dev/null)
    fi

    show_search_menu "${MSG[MENU_PROMPT]}" "${lines[@]}" || return 0
    selected=$MENU_RESULT
    label=${selected#* }

    case "$label" in
        "${MSG[ACTION_ADD]}")
            add_var
            ;;
        "${MSG[ACTION_SUGGESTED]}")
            suggest_var
            ;;
        *)
            name=${label%%=*}
            var_exists "$name" && var_action "$name"
            ;;
    esac
}

# cli_error <message>
# Print a non-interactive error on standard error.
cli_error() {
    printf '%s: %s\n' "${0##*/}" "$1" >&2
}

# cli_store <name> <value>
# Store one variable without a menu or a notification.
cli_store() {
    local name=$1 value=$2 rc

    store_var "$name" "$value"
    rc=$?
    case $rc in
        0) return 0 ;;
        2) cli_error "invalid variable name: $name"; return 2 ;;
        3) cli_error "reserved variable name: $name"; return 3 ;;
        4) cli_error "invalid value for $name"; return 4 ;;
        *) cli_error "cannot save $name"; return 1 ;;
    esac
}

# cli_unset <name>
# Remove one variable; a missing variable is not an error.
cli_unset() {
    local name=$1 rc

    valid_name "$name"
    rc=$?
    case $rc in
        0) ;;
        2) cli_error "invalid variable name: $name"; return 2 ;;
        3) cli_error "reserved variable name: $name"; return 3 ;;
    esac

    if [[ -f $ENV_FILE ]] &&
        jq -e --arg n "$name" '.vars | has($n)' "$ENV_FILE" >/dev/null 2>&1; then
        store_delete_var "$name"
        rc=$?
        case $rc in
            0) return 0 ;;
            2) cli_error "invalid variable name: $name"; return 2 ;;
            3) cli_error "reserved variable name: $name"; return 3 ;;
            *) cli_error "cannot remove $name"; return 1 ;;
        esac
    fi
    return 0
}

usage() {
    printf '%s\n' \
        "Usage:" \
        "  ${0##*/} [fuzzel parameters...]" \
        "  ${0##*/} --value VALUE [--allow-empty]" \
        "  ${0##*/} --value-stdin [--allow-empty]" \
        "  ${0##*/} --set NAME VALUE" \
        "  ${0##*/} --set-stdin NAME" \
        "  ${0##*/} --unset NAME" \
        "  ${0##*/} --check" \
        "  ${0##*/} --help"
}

# assign_pending_value
# Validates the value supplied by the caller, then opens the assignment menu.
# Returns 0 when the user saved the value, 1 when the user cancelled or the
# write failed, and 3 for an invalid supplied value.
assign_pending_value() {
    if [[ -z $PENDING_VALUE ]] && (( ! ALLOW_EMPTY )); then
        printf '%s: the supplied value is empty; use --allow-empty to keep it\n' \
            "${0##*/}" >&2
        return 3
    fi
    if ! valid_value "$PENDING_VALUE"; then
        printf '%s: the supplied value must be a single line and at most %s characters\n' \
            "${0##*/}" "$MAX_VALUE_LENGTH" >&2
        return 3
    fi

    load_catalog || true
    assign_value_menu
    local rc=$?
    unset PENDING_VALUE
    return $rc
}

case "${1:-}" in
    --check)
        if (( $# != 1 )); then
            usage >&2
            exit 2
        fi
        check_env_files
        exit $?
        ;;
    --help)
        if (( $# != 1 )); then
            usage >&2
            exit 2
        fi
        usage
        exit 0
        ;;
    --set)
        if (( $# != 3 )); then
            usage >&2
            exit 2
        fi
        cli_store "$2" "$3"
        exit $?
        ;;
    --set-stdin)
        if (( $# != 2 )); then
            usage >&2
            exit 2
        fi
        if [[ -t 0 ]]; then
            cli_error "--set-stdin expects data on standard input"
            exit 2
        fi
        cli_store "$2" "$(cat)"
        exit $?
        ;;
    --unset)
        if (( $# != 2 )); then
            usage >&2
            exit 2
        fi
        cli_unset "$2"
        exit $?
        ;;
    --value)
        if (( $# < 2 || $# > 3 )); then
            usage >&2
            exit 2
        fi
        PENDING_VALUE=$2
        if (( $# == 3 )); then
            case "$3" in
                --allow-empty) ALLOW_EMPTY=1 ;;
                *) usage >&2; exit 2 ;;
            esac
        fi
        assign_pending_value
        exit $?
        ;;
    --value-stdin)
        if (( $# > 2 )); then
            usage >&2
            exit 2
        fi
        if (( $# == 2 )); then
            case "$2" in
                --allow-empty) ALLOW_EMPTY=1 ;;
                *) usage >&2; exit 2 ;;
            esac
        fi
        if [[ -t 0 ]]; then
            printf '%s: --value-stdin expects data on standard input\n' \
                "${0##*/}" >&2
            exit 2
        fi
        PENDING_VALUE=$(cat)
        assign_pending_value
        exit $?
        ;;
    "")
        main_menu
        ;;
    *)
        # Keep the historical behaviour: arguments are passed to Fuzzel.
        FUZZEL_ARGS=("$@")
        main_menu
        ;;
esac
