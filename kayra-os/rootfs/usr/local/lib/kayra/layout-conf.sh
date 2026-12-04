#!/usr/bin/env bash
#
# layout-conf.sh - Kayra OS window layout configuration helper
#                  (source it; do not execute).
#
# Reads and writes the managed sway fragment of the current user:
#   ~/.config/sway/layout.conf   gaps, borders, focus, workspace and titlebar
#
# The functions keep every other line of the file unchanged, so comments and
# settings that belong to other tools survive an update. Writes are atomic and
# the file keeps mode 0644.
#
# Usage in a script:
#   source /usr/local/lib/kayra/layout-conf.sh
#   layout_conf_ensure
#   layout_conf_get         <key>
#   layout_conf_set         <key> <value>
#   layout_conf_unset       <key>
#   layout_conf_reset
#   layout_conf_write       <key> <value>
#   layout_conf_apply_live  <key> <value>
#   layout_conf_reload
#
# Keys: gaps_inner gaps_outer smart_gaps smart_borders default_border
#       hide_edge_borders focus_wrapping focus_follows_mouse mouse_warping
#       popup_during_fullscreen workspace_layout default_orientation
#       titlebar_border_thickness titlebar_padding
#
# layout_conf_set and layout_conf_unset return 0 on success and 1 on error.
# layout_conf_write returns 0 on success, 1 when validation or the file write
# failed and 2 when the setting was written but could not be applied live.
# layout_conf_reset returns 0 on success, 1 on a write error and 2 when the
# defaults were written but sway could not be reloaded.
#
# The value for titlebar_padding is one or two numbers: "5" or "5 4".
# default_border is "normal", "none" or "pixel <px>".
#
# Used commands: awk, grep, mktemp, mv, chmod, chown, swaymsg, printf
#

LAYOUT_CONF_DIR="${HOME:-}/.config/sway"
LAYOUT_CONF="$LAYOUT_CONF_DIR/layout.conf"
LAYOUT_SWAY_CONFIG="$LAYOUT_CONF_DIR/config"
LAYOUT_INCLUDE_LINE='include ~/.config/sway/layout.conf'

# Supported keys. Keep this list in sync with the menu script.
LAYOUT_KEYS="gaps_inner gaps_outer smart_gaps smart_borders default_border
hide_edge_borders focus_wrapping focus_follows_mouse mouse_warping
popup_during_fullscreen workspace_layout default_orientation
titlebar_border_thickness titlebar_padding"

# layout_conf_valid_key <key>
layout_conf_valid_key() {
    case "$1" in
        gaps_inner|gaps_outer|smart_gaps|smart_borders|default_border)
            return 0 ;;
        hide_edge_borders|focus_wrapping|focus_follows_mouse|mouse_warping)
            return 0 ;;
        popup_during_fullscreen|workspace_layout|default_orientation)
            return 0 ;;
        titlebar_border_thickness|titlebar_padding)
            return 0 ;;
    esac
    return 1
}

# layout_conf_directive <key>
# Prints the sway directive name of the key.
layout_conf_directive() {
    case "$1" in
        gaps_inner) printf '%s\n' "gaps inner" ;;
        gaps_outer) printf '%s\n' "gaps outer" ;;
        smart_gaps|smart_borders|default_border|hide_edge_borders)
            printf '%s\n' "$1" ;;
        focus_wrapping|focus_follows_mouse|mouse_warping)
            printf '%s\n' "$1" ;;
        popup_during_fullscreen|workspace_layout|default_orientation)
            printf '%s\n' "$1" ;;
        titlebar_border_thickness|titlebar_padding)
            printf '%s\n' "$1" ;;
        *) return 1 ;;
    esac
}

# layout_conf_default <key>
# Prints the value used when the key is missing from the fragment.
layout_conf_default() {
    case "$1" in
        gaps_inner|gaps_outer) printf '%s\n' "0" ;;
        smart_gaps|smart_borders) printf '%s\n' "off" ;;
        default_border) printf '%s\n' "normal" ;;
        hide_edge_borders) printf '%s\n' "none" ;;
        focus_wrapping) printf '%s\n' "yes" ;;
        focus_follows_mouse) printf '%s\n' "yes" ;;
        mouse_warping) printf '%s\n' "output" ;;
        popup_during_fullscreen) printf '%s\n' "smart" ;;
        workspace_layout) printf '%s\n' "tabbed" ;;
        default_orientation) printf '%s\n' "auto" ;;
        titlebar_border_thickness) printf '%s\n' "1" ;;
        titlebar_padding) printf '%s\n' "5 4" ;;
        *) return 1 ;;
    esac
}

# layout_conf_valid_value <key> <value>
# The value is an allowlisted token or a bounded number. Quotes, backslashes,
# newlines and other directive separators are rejected by the patterns.
layout_conf_valid_value() {
    local key="$1"
    shift
    local value="$*"
    local n h v

    [ -n "$value" ] || return 1

    case "$key" in
        gaps_inner|gaps_outer)
            [[ $value =~ ^[0-9]{1,3}$ ]] || return 1
            (( 10#$value <= 500 ))
            ;;
        smart_gaps)
            case "$value" in
                on|off|inverse_outer) return 0 ;;
            esac
            return 1
            ;;
        smart_borders)
            case "$value" in
                on|off|no_gaps) return 0 ;;
            esac
            return 1
            ;;
        default_border)
            case "$value" in
                normal|none|pixel) return 0 ;;
                "pixel "*)
                    n=${value#pixel }
                    [[ $n =~ ^[0-9]{1,2}$ ]] || return 1
                    (( 10#$n >= 1 && 10#$n <= 20 ))
                    ;;
                *) return 1 ;;
            esac
            ;;
        hide_edge_borders)
            case "$value" in
                none|vertical|horizontal|both|smart|smart_no_gaps)
                    return 0 ;;
            esac
            return 1
            ;;
        focus_wrapping)
            case "$value" in
                yes|no|force|workspace) return 0 ;;
            esac
            return 1
            ;;
        focus_follows_mouse)
            case "$value" in
                yes|no|always) return 0 ;;
            esac
            return 1
            ;;
        mouse_warping)
            case "$value" in
                none|output|container) return 0 ;;
            esac
            return 1
            ;;
        popup_during_fullscreen)
            case "$value" in
                smart|ignore|leave_fullscreen) return 0 ;;
            esac
            return 1
            ;;
        workspace_layout)
            case "$value" in
                default|stacking|tabbed) return 0 ;;
            esac
            return 1
            ;;
        default_orientation)
            case "$value" in
                auto|horizontal|vertical) return 0 ;;
            esac
            return 1
            ;;
        titlebar_border_thickness)
            [[ $value =~ ^[0-9]{1,3}$ ]] || return 1
            (( 10#$value <= 100 ))
            ;;
        titlebar_padding)
            if [[ $value =~ ^[0-9]{1,3}$ ]]; then
                (( 10#$value <= 100 ))
                return
            fi
            if [[ $value =~ ^([0-9]{1,3})[[:space:]]+([0-9]{1,3})$ ]]; then
                h=${BASH_REMATCH[1]}
                v=${BASH_REMATCH[2]}
                (( 10#$h <= 100 && 10#$v <= 100 ))
                return
            fi
            return 1
            ;;
        *)
            return 1
            ;;
    esac
}

# layout_conf_check_titlebar <key> <value>
# Sway requires the titlebar border thickness to be no greater than the
# vertical titlebar padding, and the padding to be at least the thickness.
layout_conf_check_titlebar() {
    local key="$1"
    shift
    local value="$*"
    local other h v

    case "$key" in
        titlebar_border_thickness)
            other=$(layout_conf_get titlebar_padding 2>/dev/null) ||
                other=$(layout_conf_default titlebar_padding)
            read -r h v <<<"$other"
            [ -n "$v" ] || v=$h
            [[ $v =~ ^[0-9]+$ ]] || return 0
            (( 10#$value <= 10#$v ))
            ;;
        titlebar_padding)
            other=$(layout_conf_get titlebar_border_thickness 2>/dev/null) ||
                other=$(layout_conf_default titlebar_border_thickness)
            [[ $other =~ ^[0-9]+$ ]] || return 0
            read -r h v <<<"$value"
            [ -n "$v" ] || v=$h
            (( 10#$h >= 10#$other && 10#$v >= 10#$other ))
            ;;
        *)
            return 0
            ;;
    esac
}

# layout_conf_seed
# Creates the fragment with the defaults when it is missing.
layout_conf_seed() {
    [ -f "$LAYOUT_CONF" ] && return 0
    [ -n "${HOME:-}" ] || return 1
    mkdir -p "$LAYOUT_CONF_DIR" || return 1

    {
        printf '%s\n' \
            '# Window layout and appearance settings selected from the menu.' \
            '#' \
            '# Managed by kayra-window-layout-settings.sh; only the directives below' \
            '# are changed. Other comments and lines are kept when a setting changes.' \
            '#' \
            '# Sway defaults plus the Kayra workspace layout (tabbed).'
        printf 'gaps inner %s\n' "$(layout_conf_default gaps_inner)"
        printf 'gaps outer %s\n' "$(layout_conf_default gaps_outer)"
        printf 'smart_gaps %s\n' "$(layout_conf_default smart_gaps)"
        printf 'smart_borders %s\n' "$(layout_conf_default smart_borders)"
        printf 'default_border %s\n' "$(layout_conf_default default_border)"
        printf 'hide_edge_borders %s\n' "$(layout_conf_default hide_edge_borders)"
        printf 'focus_wrapping %s\n' "$(layout_conf_default focus_wrapping)"
        printf 'focus_follows_mouse %s\n' "$(layout_conf_default focus_follows_mouse)"
        printf 'mouse_warping %s\n' "$(layout_conf_default mouse_warping)"
        printf 'popup_during_fullscreen %s\n' \
            "$(layout_conf_default popup_during_fullscreen)"
        printf 'workspace_layout %s\n' "$(layout_conf_default workspace_layout)"
        printf 'default_orientation %s\n' "$(layout_conf_default default_orientation)"
        printf 'titlebar_border_thickness %s\n' \
            "$(layout_conf_default titlebar_border_thickness)"
        printf 'titlebar_padding %s\n' "$(layout_conf_default titlebar_padding)"
    } >"$LAYOUT_CONF" || return 1

    chmod 0644 "$LAYOUT_CONF" 2>/dev/null || true
    return 0
}

# layout_conf_ensure_include
# Adds the include line to the sway config when it is missing.
layout_conf_ensure_include() {
    [ -n "${HOME:-}" ] || return 1
    [ -f "$LAYOUT_SWAY_CONFIG" ] || return 1
    grep -qxF -- "$LAYOUT_INCLUDE_LINE" "$LAYOUT_SWAY_CONFIG" && return 0
    printf '\n# Managed window layout settings (kayra-window-layout-settings.sh)\n%s\n' \
        "$LAYOUT_INCLUDE_LINE" >>"$LAYOUT_SWAY_CONFIG" || return 1
    return 0
}

# layout_conf_ensure
# Creates the fragment and adds the include line. A missing sway config only
# skips the include, the fragment is still usable when it is included later.
layout_conf_ensure() {
    [ -n "${HOME:-}" ] || return 1
    layout_conf_seed || return 1
    layout_conf_ensure_include || true
    return 0
}

# layout_conf_get <key>
# Prints the last configured value, or the default when the key is missing.
layout_conf_get() {
    local key="$1" directive value=""

    layout_conf_valid_key "$key" || return 1
    directive=$(layout_conf_directive "$key") || return 1

    if [ -r "$LAYOUT_CONF" ]; then
        value=$(awk -v directive="$directive" '
            function trim(s) {
                gsub(/^[[:space:]]+|[[:space:]]+$/, "", s)
                return s
            }
            {
                clean = $0
                sub(/[[:space:]]*#.*$/, "", clean)
                if (clean ~ "^[[:space:]]*" directive "([[:space:]]|$)") {
                    sub("^[[:space:]]*" directive "[[:space:]]*", "", clean)
                    value = trim(clean)
                }
            }
            END { if (value != "") print value }
        ' "$LAYOUT_CONF")
    fi

    if [ -n "$value" ]; then
        # Collapse repeated whitespace so the menu and the picker see the same
        # form, for example "5   4" -> "5 4".
        printf '%s\n' "$value" | awk '{$1 = $1; print}'
        return 0
    fi

    layout_conf_default "$key"
}

# _layout_conf_replace <key> <value>
# Replaces the managed directive and drops duplicate lines of the same key.
layout_conf_replace() {
    local key="$1" value="$2" directive tmp

    layout_conf_valid_key "$key" || return 1
    layout_conf_valid_value "$key" "$value" || return 1
    directive=$(layout_conf_directive "$key") || return 1
    layout_conf_seed || return 1

    tmp=$(mktemp "$LAYOUT_CONF.XXXXXX") || return 1

    if awk -v directive="$directive" -v value="$value" '
        BEGIN { found = 0 }
        {
            clean = $0
            sub(/[[:space:]]*#.*$/, "", clean)
            if (clean ~ "^[[:space:]]*" directive "([[:space:]]|$)") {
                if (!found) {
                    print directive " " value
                    found = 1
                }
                next
            }
            print
        }
        END {
            if (!found) print directive " " value
        }
    ' "$LAYOUT_CONF" >"$tmp"; then
        chmod 0644 "$tmp" 2>/dev/null || true
        chown --reference="$LAYOUT_CONF" "$tmp" 2>/dev/null || true
        if mv -f -- "$tmp" "$LAYOUT_CONF"; then
            return 0
        fi
    fi

    rm -f -- "$tmp"
    return 1
}

# layout_conf_set <key> <value>
layout_conf_set() {
    local key="$1"
    shift
    local value="$*"

    layout_conf_valid_key "$key" || return 1
    layout_conf_valid_value "$key" "$value" || return 1
    layout_conf_check_titlebar "$key" "$value" || return 1
    layout_conf_replace "$key" "$value"
}

# layout_conf_unset <key>
# Removes every line of the key from the fragment.
layout_conf_unset() {
    local key="$1" directive tmp

    layout_conf_valid_key "$key" || return 1
    [ -f "$LAYOUT_CONF" ] || return 0
    directive=$(layout_conf_directive "$key") || return 1

    tmp=$(mktemp "$LAYOUT_CONF.XXXXXX") || return 1

    if awk -v directive="$directive" '
        {
            clean = $0
            sub(/[[:space:]]*#.*$/, "", clean)
            if (clean ~ "^[[:space:]]*" directive "([[:space:]]|$)") next
            print
        }
    ' "$LAYOUT_CONF" >"$tmp"; then
        chmod 0644 "$tmp" 2>/dev/null || true
        chown --reference="$LAYOUT_CONF" "$tmp" 2>/dev/null || true
        if mv -f -- "$tmp" "$LAYOUT_CONF"; then
            return 0
        fi
    fi

    rm -f -- "$tmp"
    return 1
}

# layout_conf_apply_live <key> <value>
# Applies one setting to the running session. Gaps use the runtime "all set"
# form so existing workspaces change as well. "default_orientation auto" is a
# no-op at runtime, so it falls back to a reload.
layout_conf_apply_live() {
    local key="$1"
    shift
    local value="$*"
    local directive

    command -v swaymsg >/dev/null 2>&1 || return 1

    case "$key" in
        gaps_inner)
            swaymsg "gaps inner all set $value" >/dev/null 2>&1
            ;;
        gaps_outer)
            swaymsg "gaps outer all set $value" >/dev/null 2>&1
            ;;
        default_orientation)
            if [ "$value" = "auto" ]; then
                swaymsg reload >/dev/null 2>&1
            else
                swaymsg "default_orientation $value" >/dev/null 2>&1
            fi
            ;;
        *)
            directive=$(layout_conf_directive "$key") || return 1
            swaymsg "$directive $value" >/dev/null 2>&1
            ;;
    esac
}

# layout_conf_reload
layout_conf_reload() {
    swaymsg reload >/dev/null 2>&1
}

# layout_conf_apply_gaps_defaults
# Re-applies the configured gap defaults to every existing workspace.
layout_conf_apply_gaps_defaults() {
    local inner outer

    inner=$(layout_conf_get gaps_inner 2>/dev/null) ||
        inner=$(layout_conf_default gaps_inner)
    outer=$(layout_conf_get gaps_outer 2>/dev/null) ||
        outer=$(layout_conf_default gaps_outer)

    swaymsg "gaps inner all set $inner" >/dev/null 2>&1 || return 1
    swaymsg "gaps outer all set $outer" >/dev/null 2>&1 || return 1
    return 0
}

# layout_conf_write <key> <value>
# Validates, persists and applies one setting. The file is written before the
# live change, so a saved setting is never reported as failed.
layout_conf_write() {
    local key="$1"
    shift
    local value="$*"

    layout_conf_valid_key "$key" || return 1
    layout_conf_valid_value "$key" "$value" || return 1
    layout_conf_check_titlebar "$key" "$value" || return 1
    layout_conf_replace "$key" "$value" || return 1
    layout_conf_apply_live "$key" "$value" || return 2
    return 0
}

# layout_conf_reset
# Writes the defaults and applies them. The titlebar keys are written directly
# so a temporary pair that violates the thickness/padding rule cannot stop the
# reset half way through.
layout_conf_reset() {
    local key value

    layout_conf_ensure || return 1

    for key in $LAYOUT_KEYS; do
        value=$(layout_conf_default "$key") || return 1
        layout_conf_valid_value "$key" "$value" || return 1
        layout_conf_replace "$key" "$value" || return 1
    done

    layout_conf_reload || return 2
    layout_conf_apply_gaps_defaults || true
    return 0
}
