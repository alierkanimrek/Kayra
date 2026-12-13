#!/bin/bash
#
# xdg-dirs.sh - Resolve the XDG user directories (source it; do not execute).
#
# xdg_dir <KEY>
#   Prints the path configured in ~/.config/user-dirs.dirs for KEY:
#   DESKTOP, DOCUMENTS, DOWNLOAD, MUSIC, PICTURES, PUBLICSHARE, TEMPLATES or
#   VIDEOS. A "$HOME" or "${HOME}" prefix is expanded to the home directory.
#   When the file or the key is missing the English default under $HOME is
#   printed. Unknown keys return 1.
#
# The file is data, never a shell script: values are parsed with awk and are
# never evaluated.
#
# Usage in a script:
#   source /usr/local/lib/kayra/xdg-dirs.sh
#   dir=$(xdg_dir PICTURES)
#
# Used commands: awk, printf
#

_xdg_dir_var() {
    case "${1:-}" in
        DESKTOP) printf '%s\n' XDG_DESKTOP_DIR ;;
        DOCUMENTS) printf '%s\n' XDG_DOCUMENTS_DIR ;;
        DOWNLOAD) printf '%s\n' XDG_DOWNLOAD_DIR ;;
        MUSIC) printf '%s\n' XDG_MUSIC_DIR ;;
        PICTURES) printf '%s\n' XDG_PICTURES_DIR ;;
        PUBLICSHARE) printf '%s\n' XDG_PUBLICSHARE_DIR ;;
        TEMPLATES) printf '%s\n' XDG_TEMPLATES_DIR ;;
        VIDEOS) printf '%s\n' XDG_VIDEOS_DIR ;;
        *) return 1 ;;
    esac
}

xdg_dir() {
    local key=${1:-} var fallback value=""

    var=$(_xdg_dir_var "$key") || return 1
    case $key in
        DESKTOP) fallback=Desktop ;;
        DOCUMENTS) fallback=Documents ;;
        DOWNLOAD) fallback=Downloads ;;
        MUSIC) fallback=Music ;;
        PICTURES) fallback=Pictures ;;
        PUBLICSHARE) fallback=Public ;;
        TEMPLATES) fallback=Templates ;;
        VIDEOS) fallback=Videos ;;
    esac

    if [ -n "${HOME:-}" ] && [ -r "$HOME/.config/user-dirs.dirs" ]; then
        value=$(awk -v var="$var" -v home="$HOME" '
            index($0, var "=") == 1 {
                value = $0
                sub(/^[^=]*=/, "", value)
                gsub(/^"|"$/, "", value)
                if (value == "$HOME" || value ~ /^\$HOME\//)
                    sub(/^\$HOME/, home, value)
                else if (value == "${HOME}" || value ~ /^\$\{HOME\}\//)
                    sub(/^\$\{HOME\}/, home, value)
                print value
                exit
            }
        ' "$HOME/.config/user-dirs.dirs")
    fi

    [ -n "$value" ] || value="${HOME:-}/$fallback"
    printf '%s\n' "$value"
}
