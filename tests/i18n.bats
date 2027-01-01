#!/usr/bin/env bats
#
# Unit tests for i18n.sh (language selection and template substitution).

setup() {
    REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
    export HOME="$BATS_TEST_TMPDIR/home"
    export LANG_DIR="$REPO_ROOT/kayra-os/rootfs/usr/share/kayra/lang"
    export LANG=en_US.UTF-8
    mkdir -p "$HOME/.config/kayra"

    # shellcheck source=/dev/null
    source "$REPO_ROOT/kayra-os/rootfs/usr/lib/kayra/settings-conf.sh"
    CONFIG_FILE="$HOME/.config/kayra/settings.conf"
    : >"$CONFIG_FILE"

    # i18n.sh sources settings-conf.sh from its installed path. Source it here
    # first so the test still has conf_get when that path does not exist.
    # shellcheck source=/dev/null
    source "$REPO_ROOT/kayra-os/rootfs/usr/lib/kayra/i18n.sh"
}

@test "i18n_template substitutes every placeholder" {
    run i18n_template 'Hello {NAME}, {NAME}!' NAME=World
    [ "$status" -eq 0 ]
    [ "$output" = 'Hello World, World!' ]
}

@test "i18n_template leaves unknown placeholders untouched" {
    run i18n_template 'x {NOPE} y' A=1
    [ "$output" = 'x {NOPE} y' ]
}

@test "i18n_template accepts empty values" {
    run i18n_template '{A}={B}' A= B=2
    [ "$output" = '=2' ]
}

@test "lang from settings.conf selects the language file" {
    printf 'lang="tr"\n' >"$CONFIG_FILE"
    # shellcheck source=/dev/null
    source "$REPO_ROOT/kayra-os/rootfs/usr/lib/kayra/i18n.sh"

    [ "$I18N_LANG_CODE" = "tr" ]
    [ "$LANG_FILE" = "$LANG_DIR/tr.sh" ]
}

@test "empty lang falls back to the locale key" {
    printf 'lang=""\nlocale="tr_TR.UTF-8"\n' >"$CONFIG_FILE"
    # shellcheck source=/dev/null
    source "$REPO_ROOT/kayra-os/rootfs/usr/lib/kayra/i18n.sh"

    [ "$I18N_LANG_CODE" = "tr" ]
    [ "$LANG_FILE" = "$LANG_DIR/tr.sh" ]
}

@test "empty lang and locale fall back to LANG" {
    printf 'lang=""\n' >"$CONFIG_FILE"
    export LANG=tr_TR.UTF-8
    # shellcheck source=/dev/null
    source "$REPO_ROOT/kayra-os/rootfs/usr/lib/kayra/i18n.sh"

    [ "$I18N_LANG_CODE" = "tr" ]
}

@test "an unknown language code falls back to the English file" {
    printf 'lang="xx"\n' >"$CONFIG_FILE"
    # shellcheck source=/dev/null
    source "$REPO_ROOT/kayra-os/rootfs/usr/lib/kayra/i18n.sh"

    [ "$I18N_LANG_CODE" = "xx" ]
    [ "$LANG_FILE" = "$LANG_DIR/en.sh" ]
}

@test "i18n_json prints an associative array as a JSON object" {
    # setup() sources i18n.sh inside a function, so the language array defined
    # by the language file is function-local there. Source it here as well so
    # the array exists in this test's scope.
    source "$LANG_DIR/en.sh"
    run i18n_json i18n_WELCOME
    [ "$status" -eq 0 ]
    printf '%s' "$output" | jq -e \
        '.APP_TITLE | type == "string" and length > 0' >/dev/null
    printf '%s' "$output" | jq -e \
        '.BUTTON_START | type == "string" and length > 0' >/dev/null
}

@test "i18n_json rejects an invalid array name" {
    run i18n_json 'not-a-name;exit 1'
    [ "$status" -eq 2 ]
}

@test "welcome catalog has no command-like text" {
    run bash -c '
        source "$1"
        for key in "${!i18n_WELCOME[@]}"; do
            case ${i18n_WELCOME[$key]} in
                *"kayra-"*|*"/usr/bin"*|*"sudo "*) exit 1 ;;
            esac
        done
    ' _ "$REPO_ROOT/kayra-os/rootfs/usr/share/kayra/lang/tr.sh"
    [ "$status" -eq 0 ]
}
