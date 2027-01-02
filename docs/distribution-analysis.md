# Kayra OS — ISO Distribution and Update Analysis

> This document was prepared to hand off context to another AI
> model/contributor.

## Project context

- Based on Void Linux (glibc, x86_64) with a Sway + Waybar + Fuzzel
  desktop and runit init.
- Source tree: `kayra-os/rootfs/` (overlay), `kayra-os/packages.txt` (ISO
  package list), `packaging/xbps/` (theme/font/artwork xbps-src templates),
  `utils/` (developer tools: `kayra-deploy`, `kayra-xbps-build.sh`),
  `.github/workflows/build-iso.yml` (ISO with void-mklive).
- ~127 user scripts (`/usr/local/bin/kayra-*`), 39 libraries
  (`/usr/local/lib/kayra/`), 15 runit services (`/etc/sv/kayra-*`,
  `/usr/local/libexec/kayra-*`).
- First-boot setup: `etc/runit/core-services/07-first-run-actions.sh`.
- Developer rules: `.opencode/agents/kayra_dev.md`.

---

## 1. No mechanism to update installed systems (main need)

**Status**
- The ISO installs `kayra-base`, `kayra-repo`, `kayra-desktop` and the
  theme/artwork/font packages from the `kayra-packages` release, so the
  installed system has the Kayra package database entries and repository
  configuration.
- `xbps-install -Su` updates the packaged Kayra files from the signed
  repository.
- `utils/kayra-deploy` remains a developer tool (requires a repo clone
  and sudo, not installed on the system).

**Root cause**
- The development flow was built around "repo -> copy to live system";
  packaging now covers the ISO and installed systems.

**Solution proposals — comparison**

| Criterion | A) Signed Kayra xbps repository + packaging the rootfs | B) Git-based updater (`kayra-update`: git pull + deploy) | C) Reinstall with a new ISO / A-B images |
|---|---|---|---|
| User convenience | Very high (`xbps-install -Su`, existing update menu) | Medium (separate tool/separate flow) | Low (reinstall) |
| Void compatibility | Natural | Bypasses the package manager, file conflict risk | No A/B infrastructure in Void |
| Rollback / versioning | `xbps-install -f pkg-<old>`, `xbps-pkgdb` | Through git checkout, fragile | Good for image-based |
| Dependency management | Automatic with `depends=` | None, `packages.txt` synced manually | Fixed in the image |
| Security | Signed repodata | Git/HTTPS trust, root script | Signature needed separately |
| Effort | Medium (template, CI, signing key) | Low | Very high |

**Selected solution: A — Own signed xbps repository**

1. **Package split**
   - `kayra-base`: `/usr/local/bin`, `lib`, `libexec`, `share/kayra`,
     `etc/sv`, polkit, greetd, plymouth, grub theme, `os-release`.
   - `kayra-desktop`: meta package; `depends=` = contents of
     `packages.txt`.
   - Existing `kayra-gtk-theme`, `kayra-gtk-theme-light`, `kayra-nerd-font`
     and `kayra-artwork` are kept.
2. **Location:** Packaged files must move from `/usr/local` to `/usr`
   (`/usr/bin/kayra-*`, `/usr/lib/kayra`, `/usr/libexec/kayra-*`);
   `/usr/local` belongs to the administrator. This can be planned as a
   separate migration task.
3. **Configuration protection:** Files such as `/etc/kayra/kayra.conf`
   must be marked with `conf_files=`; user changes are not overwritten.
4. **INSTALL/REMOVE scripts:** Service activation, group creation,
   cups-pdf and pipewire settings move here; `07-first-run-actions.sh`
   becomes largely unnecessary. Scripts must be idempotent and able to
   migrate based on version differences.
5. **Publishing:** Build with `xbps-src` in CI -> `xbps-rindex -a` ->
   `xbps-rindex --sign`; serve through GitHub Pages or Releases (e.g.
   `https://repo.kayraos.org/current`).
6. **Repository definition:** The `kayra-repo` package installs
   `/etc/xbps.d/10-kayra.conf` (`repository=...`); the public key is
   embedded in the ISO so the first update does not prompt for
   confirmation.
7. **User settings:** `~/.config` changes reach only new users through
   `skel`. The `kayra-deploy migrate` logic should become a versioned
   migration script that runs at session login (`schema=N` in
   `settings.conf`).
8. **ISO:** Instead of copying the rootfs, install packages with
   `-p "kayra-desktop"`; the ISO and updates are fed from the same
   source.

---

## 2. No package repository; Kayra packages cannot be updated on an installed system

**Status:** `packaging/xbps/README.md` says "There is no package
repository"; `.xbps` files are only uploaded to the `kayra-packages`
Release.

**Root cause:** Packages were only considered for ISO generation; there
is no repository definition on installed systems, so `kayra-*` packages
cannot be updated or reinstalled.

**Solution proposals:** The signed repository from item 1. (An unsigned
HTTPS repository is an alternative but not recommended.)

---

## 3. Installation path (void-installer)

**Status:** The ISO patches `void-installer` to install only from the
local live image. The network, source and mirror selections and the
service and user group selection menus are removed. The live rootfs is
built from the Kayra packages, so the local installation copies the
package database entries and repository configuration to the target.

**Root cause:** No Kayra-specific installation path was defined.

**Solution proposals (future):**
- Once item 1 is solved, add the Kayra repository + `kayra-desktop` to a
  network installation path if remote installation is needed.
- Or write a separate installation wizard.

---

## 4. Bugs in the first-boot script (`07-first-run-actions.sh`)

**Status**
- `kayra-health-sampler`, `kayra-health-services` and
  `kayra-keyboard-services` are never enabled; however, they are listed
  in `protected_services` in `etc/default/kayra.conf` (the system
  assumes they are running).
- There are no existence checks on the `ln -s` lines for Void services.
- There is no error checking; the marker is written even if a step
  fails, leaving the system partially configured.
- All work runs in stage 1 (core-services).

**Root cause:** Lines are added manually to the script as services are
added; there is no central service list.

**Solution proposals:**
- A single service list (e.g. `enabled_services` in `kayra.conf`) and
  enabling through a loop.
- Make every step idempotent; write the marker only if all steps
  succeed.
- In the long run, move this work to package INSTALL scripts (item 1).

---

## 5. CI workflow is not production-ready (`.github/workflows/build-iso.yml`)

**Status**
- In the "Apply Kayra OS customizations" step, `chown -R root:root` runs
  without `sudo`; the runner is not root, so it likely fails.
- The output is only an artifact deleted after 90 days; there is no
  Release, version tag, SHA256 or signature.
- `void-mklive` is fetched from master and `xbps-static` from "latest";
  builds are not reproducible.
- Only `workflow_dispatch`; no lint or boot test.

**Root cause:** The workflow was written for personal use.

**Solution proposals:**
- Use `sudo chown`.
- A release job triggered by tag push: upload the ISO + `sha256sum` +
  `.sig` files to the Release.
- Pin the mklive commit and the xbps-static version.
- `shellcheck` and `bash -n` checks; QEMU boot (smoke) test.

---

## 6. Developer/hardware-specific settings in the distribution

**Status**
- `etc/modprobe.d/rtw88.conf` disables ASPM/LPS for a specific Realtek
  Wi-Fi card (applied to everyone).
- `packages.txt` installs `linux-headers`, `base-devel` and `spice-vdagent`
  for everyone; installation becomes heavier. VirtualBox guest packages are
  no longer installed by default; VM guest tools should be installed on
  demand.
- `REPO_SLUG` and `distfiles` URLs are hardcoded to a personal GitHub
  account (`alierkanimrek/Kayra`).

**Root cause:** Development machine settings are mixed with
distribution settings.

**Solution proposals:**
- Move VM tools into a separate `kayra-vm-guest` package; install only
  when a VM is detected or requested.
- Apply hardware-specific fixes through `kayra-hardware-inspector` when
  the relevant hardware is detected.
- Make addresses configurable or move them to an organization account.

---

## 7. Identity, branding and licensing

**Status**
- `etc/os-release` has `ID=kayra`; it lacks `ID_LIKE=void`,
  `VERSION_ID` and `BUILD_ID`. Some tools and bug reports cannot
  recognize the distribution.
- It must be verified that `kayraos.org` / `docs.kayraos.org` actually
  exist.
- There is no notice file for nonfree repository packages and
  third-party licenses such as Nerd Font.
- There is no README in the repository root.

**Solution proposals:**
- Generate `os-release` automatically from the package version.
- Add a `THIRD_PARTY_LICENSES` file.
- Root README: installation, updates, issue reporting.

---

## 8. Security

**Status**
- `50-kayra-storage.rules`: anyone in an active local session can format
  disks without a password; security depends entirely on the
  correctness of the helper.
- `kayra-package-services` sets up the `kayra-builder` account and
  xbps-src infrastructure on every user system.
- `live.autologin` is enabled in the live environment; normal for a live
  ISO, but it must be verified that it does not leak into installed
  systems.

**Solution proposals:**
- For formatting, use `subject.isInGroup("kayra-admin")` +
  `polkit.Result.AUTH_SELF`.
- Move the build infrastructure into an optional package.

---

## 9. Repository layout

**Status**
- The `.git` directory is ~121 MB; binary files (tar, zip) accumulate in
  git history.
- The `legacy/` directory and `.aider*` files remain in the working
  directory (even though they are in gitignore).
- There is no version tag or CHANGELOG.

**Solution proposals:**
- Use Git LFS or Release assets for binary files.
- Remove the `legacy/` directory.
- Add a `CHANGELOG` and a semver or date-based versioning scheme.

---

## 10. General review: proposals independent of distribution needs

1. **Quality assurance:** There are no automated tests/lint for the 127
   scripts. Use `shellcheck` in CI; add `bats` tests for the critical
   libraries (`settings-conf.sh`, `i18n.sh`, `sv-lib.sh`).
2. **`/usr/local` -> `/usr`:** Distribution files under package control
   belong under `/usr` (prerequisite for item 1).
3. **User configuration migration:** `skel` updates do not reach
   existing users; a versioned migration layer is one of the most
   critical gaps.
4. **Service architecture:** The 15 runit services and the
   socket/handler structure contain repeated code; expand `sv-lib.sh`
   to provide a shared service skeleton.
5. **Package list size:** `libreoffice-fonts`, `gutenprint`,
   `base-devel`, `python3-pipx`. The unused `lxqt-policykit` agent has
   been removed; `polkit-gnome` is the desktop polkit agent. Splitting
   into "base" and "extra" reduces ISO size and attack surface.
6. **Documentation:** Developer rules live only in
   `.opencode/agents/*.md`; add a `CONTRIBUTING.md` and an architecture
   document for human contributors.
7. **Observability:** There is no health check after updates (are
   services up, are versions consistent); a `kayra-doctor` tool would be
   useful.
8. **Translation:** The `lang/` structure exists; a CI check that
   detects missing keys could be added.

---

## Suggested implementation order

1. CI fixes (item 5) and first-boot script bugs (item 4): quick fixes
   that directly block the distribution.
2. Separating developer-specific settings (item 6), polkit hardening
   (item 8).
3. Signed xbps repository and `kayra-repo` package (items 1–2).
4. `kayra-base` / `kayra-desktop` packages, `/usr` migration, INSTALL
   scripts, user migration layer (items 1, 10.2–10.3).
5. Clarifying the installation path (item 3), README/license/versioning
   (items 7, 9).
