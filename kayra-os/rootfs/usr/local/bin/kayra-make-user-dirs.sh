#!/bin/bash
#
# kayra-make-user-dirs.sh - Create the Kayra OS home directory layout.
#
# Creates the XDG user directories defined in ~/.config/user-dirs.dirs and the
# Kayra workspace directory ~/Workspace. When the XDG file is missing the
# English defaults are used. It is idempotent and runs on the first login.
#
# Usage: kayra-make-user-dirs.sh
#
# Used commands: mkdir, printf
# Used libraries: xdg-dirs.sh
#
set -uo pipefail
export LC_ALL=C.UTF-8

source /usr/local/lib/kayra/xdg-dirs.sh

if [ -z "${HOME:-}" ]; then
    printf 'kayra-make-user-dirs: HOME is not set\n' >&2
    exit 1
fi

failed=0

make_dir() {
    mkdir -p -- "$1" || {
        printf 'kayra-make-user-dirs: cannot create %s\n' "$1" >&2
        failed=1
    }
}

for key in DESKTOP DOCUMENTS DOWNLOAD MUSIC PICTURES PUBLICSHARE TEMPLATES VIDEOS
do
    dir=$(xdg_dir "$key") || continue
    case $dir in
        ''|"$HOME") continue ;;
        *..*)
            printf 'kayra-make-user-dirs: skipping unsafe path: %s\n' "$dir" >&2
            continue
            ;;
        /*) ;;
        *)
            printf 'kayra-make-user-dirs: skipping non-absolute path: %s\n' "$dir" >&2
            continue
            ;;
    esac
    make_dir "$dir"
done

make_dir "$HOME/Workspace"

exit "$failed"
