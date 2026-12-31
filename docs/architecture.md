# Kayra OS Architecture

This document summarizes the runtime layers of Kayra OS and their
counterparts in the source tree. For update/distribution issues and the
solution plan, see `docs/distribution-analysis.md`.

## Overview

```text
UEFI/BIOS -> GRUB -> Linux + dracut -> runit
                                        |
                                        +-- stage 1 (core-services)
                                        |     `- 07-first-run-actions.sh
                                        |
                                        +-- stage 2 (services)
                                              |- dbus, NetworkManager, polkitd, ...
                                              |- kayra-*-services (job sockets)
                                              `- greetd (ReGreet)
                                                    `- Sway
                                                         |- Waybar
                                                         |- Fuzzel
                                                         `- kayra-* user scripts
```

- Base: Void Linux (glibc, x86_64), runit init.
- Desktop: Sway + Waybar + Fuzzel + SwayNotificationCenter.
- Session: `greetd`/ReGreet starts Sway with the `_greeter` user; the
  user session is opened through
  `usr/share/wayland-sessions/kayra.desktop` with `kayra-session`.
  ReGreet scans `XDG_DATA_DIRS` in order and skips duplicate session paths;
  `/usr/share/kayra/wayland-sessions/sway.desktop` hides the `sway`
  package's session entry so Kayra is the only selectable session on first
  login.
  `kayra-session` migrates user settings versioned through
  `kayra-migrate-user-config.sh` (`schema=N`).

## Source tree

| Path | Purpose |
|---|---|
| `kayra-os/rootfs/` | Overlay added to the ISO (scripts, libraries, services, configuration, theme) |
| `kayra-os/packages.txt` | ISO package list (repositories, base system, desktop, applications) |
| `packaging/xbps/` | Kayra xbps-src templates (theme, font, artwork) |
| `utils/kayra-deploy` | Developer tool: copies the overlay to the live system |
| `utils/kayra-xbps-build.sh` | Builds Kayra packages with `kayra-builder` |
| `.github/workflows/build-iso.yml` | ISO build with void-mklive |
| `tests/` | bats tests for critical libraries |
| `docs/` | Architecture and distribution documents |

## Layers

### 1. User scripts

Live under `kayra-os/rootfs/usr/bin/kayra-*` and run as the logged-in
user. Menus, Waybar modules, notifications and settings live here.
Rules:

- Source libraries from `/usr/lib/kayra/`.
- Logging uses `klog.sh`, notifications use `notify.sh`, translations
  use `i18n.sh`.
- Waybar/Fuzzel/SwayNC icons are Symbols Nerd Font Mono (MDI)
  codepoints.
- Continuous loops are guarded with `single-instance.sh`.

### 2. Libraries

The 39 libraries under `kayra-os/rootfs/usr/lib/kayra/` provide shared
APIs. The main ones:

| Library | Responsibility |
|---|---|
| `settings-conf.sh` | User settings and system default/override files |
| `i18n.sh` | Selects the language file and fills `{KEY}` placeholders |
| `klog.sh` / `notify.sh` | Logging and desktop notifications |
| `kayra-lib.sh` | Shared UI helpers such as menu width and dismissal |
| `single-instance.sh` | Single-instance lock for continuous loops |
| `socat-link.sh` | Service IPC framework: socket, `flock`, NDJSON envelope |
| `sv-lib.sh` | runit service state + shared run/handler skeleton |
| `*-client.sh` | Job socket client for the corresponding service |
| `device-inventory.sh`, `lkddb.sh` | Hardware inventory and driver information |

Library headers are the single source of truth for APIs and return
codes.

### 3. Services

They consist of two parts:

- `kayra-os/rootfs/etc/sv/<service>/run` (+ `log/run`): runit supervision
  script.
- `kayra-os/rootfs/usr/libexec/<service>/`: the handler that does the
  actual work and its helpers.

Current Kayra services: system, system-logs, group, power, power-monitor,
device, locale, time, trim, package, keyboard, health-sampler and health.
Services run as root; they do not rely on the desktop environment,
`$HOME`, DBus or polkit.

IPC pattern:

```text
user script -> *-client.sh -> /run/<service>/<name>.sock
                                    |
                                    +-- socat-link.sh (flock + NDJSON)
                                          `- handler.sh -> job -> res/evt
```

- Sockets and locks live under `/run/<service>/`; `/tmp` is not used.
- Authorization is enforced through socket permissions
  (`root:kayra-admin`, 0660); the `owner` field is not proof of
  authorization.
- Each connection is serialized as a job with `flock`; there are no PID
  files.

### 4. Configuration and data

| Path | Contents |
|---|---|
| `/etc/default/kayra.conf` | System defaults shipped by the package (changed on updates) |
| `/etc/kayra/kayra.conf` | Administrator overrides (preserved on updates) |
| `~/.config/kayra/settings.conf` | User settings (`lang`, `locale`, ...) |
| `~/.cache/kayra/` | User-generated data (inventory, LKDDb, NVIDIA list) |
| `/var/cache/kayra/` | System data generated by services |
| `/run/<service>/` | Socket, lock, event stream and state files |
| `/var/lib/kayra-firstboot-done` | First-boot completion marker |

On first boot, `etc/runit/core-services/07-first-run-actions.sh` runs:
it enables the services from `enabled_services`, applies the
pipewire/cups-pdf configuration, and runs group and hardware fixes. The
marker file is not written until all steps succeed; failed steps are
retried on the next boot.

## Packaging and ISO

- The ISO is built with `void-mklive` from the `kayra-packages` release:
  `kayra-base`, `kayra-repo`, `kayra-desktop`, the theme/artwork/font
  packages and the Void packages from `kayra-os/packages.txt` are
  installed into the live rootfs. Local installations copy this rootfs,
  so installed systems keep the Kayra package database entries and the
  configured Kayra repository.
- `void-installer` is patched for Kayra: only local installation is
  offered (no network/source/mirror selection), the service and user
  group selection menus are disabled, and the login defaults are preset.
- The live ISO boots with `plymouth.enable=0`; installed systems default to
  `loglevel=4 quiet plymouth.enable=0` (no `splash`) and keep the Kayra
  Plymouth theme installed for users who enable it. `kayra-base` `INSTALL`
  edits `/etc/default/grub` in the live rootfs; `void-installer` copies it to
  the target and runs `grub-mkconfig`.
- `kayra-base` packages the Kayra tree for repository installations.
  Details and ordering are in `docs/distribution-analysis.md`.

## Extension points

- Health check: `kayra-doctor` (read-only; identity, services, builder,
  system files and permissions).
- New user command: `usr/bin/kayra-<name>` + `kayra-deploy scripts`.
- New library: `usr/lib/kayra/<name>.sh` (header + bats test).
- New service: `etc/sv/<name>/run`, `usr/libexec/<name>/handler.sh`,
  `socat-link.sh` usage and an `enabled_services` entry in
  `etc/default/kayra.conf`.
- New package: `packaging/xbps/<name>/template`, `packages.txt` and, if
  needed, `protected-packages.txt`.
- Hardware-specific fix: an idempotent root helper that detects the
  relevant hardware; called on first boot with `run_helper` (for example
  `kayra-rtw88-fixup.sh`).
