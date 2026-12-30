# Kayra OS

A Linux distribution based on Void Linux (glibc, x86_64) using a Sway +
Waybar + Fuzzel desktop and the runit init system.

## Philosophy

Kayra OS values speed and simplicity. Its purpose is to let the user
focus on their work instead of wrestling with flashy but complex
interfaces and configuration files.

## Repository layout

| Path | Contents |
|---|---|
| `kayra-os/rootfs/` | Overlay added to the ISO (scripts, services, configuration) |
| `kayra-os/packages.txt` | ISO package list |
| `packaging/xbps/` | Kayra xbps-src templates (theme, font, artwork) |
| `utils/` | Developer tools (`kayra-deploy`, `kayra-xbps-build.sh`) |
| `docs/` | Architecture and distribution analysis documents |
| `.github/workflows/build-iso.yml` | ISO build workflow using void-mklive |

## Development

User scripts and libraries are developed under `kayra-os/rootfs/usr/`.
To deploy a change to the running system:

```sh
sudo utils/kayra-deploy scripts
```

The task list and the scope of `all` are documented in the header of
`utils/kayra-deploy`.
The coding rules are in `.opencode/agents/kayra_dev.md`.

To migrate a development system that still uses the old `/usr/local`
layout:

```sh
sudo utils/kayra-deploy all
```

`all` installs the new `/usr` tree and then removes the old Kayra files
with `/usr/bin/kayra-migrate-usr-local`.

## ISO build

The ISO is built on GitHub Actions with `workflow_dispatch` and uploaded
as an artifact:

```text
.github/workflows/build-iso.yml
```

For local build instructions, see `packaging/xbps/README.md` and the
steps in the workflow.

## Updates

There is no package-based update path for Kayra files on installed
systems yet; the files are added to the ISO as a raw overlay. The plan
for moving to a signed xbps repository and the current gaps are listed
in `docs/distribution-analysis.md`.

To check the system state after an update or troubleshooting:

```sh
kayra-doctor
```

## Issue reporting

https://github.com/alierkanimrek/Kayra/issues

## License

Kayra OS source code is distributed under the MIT license (`LICENSE`).
For third-party components and nonfree repository packages, see
`THIRD_PARTY_LICENSES`.
