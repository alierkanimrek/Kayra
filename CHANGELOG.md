# Changelog

All notable changes to Kayra OS are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/)
and the project uses [Semantic Versioning](https://semver.org/spec/v2.0.0.html).
The version in `VERSION` is the source of truth; release tags are `vX.Y.Z` and
must match it. `kayra-os/rootfs/etc/os-release` is stamped from `VERSION` at
ISO build time.

## [0.2.1] - 2027-01-01

### Added

- `kayra-base` xbps package with `INSTALL`/`REMOVE` handling for the Kayra
  runtime, services and desktop defaults.
- `kayra-desktop` meta package generated from `kayra-os/packages.txt`, with
  a build-time dependency check.
- `kayra-repo` package with the signed repository URL and xbps public key, and
  a GitHub Pages publishing workflow for `repo.kayraos.org`.
- ISO workflow now builds from the signed package set (`kayra-desktop`) and
  patches `void-installer` to install `kayra-desktop` and keep the Kayra
  repository configuration.
- `kayra-migrate-user-config.sh`, a versioned per-user settings migration
  (`schema=N`) run by `kayra-session`, with bats coverage.
- `first-boot-lib.sh`, shared by the first-boot core service and the
  `kayra-base` package `INSTALL` for service activation, pipewire, cups-pdf,
  regreet permissions, PDF printer seeding and machine-id generation.
- `kayra-welcome.gjs`, a first-login welcome guide covering the desktop,
  Waybar, shortcuts, tools and system overview, with an application menu
  entry and a Waybar application-pins menu entry.

### Fixed

- ReGreet no longer lists the `sway` package's session entry, preventing a
  blank desktop when Sway is picked instead of Kayra on first login.
- `kayra-base` now depends on `runit-void` and skips service link
  activation until `/etc/runit/runsvdir/current` exists, so package
  configuration during ISO builds no longer aborts before `runit-void`
  creates the runit directories.
- The package-based ISO build now installs `kayra-base`, `kayra-repo`,
  `kayra-desktop` and the desktop asset packages from the
  `kayra-packages` release, so installed systems retain the Kayra package
  database entries and repository configuration.
- `kayra-base` packages `/usr/lib/modprobe.d/nobluetooth.conf` (moved from
  `/etc/modprobe.d` for Void package policy).
- Fresh installations generate a unique `/etc/machine-id` and
  `/var/lib/dbus/machine-id` on first boot, replacing any ID copied from the
  live image.
- `kayra-health-sampler` now includes thermal-zone CPU temperatures even when
  a hwmon CPU sensor is present, including `B0D4`, with bats coverage.

### Changed

- Release codenames from `docs/codenames.json` are used in `os-release`
  (`PRETTY_NAME`, `VERSION`, `VERSION_CODENAME`), installer and boot
  branding, ISO filenames and GitHub release titles.
- ISO build no longer ignores `linux-firmware-{amd,intel,nvidia,network}`;
  the firmware packages are installed as `linux-base` dependencies on live
  and installed systems.
- Hardware-only packages are no longer listed in `protected-packages.txt` and
  can be removed when the hardware is absent: the `linux-firmware-*` packages,
  `bluez`, `libspa-bluetooth`, `iw`, `gvfs-mtp`, `gvfs-afc` and
  `gvfs-gphoto2`.
- `protected-packages.txt` no longer lists hardware-dependent, desktop-asset
  and non-script packages for the second removal confirmation; they stay in
  `packages.txt` and the ISO. `kayra-base` no longer depends on
  `linux-headers` and `base-devel`; both stay in `packages.txt` for `xbps-src`.
- ISO build fixes root ownership of `/usr` and `/usr/bin` after preparing
  `installer-include`, and the ISO smoke test checks the rootfs ownership.
- `void-installer` keeps `/etc/issue` from the overlay and removes the live
  `/etc/default/live.conf` from the installed system.
- Module names are normalized between LKDDb (`-`) and kernel/sysfs (`_`) in
  the device inventory, hardware inspector and device service.
- `kayra-session` disables core dumps for the desktop session.
- Waybar/SwayNC reloads at login only happen when generated files change;
  shutdown and reload log noise from the Waybar modules is suppressed.
- Removed unused `lxqt-policykit`; added `rtkit` and `colord` to the ISO
  package list.
- Added `wireless-regdb` and the `hunspell`, `hunspell-en`, `hunspell-tr`
  dictionaries to the ISO package list.
- New installations set `HARDWARECLOCK="localtime"` in `/etc/rc.conf` to match
  a Windows dual-boot default.
- ISO live boot disables Plymouth (`plymouth.enable=0`); installed systems
  default to `GRUB_CMDLINE_LINUX_DEFAULT="loglevel=4 quiet plymouth.enable=0"`
  (no `splash`) with `GRUB_DISTRIBUTOR="Kayra"` and
  `GRUB_GFXMODE=1920x1080x32`, while keeping the Plymouth theme installed for
  users who enable it.
- The welcome guide shortcuts page shows the notification panel shortcut and
  uses nested cards for the Sway shortcut overview.
- `kayra-change-theme.sh` now generates explicit solid SwayNC colors and a
  Waybar color palette (`waybar/colors.css`), with an accent color and no
  translucent hover/notification effects. Fuzzel match colors follow the same
  accent.
- The system health Waybar modules are enabled by default
  (`show_health_info=true`), while each module remains opt-in. The settings
  schema is bumped to 2 and existing `show_health_info=false` defaults are
  migrated to true.
- Keybinding changes are applied immediately after add/edit/delete, with the
  previous Sway include and state restored if the Sway reload fails.
  `kayra-deploy` and the config migration preserve `sway/keybindings.conf` and
  `sway/input-keyboard.conf`.
- SwayNC notification fade and translucent effects were removed; motion
  styles use solid-color transitions only.
- Updated the `kayra-artwork` package to the 20270101 artwork set.
- The system menu update entry now runs the update check and confirmation
  flow directly.
- ISO builds use 1 MiB squashfs blocks, keeping the image below the GitHub
  release asset size limit.
- ISO build stages the Kayra artwork, GTK themes and Symbols Nerd Font from
  `assets/` into the overlay, fixing the missing Sway wallpaper and Waybar
  icon glyphs on installed systems.
- `kayra-session` permits the wlroots software renderer fallback for systems
  without a usable hardware EGL/Vulkan device.
- `void-installer` no longer shows the network, source and mirror selections
  or the user group checklist; the first-boot group setup grants the required
  groups.
- `kayra-base` now protects user-edited configuration files: `conf_files` for
  package-owned defaults and hash/line state under
  `/var/lib/kayra/config-state` for files owned by other packages. New
  templates are staged as `*.kayra-new` instead of overwriting user changes.
- Removed `libreoffice-fonts` from `kayra-os/packages.txt`; it pulled the
  large `noto-fonts-*` set and other office fonts into the desktop image.
- Kayra files moved from `/usr/local` to `/usr`. Existing installations
  use `kayra-migrate-usr-local` to rewrite user/system paths and remove
  the old tree without compatibility symlinks.

### Pending

- CI build of the packages from source (the current workflow signs packages
  uploaded to the `kayra-packages` release).

## [0.1.0] - 2026-12-13

### Added

- Initial repository versioning, `VERSION` and this changelog.
- CI shell syntax checks, ShellCheck reporting and bats tests for
  `settings-conf.sh`, `i18n.sh` and `sv-lib.sh`.
- CI translation key check for the language catalog.
- `kayra-doctor` post-update health checks and shared runit service skeleton
  in `sv-lib.sh`.
- Tag-triggered ISO releases with SHA256 checksums and detached GPG
  signatures.
- Central repository coordinate file `packaging/kayra-repo.conf`.
- First-boot service activation from `enabled_services`, with failure
  tracking before the first-boot marker is written.
- Conditional Realtek rtw88 power-save workaround.
- `kayra-admin` scoped, password-authenticated storage formatting policy.
- Contributor guide and architecture document.

### Changed

- `os-release` now carries `ID_LIKE`, `VERSION_ID`, `VERSION_CODENAME`
  and `BUILD_ID`.
- Website and package source URLs point at the project repository until the
  `kayraos.org` domain is live.

### Removed

- Unconditional `rtw88` modprobe configuration.
- Stale `legacy/` directory and local AI session history files.
