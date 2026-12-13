#!/usr/bin/env bats
#
# Unit tests for sv-lib.sh (runit service state inspection).

setup() {
    REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
    SV_DIR="$BATS_TEST_TMPDIR/sv"
    SERVICE_DIR="$BATS_TEST_TMPDIR/service"
    mkdir -p "$SV_DIR" "$SERVICE_DIR"

    # shellcheck source=/dev/null
    source "$REPO_ROOT/kayra-os/rootfs/usr/local/lib/kayra/sv-lib.sh"
}

write_run() {  # write_run <service> <line>...
    local service=$1
    shift
    mkdir -p "$SV_DIR/$service"
    printf '%s\n' '#!/bin/sh' "$@" >"$SV_DIR/$service/run"
}

@test "sv_run_programs prints the program of the exec line" {
    write_run demo 'exec /usr/bin/kayra-demo --flag'

    run sv_run_programs demo
    [ "$status" -eq 0 ]
    [ "$output" = "kayra-demo" ]
}

@test "sv_run_programs uses the last exec line" {
    write_run demo 'exec 2>&1' 'exec /usr/bin/kayra-demo'

    run sv_run_programs demo
    [ "$status" -eq 0 ]
    [ "$output" = "kayra-demo" ]
}

@test "sv_run_programs skips options and redirections" {
    write_run demo 'exec /usr/bin/demo </dev/null 2>&1'

    run sv_run_programs demo
    [ "$status" -eq 0 ]
    [ "$output" = "demo" ]
}

@test "sv_run_programs fails when the run script is missing" {
    run sv_run_programs absent
    [ "$status" -eq 1 ]
    [ -z "$output" ]
}

@test "sv_guess_state reports disabled without a service directory" {
    run sv_guess_state absent
    [ "$status" -eq 0 ]
    [ "$output" = "disabled" ]
}

@test "sv_guess_state reports stopped when the process is not running" {
    write_run demo 'exec /nonexistent-kayra-test-program'
    mkdir -p "$SERVICE_DIR/demo"

    run sv_guess_state demo
    [ "$output" = "stopped" ]
}

@test "sv_guess_state reports running when the process is found" {
    write_run demo 'exec /usr/bin/sleep'
    mkdir -p "$SERVICE_DIR/demo"

    sleep 60 &
    SLEEP_PID=$!

    run sv_guess_state demo
    [ "$output" = "running" ]
}

teardown() {
    if [ -n "${SLEEP_PID:-}" ]; then
        kill "$SLEEP_PID" 2>/dev/null || true
        wait "$SLEEP_PID" 2>/dev/null || true
    fi
}
