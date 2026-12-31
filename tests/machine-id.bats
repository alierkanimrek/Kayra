#!/usr/bin/env bats
#
# Unit tests for kayra_init_machine_id (first-boot-lib.sh).

setup() {
    REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
    cd "$BATS_TEST_TMPDIR"

    # shellcheck source=/dev/null
    source "$REPO_ROOT/kayra-os/rootfs/usr/lib/kayra/first-boot-lib.sh"
}

@test "kayra_init_machine_id writes matching id files with mode 0644" {
    run kayra_init_machine_id
    [ "$status" -eq 0 ]

    [ -s etc/machine-id ]
    [ -s var/lib/dbus/machine-id ]

    id=$(cat etc/machine-id)
    [[ "$id" =~ ^[0-9a-f]{32}$ ]]
    [ "$(cat var/lib/dbus/machine-id)" = "$id" ]
    [ "$(stat -c %a etc/machine-id)" = "644" ]
    [ "$(stat -c %a var/lib/dbus/machine-id)" = "644" ]
}

@test "kayra_init_machine_id replaces a machine id copied from the live image" {
    mkdir -p etc var/lib/dbus
    printf '%s\n' '0123456789abcdef0123456789abcdef' >etc/machine-id
    printf '%s\n' '0123456789abcdef0123456789abcdef' >var/lib/dbus/machine-id

    first=$(cat etc/machine-id)
    run kayra_init_machine_id
    [ "$status" -eq 0 ]

    second=$(cat etc/machine-id)
    [ "$second" != "$first" ]
    [ "$(cat var/lib/dbus/machine-id)" = "$second" ]
}

@test "kayra_init_machine_id generates a different id on each call" {
    run kayra_init_machine_id
    [ "$status" -eq 0 ]
    first=$(cat etc/machine-id)

    run kayra_init_machine_id
    [ "$status" -eq 0 ]
    second=$(cat etc/machine-id)

    [ "$second" != "$first" ]
}
