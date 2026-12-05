# Debian provisioning

Unattended Debian 13 installs for Mennotech servers, for both **bare metal**
(hypervisor hosts) and **VMs**. A single preseed hands over to scripts in this
directory, which install the management tooling (currently NinjaOne, via the `ninjaone` role).

## How it works

```
iVentoy or PXE server ──► preseed/debian-13.cfg
              │  late_command: write /etc/mennotech/provision.env (site secrets)
              │                curl bootstrap.sh | sh   (inside the target chroot)
              ▼
         bootstrap.sh ──► downloads this repo to /opt/mennotech/provision
              ▼
         provision.sh install      (chroot, network up)   runs install.d/*.sh
              │  enables mennotech-firstboot.service
              ▼
         first boot ──► provision.sh firstboot            runs firstboot.d/*.sh
                        (retried each boot until every module succeeds)
```

| Path | Purpose |
| --- | --- |
| `preseed/debian-13.cfg` | Template preseed to copy to iVentoy or the PXE server. |
| `bootstrap.sh` | Fetched by `late_command`; downloads the repo and runs the install phase. |
| `provision.sh <phase>` | Runs each `<phase>.d/*.sh` in order; a failing module doesn't stop the rest. |
| `install.d/` | Installer-time core modules: network, hostname, root SSH key + key-only sshd, packages, role install scripts, boot-warning quirks, console IP, first-boot unit. |
| `firstboot.d/` | Core modules that need a running system: role first-boot scripts. |
| `lib/common.sh` | Shared helpers (logging, platform detection, role resolution, env loading). |
| `roles/<role>/` | One folder per role: package lists and optional install/first-boot scripts (see Roles). |
| `files/` | Files installed on the target (the first-boot systemd unit, console IP hook). |

Add a step by dropping a numbered `*.sh` into `install.d/` or `firstboot.d/`.
Modules source `lib/common.sh` and can use `$MT_PLATFORM`, `$MT_ACTIVE_ROLES` and `mt_var`.

## Platform and roles

**Platform** is `vm` or `baremetal`, detected with `systemd-detect-virt --vm`
(force it with `MT_PLATFORM`). It selects the per-platform lists and settings
such as `MT_NINJA_TOKEN_VM`.

**Roles** decide what a machine is for. The `base` role is always included;
add more with `MT_ROLES` (space separated, every machine), `MT_ROLES_VM` or
`MT_ROLES_BAREMETAL` (added to `MT_ROLES`). An unknown role is logged as an error and
skipped, and the run is reported as failed so a typo doesn't go unnoticed.

A role can list other roles it needs in `roles/<role>/depends` (space or line
separated, `#` comments). Dependencies are added before the role, so their
packages and scripts come first; each role runs once. A missing dependency or a
cycle is logged as an error and fails the run. Note that all roles' packages go
in one `apt-get install`, so ordering applies to scripts, not to package install order.

```
roles/<role>/
  common.list      optional; packages for every platform
  vm.list          optional; extra packages on VMs
  baremetal.list   optional; extra packages on bare metal
  depends          optional; roles that must be applied first
  install.sh       optional; runs in the installer chroot after packages are installed
  firstboot.sh     optional; runs on first boot (services can run)
```

Every file in a role is optional; create only the ones you need. Lists are one package per line with `#` comments. Role scripts are bash, `set -eu`,
idempotent, and get `$MT_PLATFORM`, `$MT_ROLE_NAME` and `$MT_ROLE_DIR`; they source
`$MT_PROVISION_ROOT/lib/common.sh`. To add a role, create the folder. Roles:

| Role | What it does |
| --- | --- |
| `base` | Always on. Tools for every machine (`curl`), `qemu-guest-agent` on VMs, libvirt/QEMU/OVMF/swtpm/`nfs-common` and SMART/NVMe tools on bare metal; sets libvirt's `default` NAT network to autostart. Bridged VM networking is not configured yet. |
| `ninjaone` | NinjaOne agent (installs `network-manager` and `parted`, which it needs), installed at first boot from `MT_NINJA_TOKEN*` / `MT_NINJA_URL*`. Enabled in the preseed's default `MT_ROLES='ninjaone'`; the agent step is skipped if no token is set, and a warning is logged if a token is set but the role isn't enabled. |
| `unattended-upgrades` | Automatic Debian security updates (daily), never rebooting on its own. Enabled in the preseed's default `MT_ROLES`. |
| `cockpit` | Cockpit web console, plus `cockpit-machines` on bare metal, and the `mt-cockpit` login user (see below). Typically `MT_ROLES_BAREMETAL='cockpit'`. |
| `lamp` | Apache, MariaDB and PHP (with `rewrite` and `headers` enabled); services are enabled and checked at first boot. Hardened: Apache sends no version/OS (`ServerTokens Prod`), no signature, no `TRACE`, no directory listings (re-enable per site with `Options +Indexes`); PHP has `expose_php`, `display_errors` and `allow_url_include` off and HttpOnly/strict session cookies (`mods-available/mennotech.ini`, priority 99). MariaDB stays bound to localhost with socket-auth root. |

`network-manager` (from the `ninjaone` role) is installed but leaves the NIC to ifupdown (Debian's default
`[ifupdown] managed=false`), so existing config is unchanged.

## Console

The login prompt on the machine's console shows its IPv4 address
(`install.d/70-console-ip.sh`: `\4` in `/etc/issue.d/`, redrawn by a hook when the
network comes up). With several NICs it shows the first.

## Site configuration

This repository is public, so tokens are **not** stored here. SSH *public* keys
are: `files/authorized_keys` holds the provisioning key (`mt-prov-2022`), which
is for installing machines, not long-term access. Anyone who can push to `main`
can add a key there, so protect the branch. The
preseed's `late_command` writes the settings below to `/etc/mennotech/provision.env` (mode
600) on the target. Every setting is listed with its default in a documented
block just above the `late_command` in the preseed, so that is the one place to edit:

| Variable | Meaning |
| --- | --- |
| `MT_NINJA_TOKEN` | NinjaOne token ID for the org/location (the UUID in your installer URL). The agent is installed from the generic installer with `TOKENID=<token> dpkg -i`, like NinjaOne's own script. |
| `MT_NINJA_TOKEN_VM`, `MT_NINJA_TOKEN_BAREMETAL` | Optional per-platform override, e.g. to register VMs and hosts to different locations. |
| `MT_NINJA_GENERIC_URL` | Generic installer URL (default: the Canadian instance, x86_64 only). |
| `MT_NINJA_URL` (+ `_VM`, `_BAREMETAL`) | Alternative to the token: a pre-built per-location `.deb` URL (it embeds the token). Used only if no token is set, or on non-x86_64 machines where the generic installer isn't available (then the URL wins over the token). |
| `MT_SSH_KEY` | Optional extra public key for `/root/.ssh/authorized_keys`. The standard key (`mt-prov-2022`) comes from `files/authorized_keys`. |
| `MT_HOSTNAME`, `MT_DOMAIN` | Optional. Otherwise a placeholder hostname (`localhost`, `unassigned-hostname`) becomes `mt-vm-<mac6>` / `mt-bm-<mac6>`; domain defaults to `mennotech.net`. |
| `MT_PLATFORM` | Optional `vm` / `baremetal` override (default: detected). |
| `MT_ROLES`, `MT_ROLES_VM`, `MT_ROLES_BAREMETAL` | Extra roles, space separated (`base` is always on). E.g. `MT_ROLES='ninjaone lamp'`, `MT_ROLES_BAREMETAL='cockpit'`. |
| `MT_REF` | Optional branch or tag of this repo to provision from (default `main`). Handy for testing. |
| `MT_COCKPIT_ADMIN_HASH` | For the `cockpit` role: crypted password (`mkpasswd -m yescrypt`) for the `mt-cockpit` sudo user that Cockpit logs in as. |

## Accounts and access

There is no regular user. The installer won't run unattended without either a
real root password or a normal user (a preseeded `!` hash is treated as unset
and it prompts), so the preseed takes a root password hash
(`passwd/root-password-crypted`, generate with `mkpasswd -m yescrypt`). Over SSH
root is key-only, so that password is only usable at the console, which doubles
as a recovery path. Access is root over SSH with the key in
`files/authorized_keys`, plus NinjaOne. `install.d/30-access.sh` writes
`/etc/ssh/sshd_config.d/10-mennotech.conf` (`PermitRootLogin prohibit-password`,
`PasswordAuthentication no`) only after confirming a key was installed and
`sshd -t` passes, so a missing key can't lock the machine out. If SSH and
NinjaOne are both unavailable, log in at the hypervisor console with the root
password.

**Cockpit** is the opt-in `cockpit` role. Cockpit disallows root logins and
doesn't use SSH keys, so the role also creates a `mt-cockpit` sudo user whose
password comes from `MT_COCKPIT_ADMIN_HASH`. SSH password login stays off for
that user. Without the hash, Cockpit installs but nobody can log in.

Copy `preseed/debian-13.cfg` to the iVentoy scripts directory (or, with the PXE
server in `pxe/`, to `/srv/provision/images/Debian/13/preseed.cfg`) and
edit the settings in its `late_command`. At minimum replace
`REPLACE_ME_ROOT_PASSWORD_HASH` (at `passwd/root-password-crypted`) with a hash from
`mkpasswd -m yescrypt` (written as-is there, no `\$` escaping) and
`REPLACE_ME_NINJAONE_TOKEN` with your NinjaOne token ID. Values
can't contain `'` or `"`; write each `$` in `MT_COCKPIT_ADMIN_HASH` as `\$`.

## Logs and re-running

Everything logs to `/var/log/mennotech-provision.log`. To re-run on a machine:

```sh
/opt/mennotech/provision/debian/provision.sh install
/opt/mennotech/provision/debian/provision.sh firstboot
```

The first-boot unit is skipped once `/var/lib/mennotech/firstboot.done` exists.
Install modules that fail in the installer are listed in
`/var/lib/mennotech/install-failed` and retried at the start of first boot, so
`firstboot.done` is only written once they and the first-boot modules all pass.
NinjaOne is tracked by `/var/lib/mennotech/ninjaone.done`.

## Boot warnings fixed by `install.d/50-quirks.sh`

- `systemd-ssh-generator: Failed to query local AF_VSOCK CID: Cannot assign requested address`
  (VMs): Debian 13's systemd 257 generator fails on every run because the QEMU
  VM has no vsock device. The generator is masked via
  `/etc/systemd/system-generators/systemd-ssh-generator -> /dev/null`. sshd is
  unaffected. (Alternatively, add a `vhost-vsock-pci` device to the VM.)
- `blkmapd: open pipe file /run/rpc_pipefs/nfs/blocklayout failed`: `nfs-blkmap.service`
  (pNFS block layout, from `nfs-common`) is masked when present.

## Why the scripts write the network config

With iVentoy the installer's NIC is configured by the initrd (`dhclient`)
before d-i starts, and d-i's `netcfg` step then never completes
(`netcfg: copy-config: /tmp/connection_type not found: netcfg did not
complete`). The installed system ends up with a loopback-only
`/etc/network/interfaces` and the hostname `localhost`. `install.d/10-network.sh`
and `install.d/20-hostname.sh` repair both when that has happened. Under real
netboot (the PXE server) netcfg completes, so `10-network.sh` leaves the
interface config alone; `20-hostname.sh` still replaces the placeholder
`unassigned-hostname` (or applies `MT_HOSTNAME`) as usual.

## Disk selection

The preseed wipes the largest non-removable `sd*`, `vd*` or `nvme*` disk. A
`partman/early_command` picks it from `/sys/block` and sets `partman-auto/disk`
and `grub-installer/bootdev` (GRUB's "default" would be the first disk, which
fails when that isn't the install disk);
this replaces iVentoy's `$$VT_LINUX_DISK_MAX_SIZE$$` variable, so the same
preseed works with any boot server. USB sticks (removable) are skipped; a USB
hard disk that reports itself as non-removable is a candidate, so unplug it.
