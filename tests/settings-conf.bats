#!/usr/bin/env bats
#
# Unit tests for settings-conf.sh (user settings and system override files).

setup() {
    REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
    export HOME="$BATS_TEST_TMPDIR/home"
    mkdir -p "$HOME/.config/kayra"

    # shellcheck source=/dev/null
    source "$REPO_ROOT/kayra-os/rootfs/usr/local/lib/kayra/settings-conf.sh"

    CONFIG_FILE="$HOME/.config/kayra/settings.conf"
    SYSTEM_DEFAULTS_FILE="$BATS_TEST_TMPDIR/defaults.conf"
    SYSTEM_OVERRIDE_FILE="$BATS_TEST_TMPDIR/override.conf"
}

@test "conf_get returns nothing when the settings file is missing" {
    run conf_get missing
    [ "$status" -eq 0 ]
    [ -z "$output" ]
}

@test "conf_set updates an existing key and reads it back" {
    : >"$CONFIG_FILE"
    conf_set name old
    conf_set name new

    run conf_get name
    [ "$status" -eq 0 ]
    [ "$output" = "new" ]
    [ "$(grep -c '^name=' "$CONFIG_FILE")" -eq 1 ]
}

@test "conf_set appends a key that is not in the file yet" {
    : >"$CONFIG_FILE"
    conf_set lang tr

    run conf_get lang
    [ "$output" = "tr" ]
    grep -qx 'lang="tr"' "$CONFIG_FILE"
}

@test "conf_set keeps slashes, ampersands and backslashes" {
    : >"$CONFIG_FILE"
    conf_set theme 'a/b&c\d'

    run conf_get theme
    [ "$output" = 'a/b&c\d' ]
}

@test "conf_set removes carriage returns and newlines from the value" {
    : >"$CONFIG_FILE"
    conf_set key "$(printf 'a\r\nb')"

    run conf_get key
    [ "$output" = "ab" ]
}

@test "system_conf_get prefers the override file" {
    printf 'key="default"\ndefault_only="d"\n' >"$SYSTEM_DEFAULTS_FILE"
    printf 'key="override"\n' >"$SYSTEM_OVERRIDE_FILE"

    run system_conf_get key
    [ "$status" -eq 0 ]
    [ "$output" = "override" ]

    run system_conf_get default_only
    [ "$status" -eq 0 ]
    [ "$output" = "d" ]
}

@test "system_conf_get treats an empty value as a hit" {
    printf 'empty=""\n' >"$SYSTEM_DEFAULTS_FILE"

    run system_conf_get empty
    [ "$status" -eq 0 ]
    [ -z "$output" ]
}

@test "system_conf_get reports missing keys and invalid names" {
    : >"$SYSTEM_DEFAULTS_FILE"

    run system_conf_get absent
    [ "$status" -eq 1 ]
    [ -z "$output" ]

    run system_conf_get 'bad-key'
    [ "$status" -eq 2 ]
}

@test "system_conf_set_many refuses to run without root" {
    if [ "$EUID" -eq 0 ]; then
        skip "the test needs a non-root user"
    fi

    run system_conf_set_many key=value
    [ "$status" -eq 2 ]

    run system_conf_unset_many key
    [ "$status" -eq 2 ]
}
