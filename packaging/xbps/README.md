# Kayra xbps packages

Void Linux xbps-src templates for Kayra OS packages. The build tree lives in
`/var/spool/void-packages`; packages are built as the unprivileged
`kayra-builder` user with the shared masterdir and hostdir of the package
service.

There is no package repository. Built `.xbps` files are uploaded to the
`kayra-packages` GitHub Release and the ISO workflow downloads them into a
temporary local repository. Repodata signing and repository keys are
therefore not needed.

## Layout

```
packaging/xbps/<pkgname>/template
```

The template directories are copied into `/var/spool/void-packages/srcpkgs/`
by `utils/kayra-xbps-build.sh`; do not edit the copies in the build tree.

## Build

Repository coordinates live in `packaging/kayra-repo.conf` (owner/repository,
branch, browser URL and raw URL). `kayra-xbps-build.sh` sources that file and
renders each template's `homepage` and `distfiles` lines when it copies the
template into the build tree, so a repository move only changes the
configuration file. Environment variables such as `KAYRA_REPO_SLUG` or
`REPO_SLUG` override the file for one run.

```sh
sudo utils/kayra-xbps-build.sh
```

The script reads the version from each template, seeds the source archive into
`/var/lib/kayra/xbps/hostdir/sources/<pkgname>-<version>/`, and builds the
packages with the package service masterdir. Output:

```
/var/lib/kayra/xbps/hostdir/binpkgs/kayra/<pkgname>-<version>_1.x86_64.xbps
```

## Publish

```sh
sudo utils/kayra-xbps-build.sh --upload
```

The upload runs `gh` as the invoking user and expects an authenticated GitHub
CLI. Install `github-cli` and run `gh auth login` once before uploading. The
`kayra-packages` release is created when it does not exist. The ISO workflow
requires this release to exist before it runs.

## Update a package

1. Replace the source archive under `assets/` (keep the same file name).
2. Update `version` and `checksum` in the template.
3. Run the build script.

The artwork package uses `assets/kayra-artwork.tar.gz`. The loose source
directories are not kept in the repository; extract the archive, edit the
files and rebuild it:

```sh
tmp=$(mktemp -d)
tar -xzf assets/kayra-artwork.tar.gz -C "$tmp"
# edit the files under "$tmp/kayra-artwork/"
tar --sort=name --mtime='2026-12-01 00:00:00 UTC' \
    --owner=0 --group=0 --numeric-owner \
    -czf assets/kayra-artwork.tar.gz -C "$tmp" kayra-artwork
rm -rf "$tmp"
sha256sum assets/kayra-artwork.tar.gz
```

Then update the `checksum` in the artwork template.

The Nerd font package uses the upstream `NerdFontsSymbolsOnly.tar.xz` release
archive stored as `assets/fonts/NerdFontsSymbolsOnly.tar.xz`. When the font
version changes, replace that file, bump `version` and `checksum` in the
`kayra-nerd-font` template, and update the version in its `distfiles` URL. The
archive ships the font, `LICENSE` and the upstream fontconfig file; only
`SymbolsNerdFontMono-Regular.ttf` and the licence are installed.

## Add a package

1. Create `packaging/xbps/<pkgname>/template`.
2. Add `<pkgname>` to `PKGS` and its source archive to `SOURCES` in
   `utils/kayra-xbps-build.sh`.
3. Add the package name to `kayra-os/packages.txt` when it belongs on the ISO.
4. When the package provides a command used by a Kayra script or service, add
   it to `kayra-os/rootfs/usr/local/share/kayra/data/protected-packages.txt`.
   The software manager only asks for a second confirmation on removal; the
   package service does not enforce the list.

The source archive base name must match the `distfiles` base name in the
template; the script fails when they differ.

## Notes

- Source archives are fetched from the branch configured in
  `packaging/kayra-repo.conf` (default `master`). Local builds do not need
  network access: the build script places the archive in the source cache
  first.
- When an archive changes, bump the template version and checksum. Rebuilding
  an older version then requires the matching archive at that URL.
- Remote xbps repositories must be signed, local directories must not. The ISO
  workflow uses a local directory repository.

