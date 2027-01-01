#!/usr/bin/env bats
#
# Unit tests for kayra-migrate-user-config.sh.

setup() {
    REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
    export HOME="$BATS_TEST_TMPDIR/home"
    mkdir -p "$HOME/.config/kayra" "$HOME/.config/sway" \
        "$HOME/.config/alacritty"
    export KAYRA_LIB_DIR="$REPO_ROOT/kayra-os/rootfs/usr/lib/kayra"
    export KAYRA_SKEL_DIR="$REPO_ROOT/kayra-os/rootfs/etc/skel"
    export KAYRA_LANG_DIR="$REPO_ROOT/kayra-os/rootfs/usr/share/kayra/lang"
    export KAYRA_LOCALE_CONF="$BATS_TEST_TMPDIR/locale.conf"
    printf 'LANG=tr_TR.UTF-8\n' >"$KAYRA_LOCALE_CONF"
}

@test "schema 0 is migrated to the current schema" {
    printf 'lang="tr"\nrequired_groups="users"\nauto_group_management="true"\n' \
        >"$HOME/.config/kayra/settings.conf"
    printf 'export LANG=en_US.UTF-8\nexport LC_ALL=en_US.UTF-8\n# keep\n' \
        >"$HOME/.profile"
    printf 'set $mod Mod4\n' >"$HOME/.config/sway/config"
    printf '[general]\nfont = "mono"\n\n[colors.primary]\nbackground = "#000"\n' \
        >"$HOME/.config/alacritty/alacritty.toml"

    run bash "$REPO_ROOT/kayra-os/rootfs/usr/bin/kayra-migrate-user-config.sh"
    [ "$status" -eq 0 ]

    grep -q '^schema="2"$' "$HOME/.config/kayra/settings.conf"
    grep -q '^locale="tr_TR.UTF-8"$' "$HOME/.config/kayra/settings.conf"
    ! grep -qE '^(required_groups|auto_group_management)=' \
        "$HOME/.config/kayra/settings.conf"
    ! grep -qE '^export (LANG|LC_ALL)=' "$HOME/.profile"
    grep -q '^# keep$' "$HOME/.profile"
    [ "$(grep -c '^include ~/.config/sway/' "$HOME/.config/sway/config")" -eq 7 ]
    grep -q '^import = \["kayra-colors.toml"\]$' \
        "$HOME/.config/alacritty/alacritty.toml"
    ! grep -q '^\[colors' "$HOME/.config/alacritty/alacritty.toml"
    [ -f "$HOME/.config/kayra/settings.conf.bak-schema-0" ]
}

@test "a current schema is left untouched" {
    printf 'schema="2"\nlang="en"\n' >"$HOME/.config/kayra/settings.conf"
    cp "$HOME/.config/kayra/settings.conf" "$BATS_TEST_TMPDIR/before"

    run bash "$REPO_ROOT/kayra-os/rootfs/usr/bin/kayra-migrate-user-config.sh"
    [ "$status" -eq 0 ]
    cmp -s "$HOME/.config/kayra/settings.conf" "$BATS_TEST_TMPDIR/before"
    [ ! -e "$HOME/.config/kayra/settings.conf.bak-schema-1" ]
}

@test "schema 1 migrates the old health visibility default to true" {
    printf 'schema="1"\nlang="en"\nshow_health_info="false"\n' \
        >"$HOME/.config/kayra/settings.conf"
    cp "$HOME/.config/kayra/settings.conf" "$BATS_TEST_TMPDIR/before"

    run bash "$REPO_ROOT/kayra-os/rootfs/usr/bin/kayra-migrate-user-config.sh"
    [ "$status" -eq 0 ]

    grep -q '^schema="2"$' "$HOME/.config/kayra/settings.conf"
    grep -q '^show_health_info="true"$' "$HOME/.config/kayra/settings.conf"
    [ -f "$HOME/.config/kayra/settings.conf.bak-schema-1" ]
    ! grep -q '^locale=' "$HOME/.config/kayra/settings.conf"
}
