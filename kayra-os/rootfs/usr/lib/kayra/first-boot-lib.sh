#!/bin/sh
# first-boot-lib.sh - shared first-boot/package-install actions (source it).
#
# Shared by 07-first-run-actions.sh and the kayra-base INSTALL script.
# All paths are relative to the target root, so the caller must run with the
# target root as its current directory.
#
# API
#   kayra_ensure_symlink <source> <target>
#   kayra_fix_regreet_perms
#   kayra_setup_pipewire
#   kayra_configure_cups_pdf
#   kayra_enable_services
#   kayra_seed_pdf_printer
#   kayra_init_machine_id
#
# Used commands: chmod, chown, grep, head, install, ln, mkdir, printf, sed, tr

kayra_ensure_symlink() {
    if [ -e "$2" ] || [ -L "$2" ]; then
        return 0
    fi
    ln -s "$1" "$2"
}

kayra_fix_regreet_perms() {
    for _kfr_dir in var/log/regreet var/lib/regreet; do
        [ -d "$_kfr_dir" ] || continue
        chown -R _greeter:_greeter "$_kfr_dir" || return 1
    done
    return 0
}

kayra_setup_pipewire() {
    mkdir -p etc/pipewire/pipewire.conf.d etc/alsa/conf.d || return 1

    kayra_ensure_symlink /usr/share/examples/wireplumber/10-wireplumber.conf \
        etc/pipewire/pipewire.conf.d/10-wireplumber.conf || return 1
    kayra_ensure_symlink /usr/share/examples/pipewire/20-pipewire-pulse.conf \
        etc/pipewire/pipewire.conf.d/20-pipewire-pulse.conf || return 1
    kayra_ensure_symlink /usr/share/alsa/alsa.conf.d/50-pipewire.conf \
        etc/alsa/conf.d/50-pipewire.conf || return 1
    kayra_ensure_symlink /usr/share/alsa/alsa.conf.d/99-pipewire-default.conf \
        etc/alsa/conf.d/99-pipewire-default.conf || return 1
}

# Cups PDF dir: print into a hidden per-user spool and let the postprocessing
# helper move each job to the localized XDG Documents directory.
kayra_configure_cups_pdf() {
    _kcp_conf=etc/cups/cups-pdf.conf

    [ -r "$_kcp_conf" ] || return 1

    if ! grep -q '^Out .*\.local/share/kayra/print/' "$_kcp_conf"; then
        # shellcheck disable=SC2016 # ${HOME} is expanded by cups-pdf.
        sed -i 's|^#*Out .*|Out ${HOME}/.local/share/kayra/print/|' "$_kcp_conf" ||
            return 1
    fi

    if grep -q '^PostProcessing /usr/libexec/kayra-cups-pdf/print-to-xdg$' "$_kcp_conf"; then
        return 0
    fi
    if grep -q '^#*PostProcessing' "$_kcp_conf"; then
        sed -i 's|^#*PostProcessing.*|PostProcessing /usr/libexec/kayra-cups-pdf/print-to-xdg|' "$_kcp_conf" ||
            return 1
    else
        printf '\nPostProcessing /usr/libexec/kayra-cups-pdf/print-to-xdg\n' \
            >>"$_kcp_conf" || return 1
    fi
}

kayra_enable_services() {
    _kes_conf=etc/default/kayra.conf

    [ -r "$_kes_conf" ] || return 1
    _kes_services=$(sed -n 's/^enabled_services="\(.*\)"$/\1/p' "$_kes_conf" | head -n 1)
    [ -n "$_kes_services" ] || return 0

    if [ -d var/service ]; then
        _kes_dir=var/service
    else
        _kes_dir=etc/runit/runsvdir/current
        if [ ! -d "$_kes_dir" ]; then
            # runit-void may not have configured yet (for example during an
            # ISO package build). First boot retries activation later.
            return 0
        fi
    fi

    for _kes_svc in $_kes_services; do
        case "$_kes_svc" in
            *[!A-Za-z0-9._-]*)
                printf 'kayra-first-boot: invalid service name: %s\n' "$_kes_svc" >&2
                return 1
                ;;
        esac
        [ -d "etc/sv/$_kes_svc" ] || continue
        kayra_ensure_symlink "/etc/sv/$_kes_svc" "$_kes_dir/$_kes_svc" || return 1
    done
}

kayra_seed_pdf_printer() {
    # cupsd is started later, so seed the queue files; cupsd completes the
    # missing printer attributes when it starts.
    install -d -m 0755 -o root -g lp etc/cups/ppd || return 1
    install -m 0644 -o root -g lp \
        usr/share/cups/model/CUPS-PDF_opt.ppd etc/cups/ppd/PDF.ppd || return 1
    install -m 0600 -o root -g lp \
        usr/share/kayra/cups/printers.conf etc/cups/printers.conf
}

# Generate a fresh 32 hex character machine-id for this installation and
# write it to both locations. It always replaces the existing value so an
# id copied from the live image is never shared by installed systems.
kayra_init_machine_id() {
    _kim_id=$(tr -d '-' </proc/sys/kernel/random/uuid 2>/dev/null) || return 1
    [ "${#_kim_id}" -eq 32 ] || return 1
    case "$_kim_id" in
        *[!0-9a-f]*) return 1 ;;
    esac

    mkdir -p etc var/lib/dbus || return 1
    printf '%s\n' "$_kim_id" >etc/machine-id || return 1
    chmod 0644 etc/machine-id || return 1
    printf '%s\n' "$_kim_id" >var/lib/dbus/machine-id || return 1
    chmod 0644 var/lib/dbus/machine-id || return 1
}
