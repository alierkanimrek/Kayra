# Contributing Guide

Thank you for contributing to Kayra OS. This document is a short
starting point for human contributors; the detailed coding rules are in
`.opencode/agents/kayra_dev.md`. For the architecture, see
`docs/architecture.md`; for the distribution/update plan, see
`docs/distribution-analysis.md`.

## Component types

Classify every file first:

- **User script:** runs in the desktop session (Sway, Waybar, Fuzzel),
  lives under `/usr/bin/kayra-*`, and runs as the logged-in user.
- **Service script:** supervised by runit, lives under
  `/etc/sv/<service>/` and `/usr/libexec/<service>/`, runs as root, and
  has no desktop session.

Rules differ by class; when a change touches both types, apply each
section to the relevant file.

## Development cycle

1. Edit the source under `kayra-os/rootfs/`.
2. Copy it to the live system with the required task:

   ```sh
   sudo utils/kayra-deploy scripts
   sudo utils/kayra-deploy services
   ```

   The task list and the scope of `all` are documented in the header of
   `utils/kayra-deploy`.

3. Test the change. Do not damage the running system; run destructive
   tests in a VM or on an ISO.

## Quality checks

Before submitting a change:

```sh
# Syntax
find kayra-os/rootfs -type f -exec grep -lE '^#!.*(bash|/sh)' {} + |
  xargs -r -n1 bash -n

# ShellCheck (do not introduce new errors)
shellcheck -S error <changed files>

# Library tests
bats tests

# Translation catalogs
utils/kayra-check-translations.sh

# Old /usr/local paths
utils/kayra-check-paths.sh

# conf_files policy
utils/kayra-check-conf-files.sh
```

Large source archives are tracked with Git LFS (`.tar.*` and `.zip`
files under `assets/`). Run `git lfs install` before cloning; do not
modify those files in a clone that does not use LFS.

CI runs these checks. ShellCheck currently reports only; it will become
blocking as the existing errors are cleaned up.

## Coding rules (summary)

- Use bash; prefer simple design, understandable algorithms and few
  dependencies.
- `export LC_ALL=C.UTF-8`; comments, variable names and log messages
  must be in English.
- Quote variables, validate input, and fail with a clear message.
- No `eval`; do not interpolate untrusted data into the shell.
- Prefer `awk`/`sed` for text processing and `jq` for JSON.
- Add new dependencies to `kayra-os/packages.txt` and document them in
  the script header.

For user scripts:

- Source libraries with absolute paths from `/usr/lib/kayra/`; read
  their headers before use.
- Use `klog.sh` for logging, `notify.sh` for notifications and `i18n.sh`
  for translations. Do not call `notify-send` directly.
- Guard continuous loops with `single_instance`.
- Use `--log-no-syslog` in Fuzzel menus and run `pkill -x fuzzel` before
  opening them; use the `kayra-lib.sh` helpers for width and dismissal.
- Do not hardcode user-facing text; add keys to the `lang/` files.

For service scripts:

- Keep files `root:root` and not writable by users.
- In new services, set up the `run`/`handler` skeleton through
  `sv-lib.sh` (`sv_service_init`, `sv_service_job_socket`,
  `sv_handler_begin`, ...).
- `run`: `#!/bin/bash`, `exec 2>&1`, fixed `PATH`, restrictive `umask`,
  and `exec` the real process.
- Log with `logger -t <tag> -p user.<level>`; single line, no ANSI.
- Use the `socat-link.sh` API for IPC, locking and the NDJSON envelope.
- Do not use PID files or stale locks; `flock` is the only lock.
- Do not put sockets under `/tmp`.

## Keep data files in sync

- ISO package list: `kayra-os/packages.txt`.
- Software manager protection list:
  `kayra-os/rootfs/usr/share/kayra/data/protected-packages.txt`.
  Packages that provide commands used by scripts belong here.
- Translation keys: `kayra-os/rootfs/usr/share/kayra/lang/*.sh`
  (key names must be identical in all languages).
- Service activation list: `enabled_services` in
  `etc/default/kayra.conf`.

## Documentation

- Script and library headers are the single source of truth for their
  APIs; when behavior changes, update the header in the same change.
- The version is in the `VERSION` file; release tags use the form
  `vX.Y.Z` and must match `VERSION`. Record changes in `CHANGELOG.md`.
- Architecture changes must update `docs/architecture.md`; distribution
  and update decisions must update `docs/distribution-analysis.md`.

## Version and release

- The version number is in the `VERSION` file; `CHANGELOG.md` uses the
  "Keep a Changelog" format.
- The release tag must use the form `vX.Y.Z` and match `VERSION`
  exactly; CI checks this.
- Every release version must have an entry in `docs/codenames.json` with
  matching `codename` and `pretty_codename`; CI uses them for `os-release`,
  installer/boot branding, the ISO filename and the release title.
- Release flow:

  ```sh
  # After updating VERSION and CHANGELOG.md
  git tag -a "v$(cat VERSION)" -m "Kayra OS $(cat VERSION)"
  git push origin "v$(cat VERSION)"
  ```

  A tag push builds the ISO, generates the SHA256 file and the detached
  GPG signature (using the `KAYRA_GPG_PRIVATE_KEY` /
  `KAYRA_GPG_PASSPHRASE` secrets), and uploads them to the GitHub
  Release.

## Issue reporting

https://github.com/alierkanimrek/Kayra/issues
