#!/usr/bin/env bash
#
# keybindings.sh - Kayra OS keyboard shortcut helpers (source it; do not execute it).
#
# Reads the system shortcut catalog and the user state and provides:
#
#   keybind_ensure_state
#       Create the user state file when it does not exist.
#   keybind_effective_json [state-file]
#       Print the merged tool + application list as JSON.
#   keybind_get <id> [state-file]
#       Print the effective shortcut of one action (empty when unassigned).
#   keybind_display <combo>
#       Print a user friendly shortcut, for example Mod4+Control+s -> Super+Ctrl+s.
#   keybind_canonicalize <combo>
#       Normalize modifier names and order for Sway.
#   keybind_changed_ids <committed-state> <draft-file>
#       Print the ids whose state differs between the two files. Shadow
#       records are compared as well; "__shadow__" is printed when only the
#       shadow map changes.
#   keybind_tooltip <id> [state-file]
#       Print a localized tooltip line for Waybar.
#
# The catalog is read-only data under /usr/local/share/kayra/data. The user
# state is ~/.config/kayra/keybindings.json. Neither file is written here.
#
# Used commands: jq, awk, sed, printf, tr, paste, head
#

KEYBINDINGS_CATALOG=${KEYBINDINGS_CATALOG:-/usr/local/share/kayra/data/keybindings-catalog.json}
KEYBINDINGS_STATE=${KEYBINDINGS_STATE:-$HOME/.config/kayra/keybindings.json}
KEYBINDINGS_KEYS=${KEYBINDINGS_KEYS:-/usr/local/share/kayra/data/keybindings-keys.txt}
KEYBINDINGS_DRAFT=${KEYBINDINGS_DRAFT:-${XDG_STATE_HOME:-$HOME/.local/state}/kayra/keybindings-draft.json}

# shellcheck source=/dev/null
. /usr/local/lib/kayra/i18n.sh 2>/dev/null || true
. /usr/local/lib/kayra/admin.sh 2>/dev/null || true

# Create the default user state file when it does not exist.
keybind_ensure_state() {
    local dir
    dir=$(dirname -- "$KEYBINDINGS_STATE")
    mkdir -p -- "$dir" || return 1
    if [[ ! -f $KEYBINDINGS_STATE ]]; then
        printf '%s\n' '{"version":1,"overrides":{},"apps":[],"shadowed":{}}' >"$KEYBINDINGS_STATE" || return 1
        chmod 0600 -- "$KEYBINDINGS_STATE" 2>/dev/null || true
    fi
}

# Print the name of an action from the catalog name_ref. The catalog names
# point at the existing i18n arrays; this library does not keep a second list
# of project tool names.
keybind_resolve_name() {
    local ref=${1:-}
    local array_name key

    array_name=${ref%%:*}
    key=${ref#*:}

    if [[ -z $array_name || -z $key || $array_name == "$ref" ]]; then
        printf '%s' "$ref"
        return 1
    fi

    declare -n _kb_arr="$array_name" 2>/dev/null || {
        printf '%s' "$key"
        return 1
    }

    if [[ -z ${_kb_arr[$key]:-} ]]; then
        printf '%s' "$key"
        unset -n _kb_arr
        return 1
    fi

    printf '%s' "${_kb_arr[$key]}"
    unset -n _kb_arr
}

# Normalize a shortcut to the modifier names and order used by Sway:
#   Mod4 -> Control -> Mod1 -> Mod2 -> Mod3 -> Mod5 -> Shift -> key
keybind_canonicalize() {
    local combo=${1:-}
    local part lower key="" out=""
    local -a mods=()
    local -A have=()
    local -a order=(Mod4 Control Mod1 Mod2 Mod3 Mod5 Shift)
    local IFS='+'
    local -a parts=()

    [[ -n $combo ]] || return 0
    read -r -a parts <<<"$combo"

    for part in "${parts[@]}"; do
        [[ -n $part ]] || continue
        lower=${part,,}
        case "$lower" in
            super|mod4|\$mod) have[Mod4]=1 ;;
            ctrl|control)   have[Control]=1 ;;
            alt|mod1)       have[Mod1]=1 ;;
            mod2)           have[Mod2]=1 ;;
            mod3)           have[Mod3]=1 ;;
            mod5)           have[Mod5]=1 ;;
            shift)          have[Shift]=1 ;;
            *)              key=$part ;;
        esac
    done

    for part in "${order[@]}"; do
        [[ -n ${have[$part]:-} ]] && mods+=("$part")
    done

    out=$(printf '%s\n' "${mods[@]}" | paste -sd+ -)
    if [[ -n $out && -n $key ]]; then
        printf '%s+%s' "$out" "$key"
    elif [[ -n $out ]]; then
        printf '%s' "$out"
    else
        printf '%s' "$key"
    fi
}

# Printable form used in menus and tooltips.
keybind_display() {
    local canonical part out=""
    local -a parts=()
    local IFS='+'

    canonical=$(keybind_canonicalize "${1:-}")
    read -r -a parts <<<"$canonical"
    for part in "${parts[@]}"; do
        case "$part" in
            Mod4)    part=Super ;;
            Control) part=Ctrl ;;
            Mod1)    part=Alt ;;
        esac
        out+="${out:+$'\x1f'}$part"
    done
    printf '%s' "${out//$'\x1f'/+}"
}

# Print the merged catalog + application list. The optional argument is a
# state file; the default is KEYBINDINGS_STATE.
keybind_effective_json() {
    local state=${1:-$KEYBINDINGS_STATE}

    [[ -f $KEYBINDINGS_CATALOG ]] || {
        printf '[]\n'
        return 1
    }
    [[ -f $state ]] || state=/dev/null

    jq -nc --slurpfile catalog "$KEYBINDINGS_CATALOG" --slurpfile state "$state" '
        ($catalog[0].actions // []) as $tools |
        ($state[0].overrides // {}) as $ov |
        ($state[0].apps // []) as $apps |
        (
          [
            $tools[] | . as $a |
            . + {
              kind: "tool",
              binding: (if ($ov | has($a.id)) then $ov[$a.id] else $a.default end)
            }
          ]
          +
          [
            $apps[] | . + {
              kind: (if .custom == true then "user" else "app" end),
              default: "",
              locked: false,
              admin: false,
              waybar: false
            }
          ]
        )
    '
}

# Print the effective shortcut of one action.
keybind_get() {
    local id=${1:-}
    local state=${2:-$KEYBINDINGS_STATE}

    [[ -n $id ]] || return 1
    keybind_effective_json "$state" |
        jq -r --arg id "$id" '.[] | select(.id == $id) | .binding // ""' |
        head -n1
}

# Print a localized Waybar tooltip line for an action.
keybind_tooltip() {
    local id=${1:-}
    local state=${2:-$KEYBINDINGS_STATE}
    local binding

    local tpl
    if jq -e --arg id "$id" '.actions[] | select(.id == $id and .admin == true)' \
        "$KEYBINDINGS_CATALOG" >/dev/null 2>&1; then
        if ! declare -F is_kayra_admin >/dev/null || ! is_kayra_admin; then
            tpl=${i18n_KEYBINDINGS[TOOLTIP_NONE]:-}
            [[ -n $tpl ]] || tpl='Shortcut: not assigned'
            printf '%s' "$tpl"
            return 0
        fi
    fi
    binding=$(keybind_get "$id" "$state")
    if [[ -z $binding ]]; then
        tpl=${i18n_KEYBINDINGS[TOOLTIP_NONE]:-}
        [[ -n $tpl ]] || tpl='Shortcut: not assigned'
        printf '%s' "$tpl"
        return 0
    fi
    tpl=${i18n_KEYBINDINGS[TOOLTIP_SHORTCUT]:-}
    [[ -n $tpl ]] || tpl='Shortcut: {SHORTCUT}'
    i18n_template "$tpl" "SHORTCUT=$(keybind_display "$binding")"
}

# Print the ids whose state differs between the committed state and the draft.
# The draft file contains {"version":1,"state":{...}}.
keybind_changed_ids() {
    local state=${1:-$KEYBINDINGS_STATE}
    local draft=${2:-$KEYBINDINGS_DRAFT}

    [[ -f $draft ]] || return 0
    if [[ ! -f $state ]]; then
        jq -r '((.state.overrides // {}) | keys[]),
               ((.state.apps // [])[]?.id),
               ((.state.shadowed // {})[] | select(. != "Sway"))' "$draft" | sort -u
        return 0
    fi

    jq -nr --slurpfile s "$state" --slurpfile d "$draft" '
        ($s[0].overrides // {}) as $so |
        ($s[0].apps // []) as $sa |
        ($s[0].shadowed // {}) as $ss |
        ($d[0].state.overrides // {}) as $do |
        ($d[0].state.apps // []) as $da |
        ($d[0].state.shadowed // {}) as $ds |

        (
          (($so | keys) + ($do | keys) | unique)[] as $id |
          select(($so[$id] // null) != ($do[$id] // null)) |
          $id
        ),
        (
          ($sa | map({key:.id, value:.}) | from_entries) as $smap |
          ($da | map({key:.id, value:.}) | from_entries) as $dmap |
          (($smap | keys) + ($dmap | keys) | unique)[] as $aid |
          select($smap[$aid] != $dmap[$aid]) |
          $aid
        ),
        (
          (($ss | keys) + ($ds | keys) | unique)[] as $combo |
          select($ss[$combo] != $ds[$combo]) |
          ($ss[$combo] // $ds[$combo]) |
          select(. != "Sway")
        ),
        (
          select($ss != $ds) |
          "__shadow__"
        )
    ' | sort -u
}
