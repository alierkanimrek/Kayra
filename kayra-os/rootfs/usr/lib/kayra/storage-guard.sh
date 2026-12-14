#!/usr/bin/env bash
#
# storage-guard.sh - block-device guards for the Kayra storage tools
#                    (source it; do not execute it).
#
# The library is shared by the desktop format menu and the privileged
# format-helper. It does not use i18n, notifications or $HOME, so it is safe
# to source from both a user session and a pkexec helper.
#
# API
#   sg_field <device> <field>
#       Print one lsblk field of the device (TYPE, RO, FSTYPE, ...).
#   sg_parent_disk <device>
#       Print the kernel name of the parent disk (sdb for /dev/sdb1).
#   sg_ancestor_disks <device>
#       Print the kernel names of every disk in the device chain, so a
#       filesystem on a dm-crypt/LVM device still resolves to its disk.
#   sg_is_partition <device>
#   sg_is_removable <device>
#   sg_is_read_only <device>
#   sg_has_children <device>
#   sg_is_protected <device>
#       Return 0 when the device or one of its ancestor disks backs the root,
#       boot, usr, var or home filesystem, active swap, or the kernel root=/
#       resume= device.
#   sg_check_format_target <device>
#       Return 0 when the device may be formatted as an existing removable
#       partition. On failure SG_REASON is set to one of:
#       invalid, not_partition, not_removable, readonly, children, layered,
#       system
#   sg_reason_text <reason>
#       Print the English text for a SG_REASON value.
#
# GLOBALS
#   SG_REASON   reason token set by sg_check_format_target
#
# Used commands: lsblk, findmnt, blkid, awk, grep, head, wc, cat, basename
#

SG_REASON=""

# sg_field <device> <field>
sg_field() {
    local dev=${1:-} field=${2:-}
    [ -n "$dev" ] && [ -n "$field" ] || return 1
    lsblk -dnro "$field" "$dev" 2>/dev/null | head -n1
}

# sg_parent_disk <device>
sg_parent_disk() {
    local dev=${1:-} parent
    [ -n "$dev" ] || return 1
    parent=$(lsblk -dnro PKNAME "$dev" 2>/dev/null | head -n1)
    if [ -n "$parent" ]; then
        printf '%s\n' "$parent"
    else
        basename -- "$dev"
    fi
}

# sg_ancestor_disks <device>
sg_ancestor_disks() {
    local dev=${1:-}
    [ -b "$dev" ] || return 1
    lsblk -r -sno NAME,TYPE "$dev" 2>/dev/null |
        awk '$2 == "disk" { print $1 }'
}

# sg_is_partition <device>
sg_is_partition() {
    [ "$(sg_field "${1:-}" TYPE)" = "part" ]
}

# sg_is_removable <device>
sg_is_removable() {
    local dev=${1:-} parent removable
    [ -n "$dev" ] || return 1
    parent=$(sg_parent_disk "$dev") || return 1
    [ -n "$parent" ] || return 1
    removable=$(cat "/sys/class/block/$parent/removable" 2>/dev/null)
    [ "$removable" = "1" ]
}

# sg_is_read_only <device>
sg_is_read_only() {
    [ "$(sg_field "${1:-}" RO)" = "1" ]
}

# sg_has_children <device>
sg_has_children() {
    local dev=${1:-} count
    [ -n "$dev" ] || return 1
    count=$(lsblk -nrno NAME "$dev" 2>/dev/null | wc -l)
    [ "$count" -gt 1 ]
}

# sg_is_protected <device>
sg_is_protected() {
    local dev=${1:-} parent src clean
    local -a sources=()
    local -a cmdline=()

    [ -n "$dev" ] || return 1
    parent=$(sg_parent_disk "$dev") || return 1
    [ -n "$parent" ] || return 1

    # Filesystems that make the disk a system disk. findmnt -T resolves a
    # missing path to its closest existing parent mount, which is harmless.
    mapfile -t sources < <(
        for target in / /boot /boot/efi /usr /var /home \
                /run/initramfs /run/initramfs/live; do
            findmnt -rn -T "$target" -o SOURCE 2>/dev/null
        done
        awk 'NR > 1 { print $1 }' /proc/swaps 2>/dev/null
    )

    for src in "${sources[@]}"; do
        [ -n "$src" ] || continue
        clean=${src%%[*}
        [ -b "$clean" ] || continue
        if sg_ancestor_disks "$clean" | grep -Fqx "$parent"; then
            return 0
        fi
    done

    # The kernel may boot from a device that is not visible in findmnt, for
    # example a live medium. Resolve root= and resume= as well.
    read -r -a cmdline < /proc/cmdline 2>/dev/null || true
    for src in "${cmdline[@]}"; do
        case "$src" in
            root=*|resume=*) ;;
            *) continue ;;
        esac
        clean=${src#*=}
        case "$clean" in
            UUID=*) clean=$(blkid -U "${clean#UUID=}" -o device 2>/dev/null | head -n1) ;;
            PARTUUID=*) clean=$(blkid -t "PARTUUID=${clean#PARTUUID=}" -o device 2>/dev/null | head -n1) ;;
            LABEL=*) clean=$(blkid -L "${clean#LABEL=}" -o device 2>/dev/null | head -n1) ;;
            /dev/*) ;;
            *) clean="" ;;
        esac
        [ -n "$clean" ] && [ -b "$clean" ] || continue
        if sg_ancestor_disks "$clean" | grep -Fqx "$parent"; then
            return 0
        fi
    done

    return 1
}

# sg_check_format_target <device>
sg_check_format_target() {
    local dev=${1:-} fstype
    SG_REASON=""

    if [ -z "$dev" ] || [ ! -b "$dev" ]; then
        SG_REASON=invalid
        return 1
    fi
    if ! sg_is_partition "$dev"; then
        SG_REASON=not_partition
        return 1
    fi
    if sg_is_read_only "$dev"; then
        SG_REASON=readonly
        return 1
    fi
    if ! sg_is_removable "$dev"; then
        SG_REASON=not_removable
        return 1
    fi
    if sg_has_children "$dev"; then
        SG_REASON=children
        return 1
    fi
    fstype=$(sg_field "$dev" FSTYPE)
    case "$fstype" in
        crypto_LUKS|linux_raid_member|LVM2_member)
            SG_REASON=layered
            return 1
            ;;
    esac
    if sg_is_protected "$dev"; then
        SG_REASON=system
        return 1
    fi
    return 0
}

# sg_reason_text <reason>
sg_reason_text() {
    case "${1:-}" in
        invalid) printf '%s\n' "invalid device" ;;
        not_partition) printf '%s\n' "not a partition" ;;
        not_removable) printf '%s\n' "not a removable device" ;;
        readonly) printf '%s\n' "read-only device" ;;
        children) printf '%s\n' "device has child block devices" ;;
        layered) printf '%s\n' "device contains a layered block device" ;;
        system) printf '%s\n' "system or boot device" ;;
        *) printf '%s\n' "unknown reason" ;;
    esac
}
