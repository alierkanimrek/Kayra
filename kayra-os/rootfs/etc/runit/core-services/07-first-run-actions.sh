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
# Used libraries: none.
# Used commands: awk, chown, dirname, grep, install, ln, mkdir, printf, sed,
#                touch, kayra-first-run-groups.sh, kayra-gpu-initramfs.sh,
#                kayra-rtw88-fixup.sh, setup-builder.sh
#

MARKER="/var/lib/kayra-firstboot-done"
CONF="/etc/default/kayra.conf"
FAILURES=0

# We are still in the live/installer session - do nothing.
if [ -d /run/initramfs/live ]; then
    return 0
fi

# Already ran on this installed system - do nothing.
if [ -e "$MARKER" ]; then
    return 0
fi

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

# ensure_symlink <source> <target>
ensure_symlink() {
    if [ -e "$2" ] || [ -L "$2" ]; then
        return 0
    fi
    ln -s "$1" "$2"
}

chown_regreet() {
    for _dir in /var/log/regreet /var/lib/regreet; do
        [ -d "$_dir" ] || continue
        chown -R _greeter:_greeter "$_dir" || return 1
    done
    return 0
}

setup_pipewire() {
    mkdir -p /etc/pipewire/pipewire.conf.d /etc/alsa/conf.d || return 1

    ensure_symlink /usr/share/examples/wireplumber/10-wireplumber.conf \
        /etc/pipewire/pipewire.conf.d/10-wireplumber.conf || return 1
    ensure_symlink /usr/share/examples/pipewire/20-pipewire-pulse.conf \
        /etc/pipewire/pipewire.conf.d/20-pipewire-pulse.conf || return 1
    ensure_symlink /usr/share/alsa/alsa.conf.d/50-pipewire.conf \
        /etc/alsa/conf.d/50-pipewire.conf || return 1
    ensure_symlink /usr/share/alsa/alsa.conf.d/99-pipewire-default.conf \
        /etc/alsa/conf.d/99-pipewire-default.conf || return 1
}

# Cups PDF dir: print into a hidden per-user spool and let the postprocessing
# helper move each job to the localized XDG Documents directory.
configure_cups_pdf() {
    _cups_conf=/etc/cups/cups-pdf.conf

    [ -r "$_cups_conf" ] || return 1

    if ! grep -q '^Out .*\.local/share/kayra/print/' "$_cups_conf"; then
        # shellcheck disable=SC2016 # ${HOME} is expanded by cups-pdf.
        sed -i 's|^#*Out .*|Out ${HOME}/.local/share/kayra/print/|' "$_cups_conf" ||
            return 1
    fi

    if grep -q '^PostProcessing /usr/local/libexec/kayra-cups-pdf/print-to-xdg$' "$_cups_conf"; then
        return 0
    fi
    if grep -q '^#*PostProcessing' "$_cups_conf"; then
        sed -i 's|^#*PostProcessing.*|PostProcessing /usr/local/libexec/kayra-cups-pdf/print-to-xdg|' "$_cups_conf" ||
            return 1
    else
        printf '\nPostProcessing /usr/local/libexec/kayra-cups-pdf/print-to-xdg\n' \
            >>"$_cups_conf" || return 1
    fi
}

enable_services() {
    [ -r "$CONF" ] || return 1
    _services=$(sed -n 's/^enabled_services="\(.*\)"$/\1/p' "$CONF" | head -n 1)
    [ -n "$_services" ] || return 1

    for _svc in $_services; do
        case "$_svc" in
            *[!A-Za-z0-9._-]*)
                note "invalid service name in enabled_services: $_svc"
                return 1
                ;;
        esac

        if [ ! -d "/etc/sv/$_svc" ]; then
            note "skipping missing service directory: /etc/sv/$_svc"
            continue
        fi

        _target="/etc/runit/runsvdir/current/$_svc"
        ensure_symlink "/etc/sv/$_svc" "$_target" || return 1
    done
}

seed_pdf_printer() {
    # cupsd is started later by stage 2, so lpadmin cannot reach a running
    # scheduler here. Seed the queue files instead; cupsd reads them when it
    # starts and completes the missing printer attributes itself.
    install -d -m 0755 -o root -g lp /etc/cups/ppd || return 1
    install -m 0644 -o root -g lp \
        /usr/share/cups/model/CUPS-PDF_opt.ppd /etc/cups/ppd/PDF.ppd || return 1
    install -m 0600 -o root -g lp \
        /usr/local/share/kayra/cups/printers.conf /etc/cups/printers.conf
}

mkdir -p "$(dirname "$MARKER")" || {
    note "cannot create $MARKER directory"
    return 1
}

run_step "regreet permissions" chown_regreet
run_step "pipewire configuration" setup_pipewire
run_step "cups-pdf configuration" configure_cups_pdf
run_helper "package builder setup" /usr/local/libexec/kayra-package-services/setup-builder.sh optional
run_step "service activation" enable_services
run_step "PDF printer seed" seed_pdf_printer

run_helper "first-run group setup" /usr/local/bin/kayra-first-run-groups.sh required
run_helper "GPU initramfs policy" /usr/local/bin/kayra-gpu-initramfs.sh required
run_helper "Realtek rtw88 workaround" /usr/local/bin/kayra-rtw88-fixup.sh required

if [ "$FAILURES" -ne 0 ]; then
    note "$FAILURES step(s) failed; marker not written, retrying on next boot"
    return 1
fi

touch "$MARKER" || {
    note "cannot create $MARKER"
    return 1
}
return 0
