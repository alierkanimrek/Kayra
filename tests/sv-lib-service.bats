#!/usr/bin/env bats
#
# Unit tests for the service skeleton helpers in sv-lib.sh.

setup() {
    REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"

    # shellcheck source=/dev/null
    source "$REPO_ROOT/kayra-os/rootfs/usr/local/lib/kayra/sv-lib.sh"

    SERVICE_NAME=test-service
    EVENTS_FILE="$BATS_TEST_TMPDIR/events.ndjson"
    : >"$EVENTS_FILE"
    id=abc
    owner=tester
    cmd=demo
    parm='[]'

    # The real helper comes from socat-link.sh; keep these tests hermetic.
    sl_msg() {
        printf '%s\n' "$*"
    }
}

@test "sv_handler_event writes the event stream line" {
    run sv_handler_event 1 demo_event "hello" '{"x":1}'
    [ "$status" -eq 0 ]
    grep -q 'evt id=abc owner=tester cmd=demo' "$EVENTS_FILE"
    grep -q 'event=demo_event msg=hello' "$EVENTS_FILE"
}

@test "sv_handler_respond prints a result line" {
    run sv_handler_respond true 0 "done" '{"x":1}'
    [ "$status" -eq 0 ]
    [[ "$output" == res\ id=abc* ]]
    [[ "$output" == *ok=true*code=0*msg=done* ]]
}

@test "sv_handler_invalid returns a code 4 result" {
    run sv_handler_invalid "bad request"
    [ "$status" -eq 0 ]
    [[ "$output" == *ok=false*code=4*msg=bad\ request* ]]
}

@test "sv_service_prepare_file creates a file with the requested mode" {
    local file="$BATS_TEST_TMPDIR/lock"

    install() {
        local last
        for last in "$@"; do :; done
        : >"$last"
    }

    run sv_service_prepare_file "$file" 0640 kayra-admin
    [ "$status" -eq 0 ]
    [ -f "$file" ]
    [ "$(stat -c '%a' "$file")" = "640" ]
}

@test "sv_service_require_exec reports a missing program" {
    run sv_service_require_exec /nonexistent/kayra-test-program Handler
    [ "$status" -eq 1 ]
}

@test "sv_service_require_exec accepts an executable" {
    run sv_service_require_exec /bin/sh Program
    [ "$status" -eq 0 ]
}
