#!/usr/bin/env bash
#
# kayra-share-menu.sh - File sharing helper for the Kayra OS desktop.
#
# Purpose:
#   Put the existing file sharing tools behind one small fuzzel menu:
#     - Connect to server: open an SMB/FTP/SFTP/WebDAV/NFS address in Thunar
#       (gvfs-smb and the other gvfs backends do the real work).
#     - Open Public folder: ~/Public, the XDG public share directory.
#     - Send by email: attach the selected files to a new message with the
#       default mail client (xdg-email).
#     - Copy path: put the selected paths on the Wayland clipboard.
#
#   The script does not run a server and installs nothing. It only makes the
#   already available clients discoverable from Thunar and the system menu.
#
# Usage:
#   kayra-share-menu.sh                 # connect / public menu
#   kayra-share-menu.sh menu            # same as above
#   kayra-share-menu.sh send FILE...    # Thunar custom action ("Share")
#   kayra-share-menu.sh connect         # ask for a server address
#   kayra-share-menu.sh public          # open ~/Public
#
# Commands used: fuzzel, pkill, thunar, xdg-email, wl-copy, printf, awk,
#                swaymsg (optional pointer move), notify-send (via notify.sh)
#
# Dependencies: fuzzel, Thunar, gvfs-smb (gvfs), xdg-utils (xdg-email),
#               wl-clipboard (wl-copy). All are in kayra-os/packages.txt.
#
# Design: short fixed menus use --minimal-lines and --hide-prompt. The server
# address prompt needs input, so it uses --prompt and fuzzel's default height.
#

set -uo pipefail
export LC_ALL=C.UTF-8

source /usr/local/lib/kayra/i18n.sh
declare -n MSG=i18n_SHARE_MENU
source /usr/local/lib/kayra/klog.sh
source /usr/local/lib/kayra/notify.sh
source /usr/local/lib/kayra/xdg-dirs.sh
source /usr/local/lib/kayra/kayra-lib.sh

# Symbols Nerd Font Mono (MDI) codepoints for the menu rows.
ICON_CONNECT=$(printf '%b' '\U000F024C')   # folder_shared
ICON_PUBLIC=$(printf '%b' '\U000F0770')    # folder_open
ICON_EMAIL=$(printf '%b' '\U000F048A')     # send
ICON_COPY=$(printf '%b' '\U000F018F')      # content_copy

# Notification icon (share).
NOTIFY_ICON='\U000F0497'

# Selected files, filled by the "send" subcommand.
declare -a FILES=()

# ------------------------------------------------------------------
# Helpers
# ------------------------------------------------------------------

# Close an open fuzzel before showing a new menu and move the pointer to the
# menu anchor when the caller asked for it (same behavior as the other menus).
prepare_menu() {
    pkill -x fuzzel 2>/dev/null || true
    [[ ${KAYRA_MOVE_POINTER:-0} == 1 ]] && \
        swaymsg seat - cursor move 0 50 >/dev/null 2>&1 || true
}

# Normalize a user supplied server address and print it.
# Returns non-zero for empty input, whitespace/control characters or an
# unsupported scheme.
normalize_server() {
    local value=${1:-}

    [[ -n $value ]] || return 1
    [[ $value =~ [[:space:][:cntrl:]] ]] && return 1

    case $value in
        *://*) ;;
        *) value="smb://$value" ;;
    esac

    case ${value%%://*} in
        smb|ftp|sftp|dav|davs|nfs) ;;
        *) return 1 ;;
    esac

    printf '%s\n' "$value"
}

# Open a fuzzel menu and print the selected line. Arguments are the menu rows.
show_menu() {
    local width selected

    prepare_menu
    width=$(printf '%s\n' "$@" | \
        menu_width_stdin "" 1)

    selected=$(printf '%s\n' "$@" | \
        fuzzel --dmenu --anchor=top-right --log-no-syslog --minimal-lines \
            --hide-prompt --width="$width") || true
    unset KAYRA_MOVE_POINTER

    printf '%s\n' "$selected"
}

# ------------------------------------------------------------------
# Actions
# ------------------------------------------------------------------

open_public() {
    local dir="${XDG_PUBLICSHARE_DIR:-$(xdg_dir PUBLICSHARE)}"

    mkdir -p "$dir" 2>/dev/null || true
    log INFO "Opening the public folder"
    thunar "$dir" >/dev/null 2>&1 &
}

connect_dialog() {
    local input url

    prepare_menu
    input=$(printf '' | fuzzel --dmenu --log-no-syslog \
        --prompt="${MSG[PROMPT_SERVER]}" --width=64) || true
    unset KAYRA_MOVE_POINTER

    [[ -n $input ]] || exit 0

    if ! url=$(normalize_server "$input"); then
        log WARN "Rejected server address"
        notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_BAD_ADDRESS]}"
        exit 1
    fi

    log INFO "Opening a server address"
    thunar "$url" >/dev/null 2>&1 &
}

send_email() {
    local -a args=()
    local -a files=()
    local file

    for file in "${FILES[@]}"; do
        [[ -f $file ]] && files+=("$file") && args+=(--attach "$file")
    done

    if ((${#files[@]} == 0)); then
        log WARN "No regular file to attach"
        notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_NO_FILES]}"
        exit 1
    fi

    log INFO "Opening a mail draft with ${#files[@]} attachment(s)"
    if ! xdg-email "${args[@]}"; then
        log ERROR "xdg-email failed"
        notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_EMAIL_FAILED]}"
        exit 1
    fi
}

copy_paths() {
    if ! printf '%s\n' "${FILES[@]}" | wl-copy; then
        log ERROR "wl-copy failed"
        notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_COPY_FAILED]}"
        exit 1
    fi

    log INFO "Copied ${#FILES[@]} path(s) to the clipboard"
    notify_ok "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_COPIED]}"
}

# Build and dispatch the menu for the current mode.
run_menu() {
    local -a lines=()
    local selected

    if ((${#FILES[@]})); then
        local has_file=0 file
        for file in "${FILES[@]}"; do
            [[ -f $file ]] && has_file=1 && break
        done
        [[ $has_file -eq 1 ]] && lines+=("$ICON_EMAIL  ${MSG[ITEM_EMAIL]}")
        lines+=("$ICON_COPY  ${MSG[ITEM_COPY]}")
    else
        lines+=("$ICON_CONNECT  ${MSG[ITEM_CONNECT]}")
        lines+=("$ICON_PUBLIC  ${MSG[ITEM_PUBLIC]}")
    fi

    selected=$(show_menu "${lines[@]}")
    [[ -n $selected ]] || exit 0

    case "$selected" in
        "$ICON_CONNECT  ${MSG[ITEM_CONNECT]}") connect_dialog ;;
        "$ICON_PUBLIC  ${MSG[ITEM_PUBLIC]}")   open_public ;;
        "$ICON_EMAIL  ${MSG[ITEM_EMAIL]}")     send_email ;;
        "$ICON_COPY  ${MSG[ITEM_COPY]}")       copy_paths ;;
        *) exit 0 ;;
    esac
}

# ------------------------------------------------------------------
# Main
# ------------------------------------------------------------------

case "${1:-menu}" in
    menu)
        run_menu
        ;;
    send)
        shift
        for path in "$@"; do
            if [[ -e $path ]]; then
                FILES+=("$path")
            else
                log WARN "Skipping missing path"
            fi
        done
        if ((${#FILES[@]} == 0)); then
            notify_error "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_NO_FILES]}"
            exit 1
        fi
        run_menu
        ;;
    connect) connect_dialog ;;
    public)  open_public ;;
    *)
        printf 'Usage: %s [menu|send FILE...|connect|public]\n' "${0##*/}" >&2
        exit 2
        ;;
esac

exit 0
