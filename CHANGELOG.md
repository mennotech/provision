# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and versions follow
[Semantic Versioning](https://semver.org/): a change that requires editing the
preseed or `provision.env` on existing infrastructure is a major (or, while
0.x, minor) bump.

## [Unreleased]

## [0.2.2] - 2026-12-04

No changes needed in existing setups.

### Added
- pxe: `Containerfile` and a Podman quadlet
  (`pxe/examples/podman/provision-pxe.container`) to run `provision-pxe` in a
  container with host networking; see "Or run it in a container" in
  `pxe/README.md`.
- pxe: `tftp.bare_name_dir` (off by default) for DHCP servers that send the
  boot file only as option 67 and leave the BOOTP `file` field empty, such as
  UniFi. Shim then asks for `/grubx64.efi`; with
  `bare_name_dir: debian-installer/amd64` it is served from there. See "DHCP
  servers that only send option 67" in `pxe/README.md`.

## [0.2.1] - 2026-12-04

No changes needed in existing setups.

### Added
- pxe: `provision-pxe`, a PXE server that replaces iVentoy. It serves Debian's
  signed netboot chain (shim, GRUB, installer kernel) over TFTP/HTTP so UEFI
  machines boot with Secure Boot on or off, and generates the GRUB menu from
  `/srv/provision/images/`; the default entry boots the local disk.
  `scripts/fetch-debian.sh` downloads and verifies the netboot files. See
  `pxe/README.md`.

### Removed
- iVentoy is no longer supported; the preseed, docs and `10-network.sh` no
  longer refer to it. Serve the preseed from `provision-pxe` instead.

## [0.2.0] - 2026-12-04

Upgrading from 0.1.x: update your copy of `debian/preseed/debian-13.cfg`. Replace the
`d-i partman-auto/disk string /dev/$$VT_LINUX_DISK_MAX_SIZE$$` line with the new
`d-i partman/early_command` block (or copy the new template and re-apply your
`REPLACE_ME` values and settings).

### Changed
- The preseed no longer depends on iVentoy: the target disk (largest
  non-removable `sd*`, `vd*` or `nvme*` disk) is chosen by a
  `partman/early_command` instead of iVentoy's `$$VT_LINUX_DISK_MAX_SIZE$$`
  variable, so the file can be served as-is by any HTTP server.
- GRUB is installed to the same disk (`grub-installer/bootdev`); before, with
  more than one disk, "default" picked the first one and the install could fail
  at "Install the GRUB boot loader".

## [0.1.3] - 2026-12-02

No changes needed in existing setups.

### Changed
- `unattended-upgrades` no longer enables `Remove-Unused-Dependencies`, so
  Debian's default (off) applies and it won't sweep up every unused package.
  Debian's other defaults still apply (e.g. removing old kernels and
  dependencies that an upgrade itself orphaned).

## [0.1.2] - 2026-12-02

No changes needed in existing setups.

### Changed
- Removed the empty placeholder package lists; every file in a role is optional.

## [0.1.1] - 2026-12-02

Nothing to change in existing setups. To get automatic security updates on new
machines, add `unattended-upgrades` to `MT_ROLES` (the new preseed does).

### Added
- `unattended-upgrades` role: automatic security updates, no automatic reboot.
  The preseed's default `MT_ROLES` is now `'ninjaone unattended-upgrades'`.

### Changed
- `lamp` role hardens Apache (`ServerTokens Prod`, no signature, no `TRACE`, no
  directory listings) and PHP (`expose_php`, `display_errors`,
  `allow_url_include` off; HttpOnly and strict-mode session cookies).

## [0.1.0] - 2026-12-02

Upgrading from 0.0.3: update your copy of `debian/preseed/debian-13.cfg`. The
`MT_ROLE` and `MT_COCKPIT*` settings are replaced (see below); `MT_COCKPIT_ADMIN_HASH`
stays. Old settings left in `provision.env` are logged as warnings and ignored.
NinjaOne is now a role: set `MT_ROLES='ninjaone'` or the agent isn't installed.

### Added
- Roles: `debian/roles/<role>/` with `common.list`, `vm.list`, `baremetal.list`
  and optional `install.sh` / `firstboot.sh`. The `base` role is always
  included; add more with `MT_ROLES`, `MT_ROLES_VM`, `MT_ROLES_BAREMETAL`.
- Role dependencies: `roles/<role>/depends` lists roles applied first; missing
  dependencies and cycles are reported as errors.
- `lamp` role (Apache, MariaDB, PHP).

### Changed
- `vm` / `baremetal` is now the *platform*: `MT_ROLE` is renamed `MT_PLATFORM`
  (per-platform settings such as `MT_NINJA_TOKEN_VM` are unchanged).
- NinjaOne is now the `ninjaone` role (`firstboot.d/90-ninjaone.sh` moved to
  `roles/ninjaone/firstboot.sh`, `network-manager` and `parted` moved with it). **Add `ninjaone` to
  `MT_ROLES`** (the new preseed does) or the agent is no longer installed; a
  warning is logged if a token is set without the role.
- Cockpit is now the `cockpit` role (`MT_ROLES_BAREMETAL='cockpit'`) instead of
  the `MT_COCKPIT*` flags and `install.d/60-cockpit.sh`.
- `debian/packages/` moved to `debian/roles/base/`; the libvirt autostart step
  moved from `40-packages.sh` into the base role's `install.sh`.

## [0.0.3] - 2026-12-02

### Added
- `network-manager` and `parted` (needed by NinjaOne) on every machine.
- The console login prompt shows the machine's IPv4 address
  (`install.d/70-console-ip.sh`), refreshed when the network comes up.

### Changed
- Packages now live in `debian/packages/{common,vm,baremetal}.list`, one per
  line, instead of arrays in `40-packages.sh`.

### Fixed
- The last package in a list without a trailing newline is no longer skipped.

## [0.0.2] - 2026-12-01

Upgrading from 0.0.1: replace your copy of `debian/preseed/debian-13.cfg`.
It now requires a root password hash (`passwd/root-password-crypted`) and prefers
`MT_NINJA_TOKEN` (an existing `MT_NINJA_URL` still works).

### Changed
- The preseed lists every provisioning setting with its default in one
  documented block, and `MT_REF` alone now pins the `bootstrap.sh` and repository
  download (the preseed no longer hard-codes `main`).
- NinjaOne installs from the generic installer with a token (`MT_NINJA_TOKEN`,
  optionally per role), as in NinjaOne's own Linux script. `MT_NINJA_URL` still
  works as an alternative (and is used instead of the token on non-x86_64,
  where the generic installer isn't available). Completion is judged by dpkg
  package state.
- Cockpit role settings (`MT_COCKPIT_VM`, `MT_COCKPIT_BAREMETAL`) default to
  empty so a global `MT_COCKPIT=yes` is not overridden by a role `no`.

### Fixed
- `40-packages.sh` no longer aborts when `apt-get update` errors on the
  installer's CD source; the install step still fails if the mirrors are unreachable.
- Removed `preseed/early_command` (`kill-all-dhcp; netcfg`) from the preseed; it
  doesn't work under iVentoy. `install.d/10-network.sh` handles the NIC instead.
- The preseed now takes a real root password hash instead of `!`. d-i treats a
  preseeded `!` as unset and stops to prompt, which broke unattended installs.
  Root SSH login remains key-only.

## [0.0.1] - 2026-12-01

### Added
- Debian 13 unattended provisioning (`debian/`) for bare metal and VMs, driven
  by an iVentoy preseed (`debian/preseed/debian-13.cfg`) whose `late_command`
  downloads `debian/bootstrap.sh` from this repository.
- `provision.sh` phase runner for `install.d/` (installer chroot) and
  `firstboot.d/` (first boot via a systemd unit). Failed install modules are
  retried at first boot.
- Role detection (`vm` / `baremetal`) with per-role settings (`MT_<NAME>_<ROLE>`).
- Network and hostname repair for installs where iVentoy's initrd leaves d-i
  `netcfg` incomplete.
- Root access by SSH key only (`debian/files/authorized_keys`, `mt-prov-2022`);
  no regular user is created.
- NinjaOne agent installation at first boot.
- Bare metal packages: libvirt/QEMU, OVMF, swtpm, `nfs-common`, SMART/NVMe/sensor
  tools; the libvirt `default` network is set to autostart.
- VM packages: `qemu-guest-agent`.
- Optional Cockpit (`MT_COCKPIT_BAREMETAL=yes`) with a `mt-cockpit` sudo user.

### Fixed
- Boot warnings from `systemd-ssh-generator` (no AF_VSOCK device in QEMU VMs)
  and `nfs-blkmap.service`.

[Unreleased]: https://github.com/mennotech/provision/compare/v0.2.2...HEAD
[0.2.2]: https://github.com/mennotech/provision/compare/v0.2.1...v0.2.2
[0.2.1]: https://github.com/mennotech/provision/compare/v0.2.0...v0.2.1
[0.2.0]: https://github.com/mennotech/provision/compare/v0.1.3...v0.2.0
[0.1.3]: https://github.com/mennotech/provision/compare/v0.1.2...v0.1.3
[0.1.2]: https://github.com/mennotech/provision/compare/v0.1.1...v0.1.2
[0.1.1]: https://github.com/mennotech/provision/compare/v0.1.0...v0.1.1
[0.1.0]: https://github.com/mennotech/provision/compare/v0.0.3...v0.1.0
[0.0.3]: https://github.com/mennotech/provision/compare/v0.0.2...v0.0.3
[0.0.2]: https://github.com/mennotech/provision/compare/v0.0.1...v0.0.2
[0.0.1]: https://github.com/mennotech/provision/releases/tag/v0.0.1
