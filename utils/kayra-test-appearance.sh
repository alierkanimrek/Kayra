#!/bin/bash
#
# kayra-test-appearance.sh - Apply the current appearance changes to a live system.
#
# Developer helper. It is never installed. The Kayra xbps packages (themes,
# artwork, nerd font) must already be installed; use it to test the user and
# greeter appearance configuration without building an ISO.
#
# System files are installed with sudo; the user configuration is installed with
# the invoking user's ownership. Existing files are archived under
# ~/.cache/kayra/appearance-test-<timestamp>/ before they are replaced.
#
# Usage:
#   utils/kayra-test-appearance.sh [--dry-run] [--greeter] [--no-reload]
#   utils/kayra-test-appearance.sh --restore <backup-dir>
#
# Options:
#   --dry-run    Print the planned changes without modifying anything.
#   --greeter    Also install regreet.toml and regreet.css (next login only).
#   --no-reload  Do not reload Sway, Waybar or SwayNC.
#   --restore    Restore the files saved in the given backup directory.
#
# The script must be run by the desktop user, not by root directly. It uses
# sudo for /usr/share, /etc/greetd and the icon cache.
#
set -euo pipefail
export LC_ALL=C.UTF-8

SCRIPT_DIR=$(cd -- "$(dirname -- "$0")" && pwd -P)
REPO=${KAYRA_REPO:-$(dirname -- "$SCRIPT_DIR")}
SRC=$REPO/kayra-os/rootfs

DRY_RUN=0
GREETER=0
RELOAD=1
RESTORE_DIR=""

die() { printf 'kayra-test-appearance: %s\n' "$*" >&2; exit 1; }
log() { printf 'kayra-test-appearance: %s\n' "$*"; }

usage() {
  sed -n '2,23p' "$0" | sed 's/^# \{0,1\}//'
}

while (($#)); do
  case $1 in
    --dry-run) DRY_RUN=1 ;;
    --greeter) GREETER=1 ;;
    --no-reload) RELOAD=0 ;;
    --restore)
      (($# >= 2)) || die "--restore needs a backup directory"
      RESTORE_DIR=$2
      shift
      ;;
    -h|--help) usage; exit 0 ;;
    *) die "unknown argument: $1 (try --help)" ;;
  esac
  shift
done

[[ -d $SRC ]] || die "not a Kayra repo (missing kayra-os/rootfs): $REPO"

# The system files need root; the desktop files must be written as the user.
if (( EUID == 0 )); then
  [[ -n ${SUDO_USER:-} ]] ||
    die "run as the desktop user; do not run this script directly as root"
  TARGET_USER=$SUDO_USER
  SUDO=()
else
  TARGET_USER=$(id -un)
  SUDO=(sudo)
fi

TARGET_HOME=$(getent passwd "$TARGET_USER" | cut -d: -f6)
TARGET_UID=$(id -u "$TARGET_USER")
TARGET_GID=$(id -g "$TARGET_USER")
[[ -n $TARGET_HOME && -d $TARGET_HOME ]] ||
  die "cannot resolve home directory for $TARGET_USER"

if (( EUID != 0 && DRY_RUN == 0 )); then
  sudo -v || die "sudo authentication failed"
fi

# install as the target user; root needs explicit ownership
USER_INSTALL=(install -D -m 0644)
if (( EUID == 0 )); then
  USER_INSTALL+=(-o "$TARGET_UID" -g "$TARGET_GID")
fi

run_system() {
  if (( DRY_RUN )); then
    printf '  [dry-run]'
    printf ' %q' "${SUDO[@]}" "$@"
    printf '\n'
    return 0
  fi
  "${SUDO[@]}" "$@"
}

copy_file_system() {
  local src=$1 dst=$2
  run_system install -D -m 0644 -o root -g root "$src" "$dst"
}

copy_user_file() {
  local src=$1 rel=$2 dst=$TARGET_HOME/$rel
  [[ -f $src ]] || die "missing source file: $src"
  if (( DRY_RUN )); then
    printf '  [dry-run] install %s -> %s\n' "$src" "$dst"
    return 0
  fi
  "${USER_INSTALL[@]}" "$src" "$dst"
}

reload_session() {
  (( RELOAD )) || return 0
  (( DRY_RUN )) && return 0

  if command -v swaymsg >/dev/null 2>&1 && [[ -n ${SWAYSOCK:-} ]]; then
    swaymsg reload >/dev/null 2>&1 || true
  fi
  pkill -USR2 -x waybar 2>/dev/null || true
  if command -v swaync-client >/dev/null 2>&1; then
    swaync-client -rs >/dev/null 2>&1 || true
  fi
}

restore_backup() {
  local backup=$1
  [[ -d $backup ]] || die "backup directory not found: $backup"

  if [[ -f $backup/system-files.tar ]]; then
    log "restoring system files from $backup/system-files.tar"
    run_system tar -C / -xpf "$backup/system-files.tar"
  fi
  if [[ -f $backup/user-files.tar ]]; then
    log "restoring user files from $backup/user-files.tar"
    if (( DRY_RUN )); then
      printf '  [dry-run] tar -C %q -xpf %q\n' "$TARGET_HOME" "$backup/user-files.tar"
    else
      tar -C "$TARGET_HOME" -xpf "$backup/user-files.tar"
    fi
  fi

  reload_session
  log "restore complete"
}

user_paths=(
  .config/gtk-3.0/settings.ini
  .config/gtk-4.0/settings.ini
  .config/gtk-4.0/gtk.css
  .config/sway/background.conf
  .config/sway/theme-colors.conf
  .config/fuzzel/colors.ini
  .config/swaync/theme.css
  .config/swaync/style.css
  .config/swaync/motion.css
  .config/waybar/config.template
  .config/waybar/app-pins.conf
  .config/waybar/style.css
  .config/waybar/theme.css
  .config/waybar/colors.css
  .gtkrc-2.0
)

# Also archive the old GTK4 names that the test removes.
backup_user_paths=(
  "${user_paths[@]}"
  .config/gtk-4.0/gtk-dark.css
  .config/gtk-4.0/assets
  .config/alacritty/alacritty.toml
  .config/alacritty/kayra-colors.toml
)

system_paths=()

if (( GREETER )); then
  system_paths+=(etc/greetd/regreet.toml etc/greetd/regreet.css)
fi

if [[ -n $RESTORE_DIR ]]; then
  restore_backup "$RESTORE_DIR"
  exit 0
fi

STAMP=$(date +%Y%m%d-%H%M%S)
BACKUP_DIR=$TARGET_HOME/.cache/kayra/appearance-test-$STAMP

if (( DRY_RUN )); then
  log "dry-run: no files will be changed"
else
  install -d -m 0700 "$BACKUP_DIR" || die "cannot create backup directory"
  if (( EUID == 0 )); then
    chown "$TARGET_UID:$TARGET_GID" "$BACKUP_DIR"
  fi
  log "backup directory: $BACKUP_DIR"

  if ((${#system_paths[@]} > 0)); then
    "${SUDO[@]}" tar -C / -cpf "$BACKUP_DIR/system-files.tar" \
      --ignore-failed-read "${system_paths[@]}" 2>/dev/null || true
  fi
  tar -C "$TARGET_HOME" -cpf "$BACKUP_DIR/user-files.tar" \
    --ignore-failed-read "${backup_user_paths[@]}" 2>/dev/null || true

  if (( EUID == 0 )); then
    chown "$TARGET_UID:$TARGET_GID" "$BACKUP_DIR"/*.tar 2>/dev/null || true
  fi
fi

# Themes, wallpapers, logos and icons are installed from the Kayra xbps
# packages; this helper only applies the user and greeter configuration.
if (( GREETER )); then
  log "installing ReGreet configuration (applies at the next login)"
  copy_file_system "$SRC/etc/greetd/regreet.toml" /etc/greetd/regreet.toml
  copy_file_system "$SRC/etc/greetd/regreet.css" /etc/greetd/regreet.css
fi

log "installing user appearance configuration"
# The new gtk.css is a regular file. Remove old symlinks first so install does
# not follow them into a system theme directory.
for f in gtk.css gtk-dark.css assets; do
  p=$TARGET_HOME/.config/gtk-4.0/$f
  if [[ -L $p ]]; then
    if (( DRY_RUN )); then
      printf '  [dry-run] rm -f %s\n' "$p"
    else
      rm -f "$p"
    fi
  fi
done

for rel in "${user_paths[@]}"; do
  copy_user_file "$SRC/etc/skel/$rel" "$rel"
done

if [[ -x /usr/bin/kayra-waybar-config-builder.sh ]]; then
  if (( DRY_RUN )); then
    printf '  [dry-run] /usr/bin/kayra-waybar-config-builder.sh\n'
  else
    /usr/bin/kayra-waybar-config-builder.sh ||
      log "warning: Waybar config builder failed; using the old config.jsonc"
  fi
else
  log "warning: kayra-waybar-config-builder.sh not installed; config.jsonc was not rebuilt"
fi

reload_session

if (( DRY_RUN )); then
  log "dry-run complete"
else
  log "done; backup: $BACKUP_DIR"
  log "restore with: $0 --restore $BACKUP_DIR"
fi
