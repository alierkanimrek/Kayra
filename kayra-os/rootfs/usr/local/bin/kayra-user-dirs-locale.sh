#!/bin/bash
#
# kayra-user-dirs-locale.sh - Localize the XDG user directories.
#
# Compares the directory names in ~/.config/user-dirs.dirs with the names of
# the active interface language (i18n_USER_DIRS in the language data). When
# they differ, the user can rename the folders, keep the current names, or
# decide later. A rename moves each directory with mv; an existing target is
# never overwritten, that key keeps its old value. The configuration file is
# replaced atomically and always matches the directories on disk.
#
# The locale of the applied names is written to ~/.config/user-dirs.locale.
# The last locale the user was asked about is stored in settings.conf as
# dirs_locale, so --auto does not ask again for the same locale. User
# directories outside $HOME are never renamed.
#
# Modes:
#   --apply   first login: rename without asking
#   --auto    after a language change: ask unless already answered
#   --menu    Language settings menu: ask whenever the names differ
#
# Usage: kayra-user-dirs-locale.sh --apply|--auto|--menu
#
# Used commands: awk, mkdir, mktemp, mv, chmod, flock, dirname, printf
# Used libraries: i18n.sh, klog.sh, notify.sh, settings-conf.sh, xdg-dirs.sh
#
set -uo pipefail
export LC_ALL=C.UTF-8

source /usr/local/lib/kayra/settings-conf.sh
source /usr/local/lib/kayra/i18n.sh
# A language file that predates the folder names falls back to English.
if ! declare -p i18n_USER_DIRS >/dev/null 2>&1; then
    . /usr/local/share/kayra/lang/en.sh
fi
declare -n MSG=i18n_USER_DIRS
source /usr/local/lib/kayra/klog.sh
source /usr/local/lib/kayra/notify.sh
source /usr/local/lib/kayra/xdg-dirs.sh

CONFIG_HOME="${XDG_CONFIG_HOME:-${HOME:-}/.config}"
USER_DIRS_FILE="$CONFIG_HOME/user-dirs.dirs"
LOCALE_FILE="$CONFIG_HOME/user-dirs.locale"
CACHE_HOME="${XDG_CACHE_HOME:-${HOME:-}/.cache}"
LOCK_DIR="$CACHE_HOME/kayra"
LOCK_FILE="$LOCK_DIR/user-dirs.lock"
REGISTRY=/usr/local/share/kayra/lang/languages.tsv

KEYS=(DESKTOP DOCUMENTS DOWNLOAD MUSIC PICTURES PUBLICSHARE TEMPLATES VIDEOS)

declare -A VAR=(
    [DESKTOP]=XDG_DESKTOP_DIR
    [DOCUMENTS]=XDG_DOCUMENTS_DIR
    [DOWNLOAD]=XDG_DOWNLOAD_DIR
    [MUSIC]=XDG_MUSIC_DIR
    [PICTURES]=XDG_PICTURES_DIR
    [PUBLICSHARE]=XDG_PUBLICSHARE_DIR
    [TEMPLATES]=XDG_TEMPLATES_DIR
    [VIDEOS]=XDG_VIDEOS_DIR
)

declare -A FALLBACK=(
    [DESKTOP]=Desktop
    [DOCUMENTS]=Documents
    [DOWNLOAD]=Downloads
    [MUSIC]=Music
    [PICTURES]=Pictures
    [PUBLICSHARE]=Public
    [TEMPLATES]=Templates
    [VIDEOS]=Videos
)

declare -A NAMES=()
declare -A VALUES=()
declare -A OLD=()
declare -A RAW=()
declare -a MOVED_KEYS=()

usage() {
    printf 'Usage: %s --apply|--auto|--menu\n' "${0##*/}" >&2
}

valid_name() {
    case "${1:-}" in
        ''|.|..|.*|*/*) return 1 ;;
    esac
    return 0
}

# Read the interface language code, or derive it from the locale.
lang_code() {
    local code
    code=$(conf_get lang | head -n1)
    if [ -z "$code" ]; then
        code=$(conf_get locale | head -n1)
        code=${code%%_*}
    fi
    [ -n "$code" ] || code=${LANG:-en}
    code=${code%%_*}
    printf '%s\n' "$code"
}

# Print the locale that belongs to the interface language.
locale_value() {
    local code locale
    code=$(conf_get lang | head -n1)
    locale=$(conf_get locale | head -n1)
    if [ -z "$locale" ] && [ -n "$code" ] && [ -r "$REGISTRY" ]; then
        locale=$(awk -F'\t' -v code="$code" '
            $1 == code && $1 !~ /^#/ { print $2; exit }
        ' "$REGISTRY")
    fi
    [ -n "$locale" ] || locale=${LANG:-C.UTF-8}
    printf '%s\n' "$locale"
}

# Print the native name of the interface language for the prompt.
native_name() {
    local code name=""
    code=$(lang_code)
    if [ -r "$REGISTRY" ]; then
        name=$(awk -F'\t' -v code="$code" '
            $1 == code && $1 !~ /^#/ { print $4; exit }
        ' "$REGISTRY")
    fi
    [ -n "$name" ] || name=$code
    printf '%s\n' "$name"
}

# Build the validated, unique target names for the active language.
build_names() {
    local key name
    local -A used=()
    for key in "${KEYS[@]}"; do
        name=${MSG[$key]:-}
        valid_name "$name" || name=${FALLBACK[$key]}
        if [ -n "${used[$name]:-}" ]; then
            name=${FALLBACK[$key]}
        fi
        used[$name]=1
        NAMES[$key]=$name
    done
}

# Number of XDG keys whose current path differs from the target name.
count_diff() {
    local key cur target count=0
    for key in "${KEYS[@]}"; do
        cur=$(xdg_dir "$key") || continue
        target="$HOME/${NAMES[$key]}"
        if [ "$cur" != "$target" ]; then
            count=$((count + 1))
        fi
    done
    printf '%s\n' "$count"
}

# Write user-dirs.dirs atomically. Keys that were not renamed keep their
# original line so unusual values are preserved byte for byte.
write_conf() {
    local key var display dir tmp
    dir=$(dirname -- "$USER_DIRS_FILE")
    mkdir -p -- "$dir" || return 1
    tmp=$(mktemp "$dir/.user-dirs.dirs.XXXXXX") || return 1

    for key in "${KEYS[@]}"; do
        var=${VAR[$key]}
        if [ -n "${RAW[$var]:-}" ] && [ "${VALUES[$key]}" = "${OLD[$key]}" ]; then
            printf '%s\n' "${RAW[$var]}" >>"$tmp" || { rm -f -- "$tmp"; return 1; }
            continue
        fi
        display=${VALUES[$key]}
        case $display in
            "$HOME"/*) display='$HOME'${display#"$HOME"} ;;
        esac
        printf '%s="%s"\n' "$var" "$display" >>"$tmp" ||
            { rm -f -- "$tmp"; return 1; }
    done

    chmod 0644 -- "$tmp" || { rm -f -- "$tmp"; return 1; }
    mv -f -- "$tmp" "$USER_DIRS_FILE" || { rm -f -- "$tmp"; return 1; }
    return 0
}

# Store the locale of the applied names in user-dirs.locale and confirm the
# answer in settings.conf.
record_answer() {
    local locale=$1
    mkdir -p -- "$(dirname -- "$CONFIG_FILE")" || return 1
    [ -f "$CONFIG_FILE" ] || : >"$CONFIG_FILE" || return 1
    conf_set dirs_locale "$locale" || return 1
    return 0
}

# Mark the current names as generated for the given locale.
record_locale() {
    local locale=$1 dir tmp
    dir=$(dirname -- "$LOCALE_FILE")
    mkdir -p -- "$dir" || return 1
    tmp=$(mktemp "$dir/.user-dirs.locale.XXXXXX") || return 1
    printf '%s\n' "$locale" >"$tmp" || { rm -f -- "$tmp"; return 1; }
    chmod 0644 -- "$tmp" || { rm -f -- "$tmp"; return 1; }
    mv -f -- "$tmp" "$LOCALE_FILE" || { rm -f -- "$tmp"; return 1; }

    record_answer "$locale" || return 1
    return 0
}

# Undo the moves when the configuration could not be written.
rollback() {
    local i key from
    for ((i = ${#MOVED_KEYS[@]} - 1; i >= 0; i--)); do
        key=${MOVED_KEYS[$i]}
        from=${VALUES[$key]}
        [ -e "$from" ] || continue
        if ! mv -- "$from" "${OLD[$key]}"; then
            log ERROR "Cannot restore ${OLD[$key]}"
        fi
    done
}

# Rename the differing directories and update the configuration.
update_dirs() {
    local key var cur target skip=0 changed=0 line

    VALUES=()
    OLD=()
    RAW=()
    MOVED_KEYS=()

    if [ -r "$USER_DIRS_FILE" ]; then
        while IFS= read -r line; do
            case $line in
                XDG_*_DIR=*) RAW[${line%%=*}]=$line ;;
            esac
        done <"$USER_DIRS_FILE"
    fi

    for key in "${KEYS[@]}"; do
        var=${VAR[$key]}
        cur=$(xdg_dir "$key") || continue
        OLD[$key]=$cur
        target="$HOME/${NAMES[$key]}"

        if [ "$cur" = "$target" ]; then
            VALUES[$key]=$cur
            continue
        fi

        case $cur in
            "$HOME"/*) ;;
            *)
                log WARN "Skipping user directory outside HOME: $cur"
                VALUES[$key]=$cur
                skip=$((skip + 1))
                continue
                ;;
        esac

        if [ -e "$target" ] || [ -L "$target" ]; then
            log WARN "Target already exists, keeping $cur"
            VALUES[$key]=$cur
            skip=$((skip + 1))
            continue
        fi

        if [ -e "$cur" ] || [ -L "$cur" ]; then
            if ! mv -- "$cur" "$target"; then
                log ERROR "Cannot move $cur to $target"
                VALUES[$key]=$cur
                skip=$((skip + 1))
                continue
            fi
            MOVED_KEYS+=("$key")
            log INFO "Moved $cur to $target"
        else
            log DEBUG "Directory does not exist yet: $cur"
        fi

        VALUES[$key]=$target
        changed=$((changed + 1))
    done

    if ! write_conf; then
        log ERROR "Cannot write $USER_DIRS_FILE"
        rollback
        return 1
    fi

    if ! record_locale "$(locale_value)"; then
        log ERROR "Cannot record the user directory locale"
        return 1
    fi

    if [ -x /usr/local/bin/kayra-make-user-dirs.sh ]; then
        /usr/local/bin/kayra-make-user-dirs.sh || true
    fi

    log INFO "User directories: changed=$changed skipped=$skip"
    notify_ok "${MSG[NOTIFY_TITLE]:-}" \
        "$(i18n_template "${MSG[MSG_UPDATED]:-}" \
            "COUNT=$changed" "SKIPPED=$skip")"
    return 0
}

# Ask the user what to do. Prints update, keep or later.
ask() {
    local native action
    native=$(native_name)
    action=$(notify_action "${MSG[NOTIFY_TITLE]:-}" --body \
        "$(i18n_template "${MSG[PROMPT_BODY]:-}" "LANG=$native")" \
        "update=${MSG[ACTION_UPDATE]:-}" \
        "keep=${MSG[ACTION_KEEP]:-}" \
        "later=${MSG[ACTION_LATER]:-}")
    printf '%s\n' "$action"
}

# --- main ---------------------------------------------------------------

MODE=${1:-}
case $MODE in
    --apply|--auto|--menu) ;;
    *)
        usage
        exit 2
        ;;
esac

if [ -z "${HOME:-}" ]; then
    printf 'kayra-user-dirs-locale: HOME is not set\n' >&2
    exit 1
fi

mkdir -p -- "$LOCK_DIR" || exit 1
exec 9>"$LOCK_FILE" || exit 1
if ! flock -w 5 9; then
    log ERROR "Cannot lock $LOCK_FILE"
    exit 1
fi

build_names

locale=$(locale_value)
diff=$(count_diff)

case $MODE in
    --apply)
        if [ "$diff" -eq 0 ]; then
            record_locale "$locale" || exit 1
            if [ -x /usr/local/bin/kayra-make-user-dirs.sh ]; then
                /usr/local/bin/kayra-make-user-dirs.sh || true
            fi
            exit 0
        fi
        if update_dirs; then
            exit 0
        fi
        notify_error "${MSG[NOTIFY_TITLE]:-}" "${MSG[MSG_FAILED]:-}"
        exit 1
        ;;
    --auto)
        if [ "$(conf_get dirs_locale | head -n1)" = "$locale" ]; then
            exit 0
        fi
        if [ "$diff" -eq 0 ]; then
            record_locale "$locale" || exit 1
            exit 0
        fi
        ;;
    --menu)
        if [ "$diff" -eq 0 ]; then
            notify_info "${MSG[NOTIFY_TITLE]:-}" \
                "$(i18n_template "${MSG[MSG_UP_TO_DATE]:-}" \
                    "LANG=$(native_name)")"
            exit 0
        fi
        ;;
esac

action=$(ask)
case $action in
    update)
        if update_dirs; then
            exit 0
        fi
        notify_error "${MSG[NOTIFY_TITLE]:-}" "${MSG[MSG_FAILED]:-}"
        exit 1
        ;;
    keep)
        if record_answer "$locale"; then
            log INFO "User directory names kept for locale $locale"
            notify_info "${MSG[NOTIFY_TITLE]:-}" "${MSG[MSG_KEPT]:-}"
            exit 0
        fi
        log ERROR "Cannot record the user directory locale"
        exit 1
        ;;
    *)
        log INFO "User directory rename postponed"
        exit 0
        ;;
esac
