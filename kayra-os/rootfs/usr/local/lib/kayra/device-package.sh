#!/usr/bin/env bash
#
# device-package.sh - best-effort external driver package search for Kayra
#                     Hardware Inspector (source it; do not execute).
#
# LKDDb covers in-tree drivers. When neither the running kernel nor a newer
# kernel knows the device, the driver may be a separate package (for example a
# DKMS package). There is no hand-maintained device -> package table, so this
# is a keyword search in the XBPS repository and its result is only a hint.
#
# API
#   pkg_search <keyword>          Print matching package names, one per line.
#   pkg_candidates <device-json>  Print driver-like package candidates.
#   pkg_installed <package>       Return 0 when the package is installed.
#   pkg_metadata <package>        Print the xbps-query -R -S metadata.
#
# Used commands: jq, xbps-query, awk, sed, tr, sort
#

pkg_search() {
    local keyword=$1

    [ -n "$keyword" ] || return 1
    xbps-query -R -s "$keyword" 2>/dev/null |
        awk '$1 == "[-]" || $1 == "[*]" { print $2 }' |
        sed 's/-[0-9][^-]*$//' |
        sort -u
}

pkg_installed() {
    local package=$1

    xbps-query -S "$package" >/dev/null 2>&1
}

# pkg_candidates <device-json>
# Extract useful words from the vendor/product strings and keep packages whose
# name or description looks like a driver/firmware package.
pkg_candidates() {
    local json=$1 words keyword candidates

    words=$(printf '%s' "$json" | jq -r '
        [(.vendor // ""), (.product // ""), (.device // "")]
        | join(" ")
        | gsub("[^A-Za-z0-9]+"; " ")
        | split(" ")
        | map(select(length >= 4))
        | unique
        | .[]
    ' 2>/dev/null)

    candidates=$(mktemp) || return 1
    : > "$candidates"

    while IFS= read -r keyword; do
        [ -n "$keyword" ] || continue
        # Generic hardware words produce unrelated package matches. They are
        # not device-specific enough for a package recommendation.
        case "$keyword" in
            Linux|linux|Foundation|foundation|Corporation|corporation|Corp|corp|Inc|inc|Ltd|ltd|Technology|technology|Controller|controller|Host|host|Hub|hub|Generic|generic|Device|device|USB|usb|PCI|pci|EHCI|ehci|OHCI|ohci|XHCI|xhci|UHCI|uhci|Root|root|Standard|standard|Interface|interface)
                continue
                ;;
        esac
        case "$keyword" in
            *[!0-9]*) ;;
            *) continue ;;
        esac
        pkg_search "$keyword" |
            grep -iE '(dkms|driver|firmware|wireless|wifi|bluetooth|network|ethernet|gpu|drm)' \
                >> "$candidates" 2>/dev/null || true
    done <<< "$words"

    sort -u "$candidates"
    rm -f "$candidates"
}

pkg_metadata() {
    local package=$1

    xbps-query -R -S "$package" 2>/dev/null
}
