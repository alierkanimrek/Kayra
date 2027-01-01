#!/bin/bash
#
# kayra-migrate-user-config.sh - versioned migration of per-user Kayra settings.
#
# Runs at session start before the desktop is launched. The current schema is
# stored as schema=N in ~/.config/kayra/settings.conf. Migrations are
# idempotent and only advance the schema after every step succeeds.
#
# Schema history:
#   0 -> 1  seed the session locale, remove legacy LANG/LC_ALL profile lines,
#           ensure managed Sway fragments are installed and included, remove
#           obsolete group settings and migrate Alacritty colours to the
#           generated kayra-colors.toml import.
#   1 -> 2  switch the old show_health_info default (false) to the new
#           default (true); individual health modules stay opt-in.
#
# Used libraries: settings-conf.sh, klog.sh.
# Used commands: awk, cp, grep, head, install, mkdir, mv, sed, stat, chown,
#                chmod, mktemp, rm, printf
#

set -uo pipefail
export LC_ALL=C.UTF-8

LIB_DIR=${KAYRA_LIB_DIR:-/usr/lib/kayra}
SKEL_DIR=${KAYRA_SKEL_DIR:-/etc/skel}
LOCALE_CONF=${KAYRA_LOCALE_CONF:-/etc/locale.conf}
LANG_DIR=${KAYRA_LANG_DIR:-/usr/share/kayra/lang}
CURRENT_SCHEMA=2

# shellcheck source=/dev/null
. "$LIB_DIR/settings-conf.sh"
if [ -r "$LIB_DIR/klog.sh" ]; then
    # shellcheck source=/dev/null
    . "$LIB_DIR/klog.sh"
else
    log() { printf 'kayra-migrate-user-config: %s %s\n' "$1" "$2" >&2; }
fi

[ -n "${HOME:-}" ] || exit 0
mkdir -p "$(dirname "$CONFIG_FILE")" || exit 1
[ -f "$CONFIG_FILE" ] || : >"$CONFIG_FILE" || exit 1

schema=$(conf_get schema 2>/dev/null | head -n1)
case "$schema" in
    ''|*[!0-9]*) schema=0 ;;
esac
[ "$schema" -ge "$CURRENT_SCHEMA" ] && exit 0

backup="$CONFIG_FILE.bak-schema-$schema"
[ -e "$backup" ] || cp -p "$CONFIG_FILE" "$backup" 2>/dev/null || true

registry_locale() {  # registry_locale <code>
    local code=${1:-}
    [ -n "$code" ] && [ -r "$LANG_DIR/languages.tsv" ] || return 1
    awk -F'\t' -v code="$code" '
        $1 == code && $1 !~ /^#/ { print $2; exit }
    ' "$LANG_DIR/languages.tsv"
}

valid_locale() {
    case "${1:-}" in
        ''|*[!A-Za-z0-9._@-]*) return 1 ;;
    esac
    return 0
}

system_lang() {
    local value
    value=$(awk -F= '/^LANG=/{print $2; exit}' "$LOCALE_CONF" 2>/dev/null)
    value=$(printf '%s' "$value" | sed 's/^"//;s/"$//;s/[[:space:]]//g')
    valid_locale "$value" || value=C.UTF-8
    printf '%s' "$value"
}

seed_locale() {
    local profile="$HOME/.profile" old_lang="" lang locale
    if [ -f "$profile" ]; then
        old_lang=$(grep -m1 '^export LANG=' "$profile" 2>/dev/null |
            cut -d= -f2- | tr -d '"' | tr -d '[:space:]')
    fi

    lang=$(conf_get lang 2>/dev/null | head -n1)
    locale=$(conf_get locale 2>/dev/null | head -n1)
    [ -n "$locale" ] && return 0

    if [ -n "$lang" ]; then
        locale=$(registry_locale "$lang" 2>/dev/null || true)
    fi
    valid_locale "$locale" || locale=$old_lang
    valid_locale "$locale" || locale=$(system_lang)
    valid_locale "$locale" || locale=C.UTF-8
    conf_set locale "$locale"
}

clean_profile() {
    local profile="$HOME/.profile" owner mode
    [ -f "$profile" ] || return 0
    grep -qE '^export (LANG|LC_ALL)=' "$profile" 2>/dev/null || return 0
    owner=$(stat -c '%u:%g' "$profile") || return 1
    mode=$(stat -c '%a' "$profile") || return 1
    sed -i -E '/^export (LANG|LC_ALL)=/d' "$profile" || return 1
    chown "$owner" "$profile" 2>/dev/null || true
    chmod "$mode" "$profile" 2>/dev/null || true
}

ensure_sway_fragments() {
    local sway_dir="$HOME/.config/sway" inc src dst line
    [ -d "$sway_dir" ] || return 0
    [ -f "$sway_dir/config" ] || return 0
    for inc in input-keyboard.conf input-touchpad.conf input-pointer.conf \
        input-touch.conf input-devices.conf output.conf layout.conf; do
        src="$SKEL_DIR/.config/sway/$inc"
        dst="$sway_dir/$inc"
        if [ ! -e "$dst" ] && [ -f "$src" ]; then
            install -m 0644 "$src" "$dst" || return 1
            chown --reference="$sway_dir/config" "$dst" 2>/dev/null || true
        fi
        line="include ~/.config/sway/$inc"
        if ! grep -qxF -- "$line" "$sway_dir/config" 2>/dev/null; then
            printf '\n%s\n' "$line" >>"$sway_dir/config" || return 1
        fi
    done
}

remove_obsolete_settings() {
    grep -qE '^(required_groups|auto_group_management)=' "$CONFIG_FILE" 2>/dev/null || return 0
    sed -i -E '/^(required_groups|auto_group_management)=/d' "$CONFIG_FILE"
}

migrate_alacritty() {
    local conf_dir="$HOME/.config/alacritty"
    local conf="$conf_dir/alacritty.toml"
    local colors="$conf_dir/kayra-colors.toml"
    local skel_colors="$SKEL_DIR/.config/alacritty/kayra-colors.toml"
    local owner mode tmp new has_general has_import has_kayra

    [ -f "$conf" ] || return 0

    if [ ! -e "$colors" ] && [ -f "$skel_colors" ]; then
        install -m 0644 "$skel_colors" "$colors" || return 1
        chown --reference="$conf" "$colors" 2>/dev/null || true
    fi

    has_general=0
    has_import=0
    has_kayra=0
    grep -q '^\[general\][[:space:]]*$' "$conf" && has_general=1
    if [ "$has_general" -eq 1 ]; then
        awk '/^\[general\][[:space:]]*$/ { g=1; next } /^\[/ { g=0 }
            g && /^import[[:space:]]*=/ { found=1 }
            END { exit !found }' "$conf" && has_import=1
    fi
    grep -q 'kayra-colors.toml' "$conf" && has_kayra=1

    if [ "$has_general" -eq 1 ] && [ "$has_import" -eq 1 ] && [ "$has_kayra" -eq 0 ]; then
        log WARN "Alacritty has an import line without kayra-colors.toml; leaving $conf unchanged"
        return 0
    fi

    owner=$(stat -c '%u:%g' "$conf") || return 1
    mode=$(stat -c '%a' "$conf") || return 1
    tmp=$(mktemp "$conf_dir/.alacritty.XXXXXX") || return 1
    new=$(mktemp "$conf_dir/.alacritty.XXXXXX") || { rm -f "$tmp"; return 1; }

    awk '
        /^\[/ {
            if ($0 ~ /^\[colors(\.|\])/) { skip = 1; next }
            skip = 0
        }
        !skip { print }
    ' "$conf" >"$tmp" || { rm -f "$tmp" "$new"; return 1; }

    if [ "$has_kayra" -eq 0 ]; then
        if [ "$has_general" -eq 1 ]; then
            awk '
                /^\[general\][[:space:]]*$/ {
                    print
                    print "import = [\"kayra-colors.toml\"]"
                    next
                }
                { print }
            ' "$tmp" >"$new" || { rm -f "$tmp" "$new"; return 1; }
        else
            {
                printf '[general]\nimport = ["kayra-colors.toml"]\n\n'
                cat "$tmp"
            } >"$new" || { rm -f "$tmp" "$new"; return 1; }
        fi
        mv -f "$new" "$tmp" || { rm -f "$tmp" "$new"; return 1; }
    else
        mv -f "$tmp" "$new" || { rm -f "$tmp" "$new"; return 1; }
        tmp=$new
    fi

    if cmp -s "$tmp" "$conf"; then
        rm -f "$tmp"
        return 0
    fi
    chown "$owner" "$tmp" 2>/dev/null || true
    chmod "$mode" "$tmp" 2>/dev/null || true
    mv -f "$tmp" "$conf" || { rm -f "$tmp"; return 1; }
    log INFO "migrated Alacritty colours in $conf"
}

migrate_0_to_1() {
    seed_locale || return 1
    clean_profile || return 1
    ensure_sway_fragments || return 1
    remove_obsolete_settings || return 1
    migrate_alacritty || return 1
}

migrate_1_to_2() {
    local current
    current=$(conf_get show_health_info 2>/dev/null | head -n1)
    if [ "$current" = "false" ]; then
        conf_set show_health_info true || return 1
    fi
    return 0
}

if [ "$schema" -lt 1 ]; then
    migrate_0_to_1 || {
        log ERROR "user configuration migration failed; schema left at $schema"
        exit 1
    }
fi
if [ "$schema" -lt 2 ]; then
    migrate_1_to_2 || {
        log ERROR "user configuration migration failed; schema left at $schema"
        exit 1
    }
fi

if [ "$schema" -lt "$CURRENT_SCHEMA" ]; then
    conf_set schema "$CURRENT_SCHEMA"
    log INFO "user configuration migrated to schema $CURRENT_SCHEMA"
    exit 0
fi

log INFO "user configuration is already at schema $CURRENT_SCHEMA"
exit 0
