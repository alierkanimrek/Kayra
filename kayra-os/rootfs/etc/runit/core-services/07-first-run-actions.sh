#!/bin/sh
# 07-first-run-actions.sh - one-time first-boot setup for the installed system.
#
# Sourced by the runit core-services stage on every boot. It does nothing in
# the live/installer session and nothing after a successful run (marker file).
# The marker is written only when every step succeeds, so a failed step is
# retried on the next boot.
#
# Enabled services are read from the enabled_services key in
# /etc/default/kayra.conf. A service whose /etc/sv directory is missing is
# skipped, so optional packages can stay in the list.
#
# Used libraries: first-boot-lib.sh (shared with the kayra-base INSTALL).
# Used commands: chown, dirname, grep, install, ln, mkdir, printf, sed,
#                touch, kayra-first-run-groups.sh, kayra-gpu-initramfs.sh,
#                kayra-rtw88-fixup.sh, setup-builder.sh
#

MARKER="/var/lib/kayra-firstboot-done"
FAILURES=0

# We are still in the live/installer session - do nothing.
if [ -d /run/initramfs/live ]; then
    return 0
fi

# Already ran on this installed system - do nothing.
if [ -e "$MARKER" ]; then
    return 0
fi

# Shared first-boot actions. The runit stage runs with / as the current
# directory, which is what first-boot-lib.sh expects.
# shellcheck source=/dev/null
. /usr/lib/kayra/first-boot-lib.sh || {
    printf 'kayra-first-run: cannot source first-boot-lib.sh\n' >&2
    return 1
}

note() {
    printf 'kayra-first-run: %s\n' "$*" >&2
}

# run_step <description> <command...>
run_step() {
    _step_desc=$1
    shift

    if "$@"; then
        return 0
    fi
    FAILURES=$((FAILURES + 1))
    note "$_step_desc failed"
    return 1
}

# run_helper <description> <path> <optional|required>
# A missing optional helper is skipped; a missing required helper is a failure.
run_helper() {
    _helper_desc=$1
    _helper_path=$2
    _helper_mode=$3

    if [ ! -x "$_helper_path" ]; then
        if [ "$_helper_mode" = optional ]; then
            note "skipping $_helper_desc: $_helper_path is not executable"
            return 0
        fi
        FAILURES=$((FAILURES + 1))
        note "$_helper_desc failed: $_helper_path is not executable"
        return 1
    fi
    run_step "$_helper_desc" "$_helper_path"
}

mkdir -p "$(dirname "$MARKER")" || {
    note "cannot create $MARKER directory"
    return 1
}

run_step "regreet permissions" kayra_fix_regreet_perms
run_step "machine id" kayra_init_machine_id
run_step "pipewire configuration" kayra_setup_pipewire
run_step "cups-pdf configuration" kayra_configure_cups_pdf
run_helper "package builder setup" /usr/libexec/kayra-package-services/setup-builder.sh optional
run_step "service activation" kayra_enable_services
run_step "PDF printer seed" kayra_seed_pdf_printer

run_helper "first-run group setup" /usr/bin/kayra-first-run-groups.sh required
run_helper "GPU initramfs policy" /usr/bin/kayra-gpu-initramfs.sh required
run_helper "Realtek rtw88 workaround" /usr/bin/kayra-rtw88-fixup.sh required

if [ "$FAILURES" -ne 0 ]; then
    note "$FAILURES step(s) failed; marker not written, retrying on next boot"
    return 1
fi

touch "$MARKER" || {
    note "cannot create $MARKER"
    return 1
}
return 0
