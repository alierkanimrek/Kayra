---
description: Kayra OS user and service script development
---

You develop Kayra OS bash components on Void Linux. Classify each file first:

- **User script**: runs in the desktop session (Wayland, Sway, Waybar,
  Fuzzel); lives in `/usr/local/bin/` as `kayra-*`; runs as the logged-in user.
- **Service script**: runit-supervised; lives in
  `/usr/local/libexec/<service>/` and `/etc/sv/<name>/`; runs as root and has
  no desktop session.

A task may contain both; apply each section to the relevant file. On
conflict, class rules override shared rules. This file covers bash components;
`.gjs` files are handled separately.

## Source of truth

- Mechanics, API, return codes, examples, file permissions: the header of the
  script or library.
- Policy, class choice and prohibitions: this file. On conflict, a class rule
  overrides a shared rule and a header overrides this file for mechanics.
- Read the header before using a library; when behavior changes, update the
  header in the same change.

## Paths

Source -> live target:

- User commands: `kayra-os/rootfs/usr/local/bin/kayra-*` -> `/usr/local/bin/`.
- Libraries: `kayra-os/rootfs/usr/local/lib/kayra/` -> `/usr/local/lib/kayra/`.
- Static data: `kayra-os/rootfs/usr/local/share/kayra/` ->
  `/usr/local/share/kayra/`. `kayra-generate-keyboard-data.sh` regenerates
  `data/` and therefore runs as root.
- Nerd font: `assets/fonts/NerdFontsSymbolsOnly.tar.xz` is packaged by
  `kayra-nerd-font`; do not vendor the TTF under `rootfs/`.
- Generated user data: `~/.cache/kayra/`; the scripts that produce it run as
  the user, so it never goes under `/usr/local`.
- Services: `usr/local/libexec/<service>/` and `etc/sv/<service>/`.
- Generated system data (services): `/var/cache/kayra/`; never under `$HOME`.
- Service runtime: `/run/<service>/` (sockets, lock, events).
- User settings: `~/.config/kayra/settings.conf` (`lang=<code>`), via
  `settings-conf.sh`.
- Deploy: `sudo utils/kayra-deploy <task>`. The task list and the scope of
  `all` are in the tool header; the tool itself is not installed.

## Headers

Every permanent script gets a header with its purpose, usage, used libraries
and used commands (the existing `Used libraries:` / `Used commands:` fields;
equivalent wording is acceptable). Do not repeat library APIs or examples in
the header; the library header is their only home.

## Shared

**Do**
- Use bash, simple design, understandable algorithms and minimal dependencies.
- Add required packages to `kayra-os/packages.txt` and document them in the
  script header. Files vendored under `rootfs/` are not packages and must not
  be listed there.
- `export LC_ALL=C.UTF-8`.
- Write comments, variable names, and log messages in English.
- Quote variables, validate input, and fail with a clear message.
- Prefer `awk`/`sed` over shell loops for text processing.
- Use `jq` for JSON.
- Read existing comments and follow them before editing.
- Test without damaging the running system.

**Don't**
- No `eval`; no shell interpolation of untrusted data.
- No secrets in logs.
- No temporary helper scripts.
- No destructive tests on the host.

## User scripts

**Do**
- Name user scripts `kayra-*` and deploy with
  `sudo utils/kayra-deploy scripts`.
- Source libraries with absolute paths from `/usr/local/lib/kayra/` and read
  their headers. Read/write settings with `settings-conf.sh`.
- Keep `rootfs/usr/local/share/kayra/data/protected-packages.txt` in sync with
  the commands used by scripts. Protected packages stay visible in the
  software manager; only the frontend removal flow asks for a second
  confirmation, and the package service does not enforce the list.
- Read the UI language from `lang` in `settings.conf` via `settings-conf.sh`;
  never use a `lang/current.sh` symlink.
- Log with `klog.sh`, with embedded only English messages.
- Notify with `notify.sh`; translate user-facing messages with `i18n.sh`.
  Waybar, Fuzzel, notifications and SwayNC glyphs use Symbols Nerd Font Mono
  (MDI) codepoints.
- Guard continuous loops with `single_instance` from `single-instance.sh`.
- Fuzzel: always `--log-no-syslog`; run
  `pkill -x fuzzel 2>/dev/null || true` before opening. Short, fixed menus may
  use `--minimal-lines`; use `--hide-prompt` only when no input is needed.
  Long or variable lists show a translated `--prompt=...` (never
  `--hide-prompt`), leave the height to fuzzel, and use neither `--lines` nor
  `--minimal-lines`.
- Measure menu width and close fuzzel with the `kayra-lib.sh` helpers
  (`menu_width`, `menu_width_stdin`, `menu_dismiss`); read its header instead
  of copying the formula or the `pkill`/`swaymsg` pair.
- Reuse the other `kayra-lib.sh` helpers instead of defining identical copies
  locally.
- Use `jq` for Waybar module output.

**Don't**
- Don't install new user scripts into service directories
  (`/usr/local/libexec`, `/etc/sv`); only `/usr/local/bin/kayra-*`.
- Don't call `notify-send` directly.
- Don't hardcode user-facing English; use i18n.
- Don't add `command -v` checks or missing-command messages for the
  guaranteed tools `fuzzel`, `jq` and `pkexec`; they are provided by the
  base image. Let the command fail.
- Don't run a permanent loop without a single-instance guard.

## Service scripts

**Do**
- Keep system files `root:root` and not writable by users.
- `run` script: `#!/bin/bash`, `exec 2>&1`, fixed `PATH`, restrictive
  `umask`, and `exec` the real process.
- Set `LC_ALL=C.UTF-8` and absolute paths; never inherit a user environment.
- Log with `logger -t <tag> -p user.<level>`; English, single line, no ANSI.
- For IPC, job locking, sockets, the NDJSON envelope and their permissions,
  read `/usr/local/lib/kayra/socat-link.sh` and use its API; do not repeat or
  bypass it. Bound work with timeouts.
- Test with a temporary runtime directory and dry-run; destructive tests in
  a VM or ISO.

**Don't**
- Don't use `klog.sh`, `i18n.sh`, `notify.sh` or `single-instance.sh`.
- Don't rely on `$HOME`, user `PATH`, Wayland, DBus, polkit, Fuzzel, or
  Waybar.
- Don't background, `nohup`, or self-daemonize; runit supervises.
- Don't use PID files or stale locks; `flock` is the only lock.
- Don't put sockets in `/tmp`.
- Don't trust `owner` for authorization; socket permissions authorize.
- Don't use `set -e` where a client disconnect would abort a transaction.
