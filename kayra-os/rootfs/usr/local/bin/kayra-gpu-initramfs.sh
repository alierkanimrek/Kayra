#!/usr/bin/env bash
#
# kayra-gpu-initramfs.sh - Keep a secondary NVIDIA GPU out of the initramfs.
#
# Called once from /etc/runit/core-services/07-first-run-actions.sh after an
# installation. If the machine has an NVIDIA display device that is not the
# boot VGA (for example an Optimus laptop with Intel and NVIDIA), the script
# writes /etc/dracut.conf.d/50-no-nvidia-initramfs.conf. dracut reads that
# file on the next image build and leaves the NVIDIA drivers and firmware out
# of the early boot image. The modules still load from the root filesystem
# when a session needs them. Removing the drop-in restores the default
# behaviour; the next kernel update then builds a full image again.
#
# The helper is idempotent and only ever writes that one drop-in. It does not
# regenerate an initramfs and has no options: the first-boot marker in
# 07-first-run-actions.sh already makes sure it runs only once.
#
# Usage: kayra-gpu-initramfs.sh
#
# Used commands: install, mktemp, mv, read
#
set -uo pipefail
export LC_ALL=C.UTF-8
PATH=/usr/bin:/usr/sbin:/bin:/sbin:/usr/local/bin:/usr/local/sbin
umask 022

(( EUID == 0 )) || exit 0

CONF=/etc/dracut.conf.d/50-no-nvidia-initramfs.conf
SYSFS=${KAYRA_GPU_SYSFS:-/sys}    # test override only

nvidia_seen=0
nvidia_primary=0
other_display=0

for dev in "$SYSFS"/bus/pci/devices/*; do
    [ -r "$dev/class" ] && [ -r "$dev/vendor" ] || continue
    read -r class < "$dev/class" || continue
    case $class in
        0x0300*|0x0302*|0x0380*) ;;
        *) continue ;;
    esac
    read -r vendor < "$dev/vendor" || continue
    if [ "$vendor" = 0x10de ]; then
        nvidia_seen=1
        boot=0
        [ -r "$dev/boot_vga" ] && read -r boot < "$dev/boot_vga"
        [ "$boot" = 1 ] && nvidia_primary=1
    else
        other_display=1
    fi
done

# No NVIDIA GPU, NVIDIA is the boot GPU, or no other display device: the
# initramfs keeps the current behaviour and no drop-in is written.
if [ "$nvidia_seen" = 0 ] || [ "$nvidia_primary" = 1 ] || [ "$other_display" = 0 ]; then
    exit 0
fi

install -d -m 0755 -o root -g root /etc/dracut.conf.d || exit 0
tmp=$(mktemp /etc/dracut.conf.d/.50-no-nvidia.XXXXXX) || exit 0
{
    echo '# Managed by kayra-gpu-initramfs.sh -- do not edit.'
    echo '# Secondary NVIDIA GPU found; keep its drivers out of the initramfs.'
    echo 'omit_drivers+=" nvidia nvidia_drm nvidia_modeset nvidia_uvm nouveau "'
} > "$tmp" || { rm -f "$tmp"; exit 0; }
chmod 0644 "$tmp"
mv -f "$tmp" "$CONF" || { rm -f "$tmp"; exit 0; }
