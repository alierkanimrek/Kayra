# Changelog

All notable changes to Kayra OS are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/)
and the project uses [Semantic Versioning](https://semver.org/spec/v2.0.0.html).
The version in `VERSION` is the source of truth; release tags are `vX.Y.Z` and
must match it. `kayra-os/rootfs/etc/os-release` is stamped from `VERSION` at
ISO build time.

## [Unreleased]

### Pending

- Package the rootfs overlay as `kayra-base` and `kayra-desktop` and publish a
  signed xbps repository (see `docs/dagitim-analizi.md`).
- Installer integration for the Kayra package set.
- `kayra-doctor` post-update health checks.
- Shared runit service skeleton in `sv-lib.sh`.

## [0.1.0] - 2026-12-13

### Added

- Initial repository versioning, `VERSION` and this changelog.
- CI shell syntax checks, ShellCheck reporting and bats tests for
  `settings-conf.sh`, `i18n.sh` and `sv-lib.sh`.
- CI translation key check for the language catalog.
- Tag-triggered ISO releases with SHA256 checksums and detached GPG
  signatures.
- Central repository coordinate file `packaging/kayra-repo.conf`.
- First-boot service activation from `enabled_services`, with failure
  tracking before the first-boot marker is written.
- Conditional Realtek rtw88 power-save workaround.
- `kayra-admin` scoped, password-authenticated storage formatting policy.
- Contributor guide and architecture document.

### Changed

- `os-release` now carries `ID_LIKE`, `VERSION_ID` and `BUILD_ID`.
- Website and package source URLs point at the project repository until the
  `kayraos.org` domain is live.

### Removed

- Unconditional `rtw88` modprobe configuration.
- Stale `legacy/` directory and local AI session history files.
