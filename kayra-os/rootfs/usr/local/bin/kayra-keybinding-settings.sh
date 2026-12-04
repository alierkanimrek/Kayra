#!/usr/bin/env bash
#
# kayra-keybinding-settings.sh - Sway keyboard shortcut manager for Kayra OS.
#
# Main menu:
#   Kısayol Ekle             pick a free key, then an application/tool/command
#   Kısayolları Düzenle      list assigned shortcuts and edit them
#   Uygulamaya Kısayol Ekle  pick an application, then a key
#   Değişiklikleri Uygula    commit the draft
#   Değişiklikleri Sil       discard the draft
#
# Changes are written to a persistent draft under ~/.local/state/kayra.
# Esc leaves the draft in place. Nothing is applied until "Uygula" is chosen.
#
# Usage:
#   kayra-keybinding-settings.sh ui
#   kayra-keybinding-settings.sh get <id>
#   kayra-keybinding-settings.sh run-app <id>
#
# Used commands: fuzzel, pkill, jq, awk, sed, find, basename, sort, gtk-launch, sway, date,
#                swaymsg, mktemp, mv, chmod, setsid, bash, tr, paste
# Used libraries: i18n.sh, klog.sh, notify.sh, admin.sh, keybindings.sh
#

set -uo pipefail
export LC_ALL=C.UTF-8

source /usr/local/lib/kayra/admin.sh
source /usr/local/lib/kayra/i18n.sh
declare -n MSG=i18n_KEYBINDINGS
source /usr/local/lib/kayra/klog.sh
source /usr/local/lib/kayra/notify.sh
source /usr/local/lib/kayra/keybindings.sh

STATE=$KEYBINDINGS_STATE
DRAFT=$KEYBINDINGS_DRAFT
CATALOG=$KEYBINDINGS_CATALOG
SWAY_CONFIG=$HOME/.config/sway/config
SWAY_INCLUDE=$HOME/.config/sway/keybindings.conf
WAYBAR_BUILDER=/usr/local/bin/kayra-waybar-config-builder.sh

ICON_APPLY=$(printf '%b' '\U000E5CA')
ICON_DELETE=$(printf '%b' '\U000E872')
ICON_KEY=$(printf '%b' '\U000E312')
ICON_EDIT=$(printf '%b' '\U000E3C9')
ICON_ADD=$(printf '%b' '\U000E145')
ICON_BACK=$(printf '%b' '\U000E5C4')
ICON_TOOL=$(printf '%b' '\U000E312')
ICON_APP=$(printf '%b' '\U000E037')
ICON_FLATPAK=$(printf '%b' '\U000E1B1')
ICON_USER=$(printf '%b' '\U000E145')

IS_ADMIN=0
is_kayra_admin && IS_ADMIN=1

CANCELLED=0

MOD_LABELS=(
    "Super" "Super+Shift" "Super+Ctrl" "Super+Alt"
    "Super+Ctrl+Shift" "Super+Alt+Shift" "Super+Ctrl+Alt" "Super+Ctrl+Alt+Shift"
    "Ctrl+Alt" "Ctrl+Shift" "Alt+Shift" "Ctrl+Alt+Shift"
    "(Yok)" "Serbest metin..."
)
MOD_VALUES=(
    "Mod4" "Mod4+Shift" "Mod4+Control" "Mod4+Mod1"
    "Mod4+Control+Shift" "Mod4+Mod1+Shift" "Mod4+Control+Mod1" "Mod4+Control+Mod1+Shift"
    "Control+Mod1" "Control+Shift" "Mod1+Shift" "Control+Mod1+Shift"
    "" "__FREE__"
)

WORK=""

# ---------------------------------------------------------------------------
# Small helpers
# ---------------------------------------------------------------------------

width_of() {
    printf '%s\n' "$@" | awk '{ n = length($0) - 1 + 3; if (n > m) m = n } END { print m+0 }'
}

show_short_menu() {
    local prompt=$1
    shift
    local -a lines=("$@")
    local width

    [[ ${#lines[@]} -gt 0 ]] || return 1
    width=$(width_of "${lines[@]}")
    pkill -x fuzzel 2>/dev/null || true
    local out rc
    out=$(printf '%s\n' "${lines[@]}" |
        fuzzel --dmenu --anchor=top-right --log-no-syslog \
            --minimal-lines --lines="${#lines[@]}" --width="$width" --hide-prompt)
    rc=$?
    if (( rc != 0 )) || [[ -z $out ]]; then
        CANCELLED=1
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
    local width

    [[ ${#lines[@]} -gt 0 ]] || return 1
    width=$(width_of "${lines[@]}")
    pkill -x fuzzel 2>/dev/null || true
    local out rc
    out=$(printf '%s\n' "${lines[@]}" |
        fuzzel --dmenu --anchor=top-right --log-no-syslog \
            --width="$width" --prompt="$prompt")
    rc=$?
    if (( rc != 0 )) || [[ -z $out ]]; then
        CANCELLED=1
        MENU_RESULT=""
        return 1
    fi
    MENU_RESULT=$out
    return 0
}

ask_text() {
    local prompt=$1
    pkill -x fuzzel 2>/dev/null || true
    fuzzel --dmenu --anchor=top-right --prompt-only="$prompt" \
        --log-no-syslog --minimal-lines 2>/dev/null || true
}

trim() {
    local s=$1
    s="${s#"${s%%[![:space:]]*}"}"
    s="${s%"${s##*[![:space:]]}"}"
    printf '%s' "$s"
}

notify_msg() {
    notify_info "${MSG[NOTIFY_TITLE]}" "$1"
}

notify_err() {
    notify_error "${MSG[NOTIFY_TITLE]}" "$1"
}

# ---------------------------------------------------------------------------
# Draft and state
# ---------------------------------------------------------------------------

load_work() {
    local dir
    dir=$(dirname -- "$DRAFT")
    mkdir -p -- "$dir" || return 1
    chmod 0700 -- "$dir" 2>/dev/null || true

    if [[ -f $DRAFT ]] && jq -e '.state' "$DRAFT" >/dev/null 2>&1; then
        jq -c '.state' "$DRAFT" >"$WORK" || return 1
    else
        keybind_ensure_state || return 1
        jq -c '.' "$STATE" >"$WORK" || return 1
    fi
    chmod 0600 -- "$WORK" 2>/dev/null || true
}

save_draft() {
    local tmp
    mkdir -p -- "$(dirname -- "$DRAFT")" || return 1
    chmod 0700 -- "$(dirname -- "$DRAFT")" 2>/dev/null || true
    tmp=$(mktemp "${TMPDIR:-/tmp}/kayra-keybindings.XXXXXX") || return 1
    if ! jq -n --slurpfile s "$WORK" '{version:1,state:$s[0]}' >"$tmp"; then
        rm -f -- "$tmp"
        return 1
    fi
    chmod 0600 -- "$tmp" 2>/dev/null || true
    mv -f -- "$tmp" "$DRAFT" || {
        rm -f -- "$tmp"
        return 1
    }
}

discard_draft() {
    rm -f -- "$DRAFT"
}

have_draft() {
    [[ -f $DRAFT ]]
}

changed_ids() {
    keybind_changed_ids "$STATE" "$DRAFT"
}

work_override_set() {
    local id=$1 binding=$2 tmp
    tmp=$(mktemp "${TMPDIR:-/tmp}/kayra-keybindings.XXXXXX") || return 1
    jq --arg id "$id" --arg b "$binding" '.overrides[$id] = $b' "$WORK" >"$tmp" || {
        rm -f -- "$tmp"; return 1;
    }
    mv -f -- "$tmp" "$WORK"
}

work_override_del() {
    local id=$1 tmp
    tmp=$(mktemp "${TMPDIR:-/tmp}/kayra-keybindings.XXXXXX") || return 1
    jq --arg id "$id" 'del(.overrides[$id])' "$WORK" >"$tmp" || {
        rm -f -- "$tmp"; return 1;
    }
    mv -f -- "$tmp" "$WORK"
}

work_app_set() {
    local id=$1 name=$2 command=$3 binding=$4 custom=$5 tmp
    tmp=$(mktemp "${TMPDIR:-/tmp}/kayra-keybindings.XXXXXX") || return 1
    jq --arg id "$id" --arg name "$name" --arg command "$command" \
        --arg binding "$binding" --argjson custom "$custom" '
            .apps = ((.apps // []) | map(select(.id != $id)) +
                [{id:$id, name:$name, command:$command, binding:$binding, custom:$custom}])
        ' "$WORK" >"$tmp" || {
        rm -f -- "$tmp"; return 1;
    }
    mv -f -- "$tmp" "$WORK"
}

work_app_remove() {
    local id=$1 tmp
    tmp=$(mktemp "${TMPDIR:-/tmp}/kayra-keybindings.XXXXXX") || return 1
    jq --arg id "$id" '.apps = [.apps[] | select(.id != $id)]' "$WORK" >"$tmp" || {
        rm -f -- "$tmp"; return 1;
    }
    mv -f -- "$tmp" "$WORK"
}

# ---------------------------------------------------------------------------
# Names, keys, used combinations
# ---------------------------------------------------------------------------

entry_name() {
    local kind=$1 id=$2 name_ref=$3 name=$4
    if [[ $kind == tool ]]; then
        printf '%s (Kayra)' "$(keybind_resolve_name "$name_ref")"
    else
        printf '%s' "$name"
    fi
}

validate_combo() {
    local combo=$1 tmp
    [[ -n $combo ]] || return 1
    tmp=$(mktemp "${TMPDIR:-/tmp}/kayra-combo.XXXXXX") || return 1
    printf 'bindsym %s exec true\n' "$combo" >"$tmp" || {
        rm -f -- "$tmp"; return 1;
    }
    if sway -C -c "$tmp" >/dev/null 2>&1; then
        rm -f -- "$tmp"
        return 0
    fi
    rm -f -- "$tmp"
    return 1
}

read_keys() {
    [[ -f $KEYBINDINGS_KEYS ]] || return 1
    awk 'NF && $0 !~ /^[[:space:]]*#/' "$KEYBINDINGS_KEYS"
}

# Print the combos of a Sway config file, expanding $variables from set lines.
config_bind_combos() {
    local file=$1
    [[ -f $file ]] || return 0
    awk '
        function expand(s,   out, pre, name, val) {
            out = ""
            while (match(s, /\$[A-Za-z0-9_]+/)) {
                pre = substr(s, 1, RSTART - 1)
                name = substr(s, RSTART + 1, RLENGTH - 1)
                val = (name in vars) ? vars[name] : ""
                out = out pre val
                s = substr(s, RSTART + RLENGTH)
            }
            return out s
        }
        /^[ \t]*set[ \t]+\$/ {
            line = $0
            sub(/^[ \t]*set[ \t]+/, "", line)
            split(line, a, /[ \t]+/)
            name = a[1]; sub(/^\$/, "", name)
            val = line; sub(/^[^ \t]+[ \t]+/, "", val)
            gsub(/^"|"$/, "", val)
            vars[name] = val
            next
        }
        /^[ \t]*mode[ \t]+"/ { inmode = 1; next }
        inmode { if ($0 ~ /^[ \t]*}/) inmode = 0; next }
        /^[ \t]*bindsym[ \t]/ {
            line = $0
            sub(/^[ \t]*bindsym[ \t]+/, "", line)
            n = split(line, a, /[ \t]+/)
            combo = ""
            for (i = 1; i <= n; i++) {
                if (a[i] ~ /^--/) continue
                combo = a[i]
                break
            }
            if (combo != "") print expand(combo)
            next
        }
        /^[ \t]*unbindsym[ \t]/ {
            line = $0
            sub(/^[ \t]*unbindsym[ \t]+/, "", line)
            split(line, a, /[ \t]+/)
            print "UNBIND\t" expand(a[1])
        }
    ' "$file"
}

build_used_map() {
    local exclude=${1:-}
    local id binding combo file
    declare -gA USED_MAP=()

    # Unmanaged Sway bindings first; managed entries below override the owner.
    while IFS= read -r combo; do
        [[ -n $combo ]] || continue
        if [[ $combo == UNBIND$'\t'* ]]; then
            combo=${combo#*$'\t'}
            unset "USED_MAP[${combo,,}]"
        else
            combo=$(keybind_canonicalize "$combo")
            USED_MAP[${combo,,}]=Sway
        fi
    done < <(config_bind_combos "$SWAY_CONFIG")

    for file in /etc/sway/config.d/*.conf; do
        [[ -f $file ]] || continue
        while IFS= read -r combo; do
            [[ -n $combo ]] || continue
            if [[ $combo == UNBIND$'\t'* ]]; then
                combo=${combo#*$'\t'}
                unset "USED_MAP[${combo,,}]"
            else
                combo=$(keybind_canonicalize "$combo")
                USED_MAP[${combo,,}]=Sway
            fi
        done < <(config_bind_combos "$file")
    done

    while IFS=$'\t' read -r id binding; do
        [[ -n $id && -n $binding ]] || continue
        [[ -n $exclude && $id == "$exclude" ]] && continue
        combo=$(keybind_canonicalize "$binding")
        USED_MAP[${combo,,}]=$id
    done < <(keybind_effective_json "$WORK" |
        jq -r --argjson admin "$IS_ADMIN" '
            .[] | select(.binding != null and .binding != "") |
            select(.admin != true or $admin == 1) |
            [.id,.binding] | @tsv')

    if [[ -n $exclude ]]; then
        local own_default own_binding own_combo
        own_default=$(jq -r --arg id "$exclude" \
            '.actions[] | select(.id == $id) | .default // ""' "$CATALOG" 2>/dev/null)
        own_binding=$(keybind_get "$exclude" "$WORK")
        if [[ -n $own_default ]]; then
            own_combo=$(keybind_canonicalize "$own_default")
            unset "USED_MAP[${own_combo,,}]"
        fi
        if [[ -n $own_binding ]]; then
            own_combo=$(keybind_canonicalize "$own_binding")
            unset "USED_MAP[${own_combo,,}]"
        fi
    fi
}

select_modifier() {
    local selected
    show_short_menu "" "${MOD_LABELS[@]}" || return 1
    selected=$MENU_RESULT
    [[ -n $selected ]] || return 1
    local i
    for i in "${!MOD_LABELS[@]}"; do
        if [[ ${MOD_LABELS[$i]} == "$selected" ]]; then
            SELECTED_MOD=${MOD_VALUES[$i]}
            return 0
        fi
    done
    return 1
}

select_key() {
    local mods=$1
    local key combo canonical line
    local -a lines=()

    build_used_map "${2:-}"
    while IFS= read -r key; do
        [[ -n $key ]] || continue
        if [[ -n $mods ]]; then
            combo="$mods+$key"
        else
            combo=$key
        fi
        canonical=$(keybind_canonicalize "$combo")
        [[ -n ${USED_MAP[${canonical,,}]:-} ]] && continue
        lines+=("$key")
    done < <(read_keys)

    if [[ ${#lines[@]} -eq 0 ]]; then
        notify_msg "${MSG[MSG_NO_FREE_KEYS]}"
        return 1
    fi

    show_search_menu "${MSG[PROMPT_KEY]}" "${lines[@]}" || return 1
    line=$MENU_RESULT
    [[ -n $line ]] || return 1
    if [[ -n $mods ]]; then
        printf '%s+%s' "$mods" "$line"
    else
        printf '%s' "$line"
    fi
}

select_shortcut() {
    local exclude=${1:-}
    local mods key free combo

    select_modifier || return 1
    if [[ $SELECTED_MOD == "__FREE__" ]]; then
        free=$(ask_text "${MSG[PROMPT_SHORTCUT]}")
        free=$(trim "$free")
        [[ -n $free ]] || return 1
        combo=$(keybind_canonicalize "$free")
        build_used_map "$exclude"
        if [[ -n ${USED_MAP[${combo,,}]:-} ]]; then
            notify_err "${MSG[MSG_CONFLICT]}"
            return 1
        fi
    else
        mods=$SELECTED_MOD
        key=$(select_key "$mods" "$exclude") || return 1
        combo=$(keybind_canonicalize "$key")
    fi

    if ! validate_combo "$combo"; then
        notify_err "${MSG[MSG_INVALID]}"
        return 1
    fi
    SELECTED_COMBO=$combo
    return 0
}

# ---------------------------------------------------------------------------
# Installed applications
# ---------------------------------------------------------------------------

locale_tags() {
    local loc=${LC_MESSAGES:-${LANG:-}}
    loc=${loc%%.*}
    loc=${loc%@*}
    if [[ -n $loc ]]; then
        printf '%s %s' "$loc" "${loc%%_*}"
    fi
}

desktop_info() {
    local file=$1 tags
    tags=$(locale_tags)
    awk -v tags="$tags" '
        function unesc(s) {
            gsub(/\\n/, " ", s); gsub(/\\t/, " ", s); gsub(/\\s/, " ", s)
            return s
        }
        BEGIN {
            ntags = split(tags, t, " ")
            name = ""; type = ""; nodisplay = 0; hidden = 0
            in_desktop = 0; best = 9999
        }
        /^\[/ { in_desktop = ($0 == "[Desktop Entry]"); next }
        !in_desktop { next }
        /^Type=/ { type = substr($0, 6); next }
        /^NoDisplay=/ { nodisplay = (tolower(substr($0, 11)) == "true"); next }
        /^Hidden=/ { hidden = (tolower(substr($0, 8)) == "true"); next }
        /^Name=/ {
            if (best > 1000) { name = substr($0, 6); best = 1000 }
            next
        }
        /^Name\[/ {
            key = substr($0, 6)
            sub(/\]$/, "", key)
            rank = 0
            for (i = 1; i <= ntags; i++)
                if (key == t[i]) { rank = i; break }
            if (rank > 0 && rank < best) {
                best = rank
                name = substr($0, index($0, "=") + 1)
            }
            next
        }
        END { print unesc(name) "\t" type "\t" nodisplay "\t" hidden }
    ' "$file"
}

collect_apps() {
    local dir file id info name type nodisplay hidden kind command
    local -A seen=()
    local -a dirs=(
        "${XDG_DATA_HOME:-$HOME/.local/share}/applications"
        "$HOME/.local/share/applications"
        "/usr/local/share/applications"
        "/usr/share/applications"
        "$HOME/.local/share/flatpak/exports/share/applications"
        "/var/lib/flatpak/exports/share/applications"
    )

    for dir in "${dirs[@]}"; do
        [[ -d $dir ]] || continue
        while IFS= read -r -d '' file; do
            id="app:$(basename "$file")"
            [[ -n ${seen[$id]:-} ]] && continue
            seen[$id]=1

            info=$(desktop_info "$file")
            IFS=$'\t' read -r name type nodisplay hidden <<<"$info"
            [[ $type == Application ]] || continue
            [[ $nodisplay == 1 || $hidden == 1 ]] && continue
            [[ -n $name ]] || continue

            if [[ $dir == *flatpak* ]]; then
                kind=flatpak
            else
                kind=app
            fi
            command="gtk-launch $(basename "$file")"
            printf '%s\t%s\t%s\t%s\n' "$kind" "$id" "$name" "$command"
        done < <(find "$dir" -maxdepth 1 -type f -name '*.desktop' -print0 2>/dev/null)
    done
}

# ---------------------------------------------------------------------------
# Application selection
# ---------------------------------------------------------------------------

declare -a APP_LINES=() APP_KINDS=() APP_IDS=() APP_NAMES=() APP_COMMANDS=()

select_application() {
    local rows_file line selected i
    local kind id name name_ref command custom binding
    local icon
    local -a lines=()

    rows_file=$(mktemp "${TMPDIR:-/tmp}/kayra-apps.XXXXXX") || return 1

    # Project tools from the catalog (resolved to their existing i18n names).
    while IFS=$'\t' read -r id name_ref command; do
        [[ -n $id ]] || continue
        name=$(keybind_resolve_name "$name_ref")
        printf 'tool\t%s\t%s (Kayra)\t%s\n' "$id" "$name" "$command" >>"$rows_file"
    done < <(keybind_effective_json "$WORK" |
        jq -r --argjson admin "$IS_ADMIN" '
            .[] | select(.kind == "tool") |
            select(.admin != true or $admin == 1) |
            [.id, (.name_ref // ""), (.command // "")] | @tsv
        ')

    # User applications from the draft.
    jq -r '.apps[]? | select(.custom == true) |
        ["user", .id, .name, .command] | @tsv' "$WORK" >>"$rows_file"

    # Installed and Flatpak applications.
    collect_apps >>"$rows_file"

    # Fixed "write a command" entry first.
    lines+=("${ICON_ADD} ${MSG[ACTION_ADD_COMMAND]}")
    APP_LINES=("${lines[@]}")
    APP_KINDS=("__add_command__")
    APP_IDS=("")
    APP_NAMES=("")
    APP_COMMANDS=("")

    while IFS=$'\t' read -r kind id name command; do
        [[ -n $kind && -n $id && -n $name ]] || continue
        case "$kind" in
            tool)    icon=$ICON_TOOL ;;
            flatpak) icon=$ICON_FLATPAK ;;
            user)    icon=$ICON_USER ;;
            *)       icon=$ICON_APP ;;
        esac
        APP_LINES+=("$icon $name")
        APP_KINDS+=("$kind")
        APP_IDS+=("$id")
        APP_NAMES+=("$name")
        APP_COMMANDS+=("$command")
    done < <(sort -f -t$'\t' -k3,3 "$rows_file")

    rm -f -- "$rows_file"

    show_search_menu "${MSG[PROMPT_APPLICATION]}" "${APP_LINES[@]}" || return 1
    selected=$MENU_RESULT
    [[ -n $selected ]] || return 1

    for i in "${!APP_LINES[@]}"; do
        if [[ ${APP_LINES[$i]} == "$selected" ]]; then
            SELECTED_KIND=${APP_KINDS[$i]}
            SELECTED_ID=${APP_IDS[$i]}
            SELECTED_NAME=${APP_NAMES[$i]}
            SELECTED_COMMAND=${APP_COMMANDS[$i]}
            return 0
        fi
    done
    return 1
}

# ---------------------------------------------------------------------------
# Assignment and editing
# ---------------------------------------------------------------------------

prompt_new_command() {
    local name command
    name=$(ask_text "${MSG[PROMPT_NAME]}")
    name=$(trim "$name")
    [[ -n $name ]] || return 1
    command=$(ask_text "${MSG[PROMPT_COMMAND]}")
    command=$(trim "$command")
    [[ -n $command ]] || return 1
    SELECTED_KIND=user
    SELECTED_ID="c_$(date +%s)_$RANDOM"
    SELECTED_NAME=$name
    SELECTED_COMMAND=$command
}

assign_binding() {
    local kind=$1 id=$2 name=$3 command=$4 binding=$5
    local custom=false

    if [[ $kind == tool ]]; then
        work_override_set "$id" "$binding" || return 1
    else
        [[ $kind == user ]] && custom=true
        work_app_set "$id" "$name" "$command" "$binding" "$custom" || return 1
    fi
    return 0
}

cmd_add_key() {
    local kind id name command binding

    select_shortcut || return 1
    binding=$SELECTED_COMBO

    select_application || return 1
    kind=$SELECTED_KIND
    id=$SELECTED_ID
    name=$SELECTED_NAME
    command=$SELECTED_COMMAND

    if [[ $kind == "__add_command__" ]]; then
        prompt_new_command || return 1
        kind=$SELECTED_KIND
        id=$SELECTED_ID
        name=$SELECTED_NAME
        command=$SELECTED_COMMAND
    fi

    assign_binding "$kind" "$id" "$name" "$command" "$binding" || return 1
    save_draft || return 1
    notify_msg "$(i18n_template "${MSG[MSG_ASSIGNED]}" NAME="$name" SHORTCUT="$(keybind_display "$binding")")"
    return 0
}

cmd_add_app_shortcut() {
    local kind id name command binding

    select_application || return 1
    kind=$SELECTED_KIND
    id=$SELECTED_ID
    name=$SELECTED_NAME
    command=$SELECTED_COMMAND

    if [[ $kind == "__add_command__" ]]; then
        prompt_new_command || return 1
        kind=$SELECTED_KIND
        id=$SELECTED_ID
        name=$SELECTED_NAME
        command=$SELECTED_COMMAND
    fi

    select_shortcut "$id" || return 1
    binding=$SELECTED_COMBO

    assign_binding "$kind" "$id" "$name" "$command" "$binding" || return 1
    save_draft || return 1
    notify_msg "$(i18n_template "${MSG[MSG_ASSIGNED]}" NAME="$name" SHORTCUT="$(keybind_display "$binding")")"
    return 0
}

edit_action() {
    local kind=$1 id=$2 name=$3 command=$4 binding=$5
    local selected new_binding new_name new_command
    local -a lines=(
        "${ICON_EDIT} ${MSG[ACTION_CHANGE_KEY]}"
        "${ICON_DELETE} ${MSG[ACTION_REMOVE_KEY]}"
    )

    if [[ $kind == user ]]; then
        lines+=("${ICON_EDIT} ${MSG[ACTION_EDIT_NAME]}")
        lines+=("${ICON_EDIT} ${MSG[ACTION_EDIT_COMMAND]}")
        lines+=("${ICON_DELETE} ${MSG[ACTION_DELETE]}")
    fi
    lines+=("${ICON_BACK} ${MSG[ACTION_BACK]}")

    show_short_menu "" "${lines[@]}" || return 1
    selected=$MENU_RESULT
    [[ -n $selected ]] || return 1

    case "${selected#* }" in
        "${MSG[ACTION_CHANGE_KEY]}")
            select_shortcut "$id" || return 1
            new_binding=$SELECTED_COMBO
            assign_binding "$kind" "$id" "$name" "$command" "$new_binding" || return 1
            save_draft || return 1
            notify_msg "$(i18n_template "${MSG[MSG_ASSIGNED]}" NAME="$name" SHORTCUT="$(keybind_display "$new_binding")")"
            ;;
        "${MSG[ACTION_REMOVE_KEY]}")
            if [[ $kind == tool ]]; then
                local default
                default=$(jq -r --arg id "$id" '.actions[] | select(.id == $id) | .default // ""' "$CATALOG")
                if [[ -n $default ]]; then
                    work_override_set "$id" "" || return 1
                else
                    work_override_del "$id" || return 1
                fi
            else
                if [[ $kind == user ]]; then
                    work_app_set "$id" "$name" "$command" "" true || return 1
                else
                    work_app_set "$id" "$name" "$command" "" false || return 1
                fi
            fi
            save_draft || return 1
            notify_msg "${MSG[MSG_REMOVED]}"
            ;;
        "${MSG[ACTION_EDIT_NAME]}")
            new_name=$(ask_text "${MSG[PROMPT_NAME]}")
            new_name=$(trim "$new_name")
            [[ -n $new_name ]] || return 1
            work_app_set "$id" "$new_name" "$command" "$binding" true || return 1
            save_draft || return 1
            notify_msg "${MSG[MSG_UPDATED]}"
            ;;
        "${MSG[ACTION_EDIT_COMMAND]}")
            new_command=$(ask_text "${MSG[PROMPT_COMMAND]}")
            new_command=$(trim "$new_command")
            [[ -n $new_command ]] || return 1
            work_app_set "$id" "$name" "$new_command" "$binding" true || return 1
            save_draft || return 1
            notify_msg "${MSG[MSG_UPDATED]}"
            ;;
        "${MSG[ACTION_DELETE]}")
            work_app_remove "$id" || return 1
            save_draft || return 1
            notify_msg "${MSG[MSG_DELETED]}"
            ;;
        "${MSG[ACTION_BACK]}")
            return 0
            ;;
    esac
    return 0
}

cmd_edit_shortcuts() {
    local rows_file selected i line display binding id kind name command custom
    local -a lines=() ids=() kinds=() names=() commands=() bindings=()
    local -a changed=()
    mapfile -t changed < <(changed_ids)

    rows_file=$(mktemp "${TMPDIR:-/tmp}/kayra-assigned.XXXXXX") || return 1
    keybind_effective_json "$WORK" |
        jq -r --argjson admin "$IS_ADMIN" '
            .[] | select(.binding != null and .binding != "") |
            select(.admin != true or $admin == 1) |
            [.binding, .id, .kind, (.name_ref // "-"), (.name // "-"), (.command // "-"), (.custom // false)] | @tsv' \
        >>"$rows_file"

    while IFS=$'\t' read -r binding id kind name_ref name command custom; do
        [[ -n $binding ]] || continue
        [[ $name_ref == "-" ]] && name_ref=""
        [[ $name == "-" ]] && name=""
        [[ $command == "-" ]] && command=""
        if [[ $kind == tool ]]; then
            name=$(keybind_resolve_name "$name_ref")
            name="$name (Kayra)"
        fi
        display=$(keybind_display "$binding")
        line="$display — $name"
        for i in "${changed[@]}"; do
            if [[ $i == "$id" ]]; then
                line+=" ${ICON_EDIT}"
                break
            fi
        done
        lines+=("$line")
        ids+=("$id")
        kinds+=("$kind")
        names+=("$name")
        commands+=("$command")
        bindings+=("$binding")
    done < <(sort -f -t$'\t' -k1,1 "$rows_file")
    rm -f -- "$rows_file"

    if [[ ${#lines[@]} -eq 0 ]]; then
        notify_msg "${MSG[MSG_NO_ASSIGNED]}"
        return 1
    fi

    show_search_menu "${MSG[PROMPT_EDIT]}" "${lines[@]}" || return 1
    selected=$MENU_RESULT
    [[ -n $selected ]] || return 1

    for i in "${!lines[@]}"; do
        if [[ ${lines[$i]} == "$selected" ]]; then
            edit_action "${kinds[$i]}" "${ids[$i]}" "${names[$i]}" \
                "${commands[$i]}" "${bindings[$i]}"
            return $?
        fi
    done
    return 1
}

# ---------------------------------------------------------------------------
# Apply
# ---------------------------------------------------------------------------

ensure_sway_include() {
    [[ -f $SWAY_CONFIG ]] || return 0
    grep -q 'include ~/.config/sway/keybindings.conf' "$SWAY_CONFIG" && return 0
    printf '\n# Kayra OS keyboard shortcut overrides\ninclude ~/.config/sway/keybindings.conf\n' >>"$SWAY_CONFIG"
}

generate_include() {
    local out=$1 binding default locked command kind id admin
    local default_present combo file
    local -A base=()

    # Collect the bindings already present in the base Sway config. This keeps
    # the generated file free of "unbindsym" errors for keys that do not exist
    # in an older user config.
    while IFS= read -r combo; do
        [[ -n $combo ]] || continue
        [[ $combo == UNBIND$'\t'* ]] && continue
        combo=$(keybind_canonicalize "$combo")
        base[${combo,,}]=1
    done < <(config_bind_combos "$SWAY_CONFIG")
    for file in /etc/sway/config.d/*.conf; do
        [[ -f $file ]] || continue
        while IFS= read -r combo; do
            [[ -n $combo ]] || continue
            [[ $combo == UNBIND$'\t'* ]] && continue
            combo=$(keybind_canonicalize "$combo")
            base[${combo,,}]=1
        done < <(config_bind_combos "$file")
    done

    {
        printf '# Generated by kayra-keybinding-settings.sh. Do not edit.\n\n'
        keybind_effective_json "$WORK" | jq -c '.[]' | while IFS= read -r entry; do
            kind=$(jq -r '.kind' <<<"$entry")
            id=$(jq -r '.id' <<<"$entry")
            admin=$(jq -r '.admin // false' <<<"$entry")
            [[ $admin == true && $IS_ADMIN -eq 0 ]] && continue
            binding=$(jq -r '.binding // ""' <<<"$entry")
            if [[ $kind == tool ]]; then
                default=$(jq -r '.default // ""' <<<"$entry")
                locked=$(jq -r '.locked // false' <<<"$entry")
                command=$(jq -r '.command // ""' <<<"$entry")
                default_present=0
                if [[ -n $default ]]; then
                    local dcanon
                    dcanon=$(keybind_canonicalize "$default")
                    [[ -n ${base[${dcanon,,}]:-} ]] && default_present=1
                fi

                if [[ -z $binding ]]; then
                    [[ $default_present -eq 1 ]] && printf 'unbindsym %s\n' "$default"
                elif [[ -n $default && $binding == "$default" ]]; then
                    # Keep the base binding when it already exists.
                    if [[ $default_present -eq 0 ]]; then
                        if [[ $locked == true ]]; then
                            printf 'bindsym --locked %s %s\n' "$binding" "$command"
                        else
                            printf 'bindsym %s %s\n' "$binding" "$command"
                        fi
                    fi
                else
                    [[ $default_present -eq 1 ]] && printf 'unbindsym %s\n' "$default"
                    if [[ $locked == true ]]; then
                        printf 'bindsym --locked %s %s\n' "$binding" "$command"
                    else
                        printf 'bindsym %s %s\n' "$binding" "$command"
                    fi
                fi
            elif [[ -n $binding ]]; then
                printf 'bindsym %s exec /usr/local/bin/kayra-keybinding-settings.sh run-app %s\n' \
                    "$binding" "$id"
            fi
        done
    } >"$out"
}

waybar_dirty() {
    local id
    local -a changed=()
    mapfile -t changed < <(changed_ids)
    for id in "${changed[@]}"; do
        case "$id" in
            APP_MENU|SYSTEM_MENU|USER_MENU|POWER_MENU|CLIPBOARD_MENU|CONTROL_CENTER|PRESENTATION_MODE|POWER_MODE_MENU|REMOVABLE_MENU)
                return 0
                ;;
        esac
    done
    return 1
}

apply_draft() {
    local old_include tmp_include include_changed=0 wb_dirty=0
    local old_state

    if ! have_draft; then
        notify_msg "${MSG[MSG_NO_CHANGES]}"
        return 1
    fi

    if ! jq -e '.state' "$DRAFT" >/dev/null 2>&1; then
        notify_err "${MSG[MSG_DRAFT_CORRUPT]}"
        return 1
    fi

    old_include=$(mktemp "${TMPDIR:-/tmp}/kayra-include.XXXXXX") || return 1
    old_state=$(mktemp "${TMPDIR:-/tmp}/kayra-state.XXXXXX") || return 1
    tmp_include=$(mktemp "${TMPDIR:-/tmp}/kayra-include.XXXXXX") || {
        rm -f -- "$old_include" "$old_state"
        return 1
    }

    [[ -f $SWAY_INCLUDE ]] && cp -- "$SWAY_INCLUDE" "$old_include" || : >"$old_include"
    [[ -f $STATE ]] && cp -- "$STATE" "$old_state" || : >"$old_state"

    ensure_sway_include
    generate_include "$tmp_include" || {
        rm -f -- "$old_include" "$old_state" "$tmp_include"
        notify_err "${MSG[MSG_WRITE_FAILED]}"
        return 1
    }

    if [[ -f $SWAY_INCLUDE ]] && cmp -s -- "$tmp_include" "$SWAY_INCLUDE"; then
        include_changed=0
    else
        include_changed=1
    fi

    mkdir -p -- "$(dirname -- "$SWAY_INCLUDE")" 2>/dev/null || true
    mv -f -- "$tmp_include" "$SWAY_INCLUDE" || {
        rm -f -- "$old_include" "$old_state"
        notify_err "${MSG[MSG_WRITE_FAILED]}"
        return 1
    }

    local sway_out
    if ! sway_out=$(sway -C -c "$SWAY_CONFIG" 2>&1) || grep -q '\[ERROR\]' <<<"$sway_out"; then
        cp -- "$old_include" "$SWAY_INCLUDE" 2>/dev/null || rm -f -- "$SWAY_INCLUDE"
        rm -f -- "$old_include" "$old_state"
        notify_err "${MSG[MSG_APPLY_FAILED]}"
        return 1
    fi

    waybar_dirty && wb_dirty=1

    tmp_include=$(mktemp "${TMPDIR:-/tmp}/kayra-state.XXXXXX") || {
        cp -- "$old_include" "$SWAY_INCLUDE" 2>/dev/null || true
        rm -f -- "$old_include" "$old_state"
        return 1
    }
    jq -c '.' "$WORK" >"$tmp_include" || {
        cp -- "$old_include" "$SWAY_INCLUDE" 2>/dev/null || true
        rm -f -- "$old_include" "$old_state" "$tmp_include"
        return 1
    }
    chmod 0600 -- "$tmp_include" 2>/dev/null || true
    mv -f -- "$tmp_include" "$STATE" || {
        cp -- "$old_include" "$SWAY_INCLUDE" 2>/dev/null || true
        rm -f -- "$old_include" "$old_state"
        return 1
    }

    if (( include_changed )); then
        swaymsg reload >/dev/null 2>&1 || true
    fi

    if (( wb_dirty )); then
        "$WAYBAR_BUILDER" >/dev/null 2>&1 || true
        pkill -SIGUSR2 -x waybar 2>/dev/null || true
    fi

    rm -f -- "$old_include" "$old_state"
    discard_draft
    notify_msg "${MSG[MSG_APPLIED]}"
    return 0
}

# ---------------------------------------------------------------------------
# Menus
# ---------------------------------------------------------------------------

main_menu() {
    local selected count=0 apply_line
    local -a lines=()
    local -a ids=()

    while :; do
        count=0
        if have_draft; then
            mapfile -t ids < <(changed_ids)
            count=${#ids[@]}
        fi

        lines=()
        if (( count > 0 )); then
            apply_line="${ICON_APPLY} $(i18n_template "${MSG[ACTION_APPLY_COUNT]}" COUNT="$count")"
        else
            apply_line="${ICON_APPLY} ${MSG[ACTION_APPLY]}"
        fi
        lines+=("$apply_line")
        lines+=("${ICON_DELETE} ${MSG[ACTION_DISCARD]}")
        lines+=("${ICON_KEY} ${MSG[ACTION_ADD_KEY]}")
        lines+=("${ICON_EDIT} ${MSG[ACTION_EDIT_SHORTCUTS]}")
        lines+=("${ICON_ADD} ${MSG[ACTION_ADD_APP_SHORTCUT]}")

        show_short_menu "" "${lines[@]}" || exit 0
        selected=$MENU_RESULT
        [[ -n $selected ]] || exit 0

        if [[ $selected == "$apply_line" ]]; then
            apply_draft && exit 0
            continue
        fi

        case "${selected#* }" in
            "${MSG[ACTION_DISCARD]}")
                discard_draft
                notify_msg "${MSG[MSG_DISCARDED]}"
                exit 0
                ;;
            "${MSG[ACTION_ADD_KEY]}")
                CANCELLED=0
                cmd_add_key || true
                (( CANCELLED )) && exit 0
                ;;
            "${MSG[ACTION_EDIT_SHORTCUTS]}")
                CANCELLED=0
                cmd_edit_shortcuts || true
                (( CANCELLED )) && exit 0
                ;;
            "${MSG[ACTION_ADD_APP_SHORTCUT]}")
                CANCELLED=0
                cmd_add_app_shortcut || true
                (( CANCELLED )) && exit 0
                ;;
        esac
    done
}

run_app() {
    local id=${1:-} command
    [[ -n $id ]] || exit 2
    command=$(jq -r --arg id "$id" '.apps[]? | select(.id == $id) | .command // ""' "$STATE" 2>/dev/null)
    [[ -n $command ]] || exit 1
    setsid -f bash -c "$command" </dev/null >/dev/null 2>&1
}

# ---------------------------------------------------------------------------
# Entry point
# ---------------------------------------------------------------------------

main() {
    WORK=$(mktemp "${TMPDIR:-/tmp}/kayra-work.XXXXXX") || exit 1
    trap 'rm -f -- "$WORK"' EXIT

    case "${1:-ui}" in
        ui)
            load_work || {
                notify_err "${MSG[MSG_READ_FAILED]}"
                exit 1
            }
            main_menu
            ;;
        get)
            keybind_ensure_state
            keybind_get "${2:-}" "$STATE"
            ;;
        run-app)
            keybind_ensure_state
            run_app "${2:-}"
            ;;
        *)
            printf 'Usage: %s {ui|get <id>|run-app <id>}\n' "$(basename "$0")" >&2
            exit 2
            ;;
    esac
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
    main "$@"
fi
