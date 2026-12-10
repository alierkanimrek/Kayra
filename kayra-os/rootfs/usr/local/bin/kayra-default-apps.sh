#!/usr/bin/env bash
#
# kayra-default-apps.sh - Choose the default application per file type.
#
# Shows the common file type categories in a fuzzel menu, each with the
# effective default application. Selecting a category opens a second menu with
# the applications that declare the related MIME types. The selection is
# written to ~/.config/mimeapps.list, the same file that GIO (Thunar, GTK) and
# xdg-mime use. "System default" removes the user entry so the XDG lookup chain
# (system mimeapps.list, defaults.list, mimeinfo.cache and the .desktop files)
# decides again.
#
# The browser entry also covers x-scheme-handler/http and https, so the Sway
# binding that calls "xdg-settings get default-web-browser" keeps working.
# No root access, service or polkit prompt is needed.
#
# Usage: kayra-default-apps.sh [fuzzel parameters...]
#
# Dependencies:
#   - fuzzel      (xbps-install -S fuzzel)
#   - glib        (gio, part of the GTK stack)
#   - xdg-utils   (xdg-settings, xdg-mime)
#   - libnotify   (notify-send, xbps-install -S libnotify)
#
# Used commands: fuzzel, pkill, gio, xdg-settings, xdg-mime, awk, find,
#                sort, mkdir, mktemp, chmod, cmp, mv, rm, readlink, dirname,
#                env, notify-send (via notify.sh)
#
set -uo pipefail
export LC_ALL=C.UTF-8

source /usr/local/lib/kayra/i18n.sh
# Keep the nameref safe when an older language file is still installed.
# "[[ -v arr ]]" and "${arr+x}" check element 0 of an array, so they report a
# loaded associative array as missing and would reset it. Check the declaration.
declare -p i18n_DEFAULT_APPS >/dev/null 2>&1 || declare -gA i18n_DEFAULT_APPS=()
declare -n MSG=i18n_DEFAULT_APPS

source /usr/local/lib/kayra/klog.sh
source /usr/local/lib/kayra/notify.sh

CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}"
DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
MIMEAPPS="$CONFIG_DIR/mimeapps.list"
LEGACY_MIMEAPPS="$DATA_HOME/applications/mimeapps.list"

# The prefixed file is not written by any standard tool, but GIO and xdg-mime
# read it first when it exists, so it can hide the entry written here.
PREFIXED_MIMEAPPS=""
if [[ -n ${XDG_CURRENT_DESKTOP:-} ]]; then
    desktop_prefix="${XDG_CURRENT_DESKTOP%%:*}"
    desktop_prefix="${desktop_prefix,,}"
    [[ -n $desktop_prefix ]] && PREFIXED_MIMEAPPS="$CONFIG_DIR/$desktop_prefix-mimeapps.list"
fi

# Display order of the category menu.
declare -a ORDER=(
    BROWSER
    EMAIL
    FILE_MANAGER
    TEXT_EDITOR
    IMAGE_VIEWER
    VIDEO_PLAYER
    AUDIO_PLAYER
    PDF_VIEWER
    ARCHIVE_MANAGER
)

# MIME type used to show the current application of a category.
declare -A QUERY_MIME=(
    [BROWSER]="x-scheme-handler/http"
    [EMAIL]="x-scheme-handler/mailto"
    [FILE_MANAGER]="inode/directory"
    [TEXT_EDITOR]="text/plain"
    [IMAGE_VIEWER]="image/png"
    [VIDEO_PLAYER]="video/mp4"
    [AUDIO_PLAYER]="audio/mpeg"
    [PDF_VIEWER]="application/pdf"
    [ARCHIVE_MANAGER]="application/zip"
)

# MIME types written together when a category is changed.
# GIO resolves alias types (audio/x-m4a, audio/x-aac, image/heif);
# canonical types are written here.
declare -A MIME_LIST=(
    [BROWSER]="x-scheme-handler/http;x-scheme-handler/https;text/html;application/xhtml+xml"
    [EMAIL]="x-scheme-handler/mailto;message/rfc822"
    [FILE_MANAGER]="inode/directory"
    [TEXT_EDITOR]="text/plain"
    [IMAGE_VIEWER]="image/png;image/jpeg;image/gif;image/webp;image/svg+xml;image/tiff;image/bmp;image/avif;image/heic;image/jxl;image/apng"
    [VIDEO_PLAYER]="video/mp4;video/x-matroska;video/webm;video/quicktime;video/x-msvideo;video/mpeg;video/ogg"
    [AUDIO_PLAYER]="audio/mpeg;audio/flac;audio/ogg;audio/x-wav;audio/mp4;audio/x-opus+ogg;audio/aac;audio/opus"
    [PDF_VIEWER]="application/pdf"
    [ARCHIVE_MANAGER]="application/zip;application/x-tar;application/gzip;application/x-7z-compressed;application/x-rar-compressed;application/x-xz;application/x-bzip2;application/x-compressed-tar;application/x-bzip2-compressed-tar;application/x-xz-compressed-tar;application/x-zstd-compressed-tar"
)

# Material Icons glyphs per category.
declare -A CATEGORY_ICONS=(
    [BROWSER]="E80B"           # public
    [EMAIL]="E0BE"             # email
    [FILE_MANAGER]="E2C7"      # folder
    [TEXT_EDITOR]="E3C9"       # edit
    [IMAGE_VIEWER]="E3F4"      # image
    [VIDEO_PLAYER]="E02C"      # movie
    [AUDIO_PLAYER]="E405"      # music_note
    [PDF_VIEWER]="E415"        # picture_as_pdf
    [ARCHIVE_MANAGER]="E149"   # archive
)

ICON_CURRENT=$(printf '%b' '\U0000E837')   # radio_button_checked
ICON_OTHER=$(printf '%b' '\U0000E836')     # radio_button_unchecked
ICON_SYSTEM=$(printf '%b' '\U0000E8B3')    # restore

# Application directories in XDG order. The first desktop id wins.
desktop_dirs() {
    local dir
    local -a xdg_dirs=()

    printf '%s\n' "$DATA_HOME/applications"
    printf '%s\n' "/usr/local/share/applications"
    IFS=: read -ra xdg_dirs <<<"${XDG_DATA_DIRS:-/usr/local/share:/usr/share}"
    for dir in "${xdg_dirs[@]}"; do
        [[ -n $dir ]] && printf '%s\n' "$dir/applications"
    done
    printf '%s\n' "$HOME/.local/share/flatpak/exports/share/applications"
    printf '%s\n' "/var/lib/flatpak/exports/share/applications"
}

# Prints the best localized Name of a .desktop file.
desktop_name() {
    awk -v lang="${I18N_LANG_CODE:-en}" '
        function score(loc) {
            if (loc == "") return 0
            if (loc == lang) return 3
            if (index(loc, lang "_") == 1) return 2
            if (index(loc, lang "@") == 1) return 1
            return -1
        }
        function unesc(s) {
            gsub(/\\n/, " ", s); gsub(/\\t/, " ", s); gsub(/\\s/, " ", s)
            return s
        }
        BEGIN { best = -1; in_de = 0; name = "" }
        /^\[/ { in_de = ($0 == "[Desktop Entry]"); next }
        !in_de { next }
        /^Name=/ {
            s = score("")
            if (s > best) { best = s; name = substr($0, 6) }
            next
        }
        /^Name\[/ {
            endb = index($0, "]")
            key = substr($0, 6, endb - 6)
            s = score(key)
            if (s > best) { best = s; name = substr($0, index($0, "=") + 1) }
            next
        }
        END { print unesc(name) }
    ' "$1"
}

# Returns 0 when the .desktop file is a visible application for one of the
# MIME types in the semicolon separated list.
desktop_mime_match() {
    awk -v wants="$2" '
        BEGIN {
            n = split(wants, wanted, ";")
            for (i = 1; i <= n; i++) want[wanted[i]] = 1
        }
        /^\[/ { in_de = ($0 == "[Desktop Entry]"); next }
        !in_de { next }
        /^Type=/ { type = substr($0, 6) }
        /^Exec=/ { exec = substr($0, 6) }
        /^NoDisplay=/ { nodisplay = tolower(substr($0, 11)) }
        /^Hidden=/ { hidden = tolower(substr($0, 8)) }
        /^MimeType=/ {
            n = split(substr($0, 10), list, ";")
            for (i = 1; i <= n; i++) {
                if (list[i] in want) found = 1
            }
        }
        END {
            exit !(type == "Application" && exec != "" &&
                   nodisplay != "true" && hidden != "true" && found)
        }
    ' "$1"
}

# Prints "name<TAB>desktop-id" for every visible application of the MIME list.
list_candidates() {
    local mimes="$1" dir file id name
    local -A seen=()

    while IFS= read -r dir; do
        [[ -d $dir ]] || continue
        while IFS= read -r -d '' file; do
            id="${file##*/}"
            [[ -n ${seen[$id]:-} ]] && continue
            seen[$id]=1
            desktop_mime_match "$file" "$mimes" || continue
            name=$(desktop_name "$file")
            [[ -n $name ]] || continue
            printf '%s\t%s\n' "$name" "$id"
        done < <(find "$dir" -maxdepth 1 \( -type f -o -type l \) \
            -name '*.desktop' -print0 2>/dev/null)
    done < <(desktop_dirs)
}

# Prints the localized name of a desktop id, or the id when it is not found.
resolve_name() {
    local id="$1" dir file
    [[ -n $id ]] || return 0

    while IFS= read -r dir; do
        file="$dir/$id"
        if [[ -f $file ]]; then
            desktop_name "$file"
            return 0
        fi
    done < <(desktop_dirs)

    printf '%s\n' "$id"
}

# Extracts the desktop id from the first line of "gio mime <type>".
parse_gio_default() {
    local line
    IFS= read -r line || true
    case "$line" in
        "Default application for "*": "*) printf '%s\n' "${line##*: }" ;;
        *) : ;;
    esac
}

# Prints the effective default application of a category.
effective_default() {
    local category="$1" mime="$2" id=""

    if [[ $category == BROWSER ]]; then
        id=$(xdg-settings get default-web-browser 2>/dev/null || true)
    fi
    if [[ -z $id ]]; then
        id=$(gio mime "$mime" 2>/dev/null | parse_gio_default)
    fi
    if [[ -z $id ]]; then
        id=$(xdg-mime query default "$mime" 2>/dev/null || true)
    fi
    printf '%s\n' "$id"
}

# Prints the default that remains after the user mimeapps entries are ignored.
# The empty config directory hides the user mimeapps files; the user
# applications are linked into a temporary data directory so installed
# applications still count, as they do after a reset.
system_default() {
    local category="$1" mime="$2" out="" tmp

    (
        tmp=$(mktemp -d "${TMPDIR:-/tmp}/kayra-default-apps.XXXXXX") || exit 0
        trap 'rm -rf -- "$tmp"' EXIT
        mkdir -p "$tmp/config" "$tmp/data/applications" || exit 0

        if [[ -d $DATA_HOME/applications ]]; then
            find "$DATA_HOME/applications" -maxdepth 1 \( -type f -o -type l \) \
                -name '*.desktop' -exec ln -s {} "$tmp/data/applications/" \; 2>/dev/null
        fi

        if [[ $category == BROWSER ]]; then
            out=$(env HOME="$HOME" XDG_CONFIG_HOME="$tmp/config" \
                XDG_DATA_HOME="$tmp/data" \
                XDG_DATA_DIRS="${XDG_DATA_DIRS:-/usr/local/share:/usr/share}" \
                xdg-settings get default-web-browser 2>/dev/null || true)
        fi
        if [[ -z $out ]]; then
            out=$(env HOME="$HOME" XDG_CONFIG_HOME="$tmp/config" \
                XDG_DATA_HOME="$tmp/data" \
                XDG_DATA_DIRS="${XDG_DATA_DIRS:-/usr/local/share:/usr/share}" \
                gio mime "$mime" 2>/dev/null | parse_gio_default)
        fi
        if [[ -z $out ]]; then
            out=$(env HOME="$HOME" XDG_CONFIG_HOME="$tmp/config" \
                XDG_DATA_HOME="$tmp/data" \
                XDG_DATA_DIRS="${XDG_DATA_DIRS:-/usr/local/share:/usr/share}" \
                xdg-mime query default "$mime" 2>/dev/null || true)
        fi
        printf '%s\n' "$out"
    )
}

# Returns 0 when the file defines the MIME type in [Default Applications].
file_has_default() {
    local file="$1" mime="$2"
    [[ -n $file && -f $file ]] || return 1

    awk -v prefix="$mime=" '
        /^\[Default Applications\]/ { in_def = 1; next }
        /^\[/ { in_def = 0 }
        in_def && index($0, prefix) == 1 { found = 1; exit }
        END { exit !found }
    ' "$file"
}

# Returns 0 when any of the given MIME types has a user entry.
user_has_any() {
    local mime
    for mime in "$@"; do
        file_has_default "$MIMEAPPS" "$mime" && return 0
        file_has_default "$LEGACY_MIMEAPPS" "$mime" && return 0
        file_has_default "$PREFIXED_MIMEAPPS" "$mime" && return 0
    done
    return 1
}

# write_mimeapps <set|unset> <mime;list> <desktop-id> <file>
# Rewrites only the [Default Applications] keys of the given MIME types and
# leaves every other section untouched. The new file replaces the old one
# atomically. A symlinked file keeps pointing to its target.
write_mimeapps() {
    local mode="$1" mimes="$2" app="$3" file="$4"
    local target dir tmp input

    if [[ -L $file ]]; then
        target=$(readlink -f -- "$file" 2>/dev/null || true)
        [[ -n $target ]] || target="$file"
    else
        target="$file"
    fi

    dir=$(dirname -- "$target")
    mkdir -p -- "$dir" || return 1
    tmp=$(mktemp "$dir/.mimeapps.XXXXXX") || return 1

    input="$target"
    [[ -f $target ]] || input="/dev/null"

    awk -v mimes="$mimes" -v app="$app" -v mode="$mode" '
        BEGIN {
            n = split(mimes, m, ";")
            for (i = 1; i <= n; i++) want[m[i]] = 1
            in_def = 0; found = 0; wrote = 0
        }
        /^\[/ {
            if (in_def && mode == "set" && !wrote) {
                for (i = 1; i <= n; i++) print m[i] "=" app
                wrote = 1
            }
            in_def = ($0 == "[Default Applications]")
            if (in_def) found = 1
            print
            next
        }
        {
            if (in_def) {
                eq = index($0, "=")
                if (eq > 0) {
                    k = substr($0, 1, eq - 1)
                    if (k in want) next
                }
            }
            print
        }
        END {
            if (mode != "set") exit
            if (!found) {
                if (NR > 0) print ""
                print "[Default Applications]"
                for (i = 1; i <= n; i++) print m[i] "=" app
                wrote = 1
            }
            if (!wrote) {
                for (i = 1; i <= n; i++) print m[i] "=" app
            }
        }
    ' "$input" >"$tmp" || { rm -f -- "$tmp"; return 1; }

    if [[ -f $target ]]; then
        chmod --reference="$target" "$tmp" 2>/dev/null || chmod 0644 "$tmp"
    else
        chmod 0644 "$tmp"
    fi

    if [[ -f $target ]] && cmp -s -- "$tmp" "$target"; then
        rm -f -- "$tmp"
        return 0
    fi

    mv -f -- "$tmp" "$target" || { rm -f -- "$tmp"; return 1; }
    return 0
}

# Prints the user value of the MIME type, or nothing.
user_value() {
    local mime="$1"
    [[ -f $MIMEAPPS ]] || return 0

    awk -v prefix="$mime=" '
        /^\[Default Applications\]/ { in_def = 1; next }
        /^\[/ { in_def = 0 }
        in_def && index($0, prefix) == 1 {
            print substr($0, length(prefix) + 1)
            exit
        }
    ' "$MIMEAPPS"
}

# Applies the selection and verifies the effective value.
apply_selection() {
    local category="$1" id="$2" query="${QUERY_MIME[$1]}"
    shift 2
    local -a mimes=("$@")
    local csv label verify name
    local shadowed=0

    if [[ ! $id =~ ^[A-Za-z0-9._+-]+\.desktop$ ]]; then
        log ERROR "Invalid desktop id: $id"
        notify_error "${MSG[NOTIFY_TITLE]:-}" "${MSG[MSG_INVALID]:-}"
        return 1
    fi

    csv=$(IFS=';'; printf '%s' "${mimes[*]}")
    label="${MSG[$category]:-}"

    if ! write_mimeapps set "$csv" "$id" "$MIMEAPPS"; then
        log ERROR "Could not write the default application for $category"
        notify_error "${MSG[NOTIFY_TITLE]:-}" "${MSG[MSG_FAILED]:-}"
        return 1
    fi

    log INFO "Set the default application for $category to $id"

    verify=$(effective_default "$category" "$query")
    if [[ $verify == "$id" ]]; then
        notify_ok "${MSG[NOTIFY_TITLE]:-}" \
            "$(i18n_template "${MSG[MSG_SAVED]:-}" \
                LABEL="$label" APP="$(resolve_name "$id")")"
        return 0
    fi

    if [[ -n $PREFIXED_MIMEAPPS ]] && file_has_default "$PREFIXED_MIMEAPPS" "$query"; then
        shadowed=1
        log WARN "The setting is shadowed by $PREFIXED_MIMEAPPS"
    fi

    name=$(resolve_name "$id")
    if (( shadowed )); then
        notify_warn "${MSG[NOTIFY_TITLE]:-}" \
            "$(i18n_template "${MSG[MSG_SHADOWED]:-}" \
                FILE="$PREFIXED_MIMEAPPS")"
    elif [[ $category == BROWSER && -n ${BROWSER:-} ]]; then
        log WARN "BROWSER is set and overrides the default browser"
        notify_warn "${MSG[NOTIFY_TITLE]:-}" "${MSG[MSG_BROWSER_ENV]:-}"
    else
        notify_warn "${MSG[NOTIFY_TITLE]:-}" \
            "$(i18n_template "${MSG[MSG_NOT_APPLIED]:-}" \
                APP="$name")"
    fi
    return 0
}

# Removes the user entries of a category from every user level file.
reset_selection() {
    local category="$1" query="${QUERY_MIME[$1]}"
    shift
    local -a mimes=("$@")
    local csv new label name
    local -a files=("$MIMEAPPS" "$LEGACY_MIMEAPPS" "$PREFIXED_MIMEAPPS")
    local file

    csv=$(IFS=';'; printf '%s' "${mimes[*]}")
    label="${MSG[$category]:-}"

    for file in "${files[@]}"; do
        [[ -n $file && -f $file ]] || continue
        write_mimeapps unset "$csv" "" "$file" ||
            log WARN "Could not remove the default application from $file"
    done

    log INFO "Reset the default application for $category to the system default"

    if user_has_any "${mimes[@]}"; then
        new=$(effective_default "$category" "$query")
        name=$(resolve_name "$new")
        [[ -n $name ]] || name="${MSG[VALUE_NONE]:-}"
        notify_warn "${MSG[NOTIFY_TITLE]:-}" \
            "$(i18n_template "${MSG[MSG_NOT_APPLIED]:-}" \
                APP="$name")"
        return 0
    fi

    new=$(effective_default "$category" "$query")
    name=$(resolve_name "$new")
    [[ -n $name ]] || name="${MSG[VALUE_NONE]:-}"
    notify_ok "${MSG[NOTIFY_TITLE]:-}" \
        "$(i18n_template "${MSG[MSG_RESET]:-}" \
            LABEL="$label" APP="$name")"
    return 0
}

# Opens the application menu of a category.
show_apps() {
    local category="$1" query="${QUERY_MIME[$1]}"
    shift
    local current has_override=0 sys_index=-1
    local -a mimes=() ids=() names=() lines=()
    local csv name id i idx selected icon sys_id sys_name prompt
    local MAX_WIDTH PROMPT_WIDTH

    IFS=';' read -ra mimes <<<"${MIME_LIST[$category]}"
    csv=$(IFS=';'; printf '%s' "${mimes[*]}")

    current=$(effective_default "$category" "$query")
    user_has_any "${mimes[@]}" && has_override=1

    if [[ -n $current ]]; then
        ids+=("$current")
        names+=("$(resolve_name "$current")")
    fi

    while IFS=$'\t' read -r name id; do
        [[ -n $id ]] || continue
        [[ $id == "$current" ]] && continue
        ids+=("$id")
        names+=("$name")
    done < <(list_candidates "$csv" | sort -t$'\t' -k1,1 -f)

    for i in "${!ids[@]}"; do
        if (( i == 0 )) && [[ -n $current ]]; then
            icon=$ICON_CURRENT
        else
            icon=$ICON_OTHER
        fi
        lines+=("$icon ${names[$i]}")
    done

    if (( has_override )); then
        sys_id=$(system_default "$category" "$query")
        if [[ -n $sys_id ]]; then
            sys_name=$(resolve_name "$sys_id")
        else
            sys_name="${MSG[VALUE_NONE]:-}"
        fi
        lines+=("$ICON_SYSTEM $(i18n_template "${MSG[SYSTEM_DEFAULT]:-}" APP="$sys_name")")
        sys_index=$(( ${#lines[@]} - 1 ))
    fi

    if (( ${#lines[@]} == 0 )); then
        log WARN "No application found for $category"
        notify_warn "${MSG[NOTIFY_TITLE]:-}" "${MSG[MSG_NO_APPS]:-}"
        return 0
    fi

    pkill -x fuzzel 2>/dev/null || true

    MAX_WIDTH=$(printf '%s\n' "${lines[@]}" | awk '{ n = length($0) - 1 + 3; if (n > m) m = n } END { print m+0 }')

    # Keep the prompt and the search cursor visible when the app names are
    # short; the window width includes the prompt line.
    prompt="${MSG[PROMPT_APP]:-}"
    PROMPT_WIDTH=$(( ${#prompt} + 1 ))
    (( PROMPT_WIDTH > MAX_WIDTH )) && MAX_WIDTH=$PROMPT_WIDTH

    selected=$(printf '%s\n' "${lines[@]}" | fuzzel --dmenu --anchor=top-right \
        --log-no-syslog --prompt="$prompt" --width="$MAX_WIDTH" "$@") || true
    [[ -z $selected ]] && return 0

    idx=$(printf '%s\n' "${lines[@]}" | awk -v sel="$selected" '$0 == sel { print NR - 1; exit }')
    [[ -n $idx ]] || return 0

    if (( idx == sys_index )); then
        reset_selection "$category" "${mimes[@]}"
        return 0
    fi

    local id="${ids[$idx]:-}"
    [[ -n $id ]] || return 0

    if [[ $(user_value "$query") == "$id" ]]; then
        log INFO "The default application for $category is already $id"
        notify_ok "${MSG[NOTIFY_TITLE]:-}" \
            "$(i18n_template "${MSG[MSG_ALREADY]:-}" \
                APP="$(resolve_name "$id")")"
        return 0
    fi

    apply_selection "$category" "$id" "${mimes[@]}"
}

main_menu() {
    local key current name item idx selected MAX_WIDTH
    local -a lines=()

    for key in "${ORDER[@]}"; do
        current=$(effective_default "$key" "${QUERY_MIME[$key]}")
        if [[ -n $current ]]; then
            name=$(resolve_name "$current")
        else
            name="${MSG[VALUE_NONE]:-}"
        fi
        item=$(printf '%b' "\U0000${CATEGORY_ICONS[$key]}")
        lines+=("$item $(i18n_template "${MSG[ITEM_FORMAT]:-}" \
            LABEL="${MSG[$key]:-}" VALUE="$name")")
    done

    pkill -x fuzzel 2>/dev/null || true

    MAX_WIDTH=$(printf '%s\n' "${lines[@]}" | awk '{ n = length($0) - 1 + 3; if (n > m) m = n } END { print m+0 }')

    selected=$(printf '%s\n' "${lines[@]}" | fuzzel --dmenu --anchor=top-right \
        --log-no-syslog --minimal-lines --lines="${#lines[@]}" \
        --width="$MAX_WIDTH" --hide-prompt "$@") || true
    [[ -z $selected ]] && return 0

    idx=$(printf '%s\n' "${lines[@]}" | awk -v sel="$selected" '$0 == sel { print NR - 1; exit }')
    [[ -n $idx ]] || return 0

    key="${ORDER[$idx]:-}"
    [[ -n $key ]] || return 0

    show_apps "$key" "$@"
}

for tool in gio xdg-settings xdg-mime; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        log ERROR "Required XDG tool is missing: $tool"
        notify_error "${MSG[NOTIFY_TITLE]:-}" "${MSG[MSG_TOOLS_MISSING]:-}"
        exit 1
    fi
done

main_menu "$@"
