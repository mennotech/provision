# Plan: replace iVentoy with a Secure Boot PXE server

**Repository:** [mennotech/provision](https://github.com/mennotech/provision)
**Language:** Go (Linux amd64 server)
**Clients:** UEFI x64 only (VMs and bare metal), Secure Boot on or off

## 1. Objective

Replace iVentoy as the network boot mechanism for Debian 13 installs, with
Secure Boot supported from the start. The existing provisioning flow stays as is:

```
UEFI firmware ─TFTP─► shim (Microsoft-signed) ─► GRUB (Debian-signed)
   ─HTTP─► generated menu ─► Debian installer kernel (Debian-signed) + initrd
   ─► preseed ─► bootstrap.sh ─► provision.sh install ─► first boot
```

The Go server only delivers boot files and generates the boot menu. Everything
that configures the machine stays in `debian/`.

### Why shim + GRUB, not iPXE

Debian publishes a signed netboot chain: Microsoft-signed shim, Debian-signed
GRUB, Debian-signed installer kernel, all in the official `netboot.tar.gz`.
Using it means:

- Secure Boot works with stock firmware keys; nothing is compiled or signed by us.
- No third-party binaries in the repo (the netboot files are downloaded on the server).
- No chainload loop: GRUB doesn't re-run PXE into another bootloader.
- The same chain boots with Secure Boot off, so there is one path to test.

Verified in the trixie netboot tarball (GRUB `2.12-9+deb13u4`): shim
`debian-installer/amd64/bootnetx64.efi` loads `grubx64.efi` from the same
directory; GRUB's built-in prefix is `/debian-installer/amd64/grub`, so it reads
`grub.cfg` from there over TFTP, and it has `http`, `tftp` and `efinet` built in.
With Secure Boot on, GRUB can't load extra modules, so menus use only built-in
commands.

The cost is plainer menus than iPXE. If Windows/wimboot is ever needed, signed
iPXE 2.0 can be added as a second menu backend later; it is not part of this plan.

## 2. Work split

| PR | Scope | Why separate |
| --- | --- | --- |
| **A** `debian/` | Make the preseed independent of iVentoy (disk selection), docs. | Must be on `main` before any machine installs via PXE, and still works under iVentoy, so it can merge first with no cutover. |
| **B** `pxe/` | The Go server, fetch script, examples, docs, test procedure. | New component; no effect on existing installs. |
| **C** cleanup | After cutover: remove remaining iVentoy wording from `debian/`. | Only once iVentoy is retired. |

Cutover is a DHCP change (point UEFI clients at the new server); rollback is
reverting it.

## 3. PR A: preseed changes in `debian/`

### 3.1 Disk selection (blocker)

`partman-auto/disk string /dev/$$VT_LINUX_DISK_MAX_SIZE$$` only works because
iVentoy substitutes the variable when serving the file. Served as-is, the
installer gets a literal string and stops. Replace it with an `early_command`
that picks the largest non-removable disk, and delete the `partman-auto/disk`
line:

```
d-i partman/early_command string \
    disk=$(for d in /sys/block/sd* /sys/block/vd* /sys/block/nvme*n*; do \
        [ -e "$d" ] && [ "$(cat "$d/removable")" = 0 ] && echo "$(cat "$d/size") ${d##*/}"; \
    done | sort -n | tail -n 1 | cut -d' ' -f2); \
    [ -n "$disk" ] && debconf-set partman-auto/disk "/dev/$disk"
```

To check during PR A: busybox `sort`/`cut` behaviour in d-i, quoting inside the
preseed continuation, and that iVentoy passes `$` through untouched (it only
substitutes `$$NAME$$`). Test under iVentoy (VM and bare metal) before merging.

### 3.2 Docs and changelog

- Preseed header and `debian/README.md`: "served by iVentoy or the PXE server";
  keep the netcfg note in `install.d/10-network.sh` (the module is a no-op when
  netcfg did its job, which is expected under real netboot).
- `CHANGELOG.md`: existing setups must edit their preseed copy, so this is a
  minor bump (0.x), with upgrade steps in the entry.

## 4. PR B: the PXE server

### 4.1 Repository layout

```text
pxe/
├── README.md
├── PLAN.md
├── go.mod                       # go 1.24 (Debian 13's golang), deps: pin/tftp/v3, yaml.v3
├── go.sum
├── config.example.yaml
├── cmd/provision-pxe/main.go
├── internal/
│   ├── config/   config.go, config_test.go
│   ├── menu/     scan.go, grub.go, menu_test.go, testdata/ (golden menus)
│   └── server/   http.go, tftp.go, server_test.go
├── scripts/fetch-debian.sh      # downloads + verifies netboot files into /srv/provision
├── examples/
│   ├── images/Debian/13/boot.cfg
│   ├── dhcp/dnsmasq.conf        # option 93 match → bootnetx64.efi
│   └── libvirt/pxe-test.xml     # isolated test network
└── systemd/provision-pxe.service
```

No binaries are committed: the whole repo tarball is downloaded to every
provisioned machine by `bootstrap.sh`.

### 4.2 Runtime layout (on the server)

```text
/srv/provision/
├── tftp/                                   # TFTP root (read-only)
│   └── debian-installer/amd64/
│       ├── bootnetx64.efi                  # shim, from netboot.tar.gz
│       └── grubx64.efi                     # GRUB, from netboot.tar.gz
│       # grub/grub.cfg is generated by the server, not stored
└── images/                                 # HTTP root (read-only, public)
    └── Debian/
        └── 13/
            ├── boot.cfg                    # GRUB commands for this entry
            ├── linux                       # from the same netboot.tar.gz
            ├── initrd.gz
            ├── firmware.cpio.gz            # non-free NIC/storage firmware for bare metal
            └── preseed.cfg                 # real preseed with site values (server only)
```

`fetch-debian.sh` fills `tftp/` and `images/Debian/13/` (except `boot.cfg` and
`preseed.cfg`): downloads `netboot.tar.gz` and `firmware.cpio.gz`, checks them
against `SHA256SUMS`, extracts only the needed files, and replaces them atomically.
Bash, `set -eu`, idempotent, shellcheck clean.

**Keep it current.** The installer kernel must match the modules on the mirror;
after a Debian point release an old `linux`/`initrd.gz` fails with "No kernel
modules were found". Shim/GRUB can also be revoked (SBAT/dbx) by firmware
updates. Re-run the script after point releases (optionally from a monthly timer).

### 4.3 Boot sequence and generated files

1. DHCP (existing server) gives UEFI x64 clients `next-server` = PXE host and
   `filename` = `debian-installer/amd64/bootnetx64.efi`.
2. Firmware fetches shim over TFTP; shim fetches `grubx64.efi`.
3. GRUB requests `debian-installer/amd64/grub/grub.cfg-01-<mac>`,
   `grub.cfg-<hex ip>` variants, then `grub.cfg`. The server returns
   not-found for the per-machine names (logged at debug, they are normal) and
   generates the stub for `grub.cfg`:

   ```
   set pxe_server=$net_default_server      # or http.advertise from the config
   export pxe_server
   configfile (http,${pxe_server})/grub/menu.cfg
   echo "Could not load the menu from ${pxe_server}; returning to firmware."
   sleep 10
   exit
   ```

   GRUB's normal mode also asks for `x86_64-efi/*.lst` and similar; those are
   expected not-founds, logged at debug.

4. The server generates `/grub/menu.cfg` on every request from the `images/` tree:

   ```
   set timeout=30
   set default=local
   menuentry 'Boot from local disk' --id local { exit }
   submenu 'Debian' {
       menuentry '13' {
           set img=(http,${pxe_server})/images/Debian/13
           set img_url=http://${pxe_server}/images/Debian/13
           source ${img}/boot.cfg
       }
   }
   menuentry 'Reboot' { reboot }
   menuentry 'UEFI firmware setup' { fwsetup }
   ```

5. The example `boot.cfg` for Debian 13:

   ```
   echo 'Loading Debian 13 installer (erases the largest disk)...'
   linux  ${img}/linux auto=true priority=critical url=${img_url}/preseed.cfg interface=auto hostname=unassigned-hostname domain=mennotech.net locale=en_CA.UTF-8 keymap=us --- quiet
   initrd ${img}/initrd.gz ${img}/firmware.cpio.gz
   ```

   The preseed is fetched only after networking is up, so the installer's
   earlier questions (interface, hostname) must be answered on the kernel command
   line. `auto=true` defers locale/keyboard until the preseed is loaded; passing
   them too is harmless.

**Default is local disk.** The installer wipes a disk, the machine PXE-boots
again after install, and the DHCP change sends every UEFI PXE client on the
network here. So the timeout must always fall through to `exit`. GRUB's `exit`
returns to the firmware, which tries the next boot option; set PXE before disk in
the boot order (or use the one-time boot menu) and confirm `exit` reaches the disk
on each hardware model.

To confirm in the first VM boot (Phase 0 below): `$net_default_server` is set
under efinet, exported variables survive `configfile` and `source`, and GRUB's
HTTP client handles the server's responses.

### 4.4 Menu rules

- Scan `images/` on each request; no cache, no state.
- A directory with `boot.cfg` is a boot entry; a directory without one is a
  submenu if it contains entries; empty ones are skipped.
- Sort alphabetically; the label is the directory name.
- Names must match `[A-Za-z0-9._-]+`; anything else (including dotfiles) is
  skipped with a warning. This means no quoting or escaping is needed in GRUB
  syntax and no path from the filesystem can inject commands.
- Back navigation is GRUB's built-in Esc in submenus.
- The generator only checks that `boot.cfg` exists; GRUB fetches it with `source`.

### 4.5 Configuration

```yaml
http:
  listen: ":80"            # port 80: GRUB's (http,host) has no port by default
  advertise: ""            # host/IP clients use; empty = GRUB's $net_default_server
tftp:
  listen: ":69"
  max_blksize: 1468        # some UEFI firmware rejects larger blocks
storage:
  root: /srv/provision     # expects tftp/ and images/
menu:
  title: "Mennotech Provisioning"
  timeout_seconds: 30
log:
  level: info              # debug shows the expected not-found requests
```

Validate at startup (directories exist and are readable, ports parse, timeout
positive) and exit non-zero with a clear message.

### 4.6 Implementation notes

- **Filesystem access:** open both roots with `os.OpenRoot` (Go 1.24), which
  blocks `..` and symlink escapes. Serve regular files only; no directory listings.
- **HTTP:** `/images/...` (static, Range support via `http.ServeContent`),
  `/grub/menu.cfg` (generated, buffered so `Content-Length` is set; GRUB's HTTP
  client is basic), `/healthz`. Everything under `images/` is public; nothing else
  is served.
- **TFTP:** `github.com/pin/tftp/v3`, read-only, tsize and blksize negotiation
  with the cap above, the generated `grub.cfg` at the fixed path, clear errors
  with client address.
- **Logging:** `log/slog`, one line per request (client, path, status, bytes, duration).
- **Shutdown:** SIGTERM/SIGINT stop both listeners and wait for in-flight transfers.

### 4.7 Deployment

- **Build:** on the server, `cd pxe && go build -o /usr/local/bin/provision-pxe ./cmd/provision-pxe`
  with Debian's `golang` package. No CI or release binaries.
- **systemd:** a dedicated system user `provision-pxe`, `AmbientCapabilities=` and
  `CapabilityBoundingSet=CAP_NET_BIND_SERVICE` (ports 69 and 80),
  `NoNewPrivileges=yes`, `ProtectSystem=strict`, `ProtectHome=yes`,
  `ReadOnlyPaths=/srv/provision`, config at `/etc/provision-pxe/config.yaml`.
- **Permissions:** `/srv/provision` owned by root; `preseed.cfg` mode `0640`
  `root:provision-pxe` because it holds the root hash and NinjaOne token.
- **Firewall:** TCP 80, UDP 69, and the TFTP data ports (ephemeral UDP; use the
  library's single-port mode if it proves reliable, otherwise the conntrack TFTP helper).
- **DHCP:** examples for dnsmasq and a generic `next-server`/`filename` table.
  Match client architecture (option 93 values 7 and 9) so only UEFI x64 clients
  get the shim; legacy BIOS is not supported. If DHCP currently points at
  iVentoy, the cutover is changing these two values.

### 4.8 Known risks (documented, not solved here)

- **Preseed secrets over plain HTTP.** Anyone on the provisioning network can
  fetch `preseed.cfg` (root hash, NinjaOne token). This is the same exposure as
  iVentoy today. Keep the server on the provisioning VLAN.
- **Initrd isn't signature-checked.** Secure Boot covers shim, GRUB and the
  kernel, not files fetched over HTTP.
- **Microsoft third-party CA.** Many current servers (Dell, HPE, Lenovo
  "Secured-core") ship with the Microsoft UEFI third-party CA disabled; shim won't
  load until it is allowed. Record the setting per model.
- **CA rollover.** The Microsoft 2011 UEFI CA expired in June 2026; existing
  signatures keep working because firmware doesn't enforce expiry, but newer shims
  may be signed only by the 2023 CA, which old firmware may not trust. Test the
  oldest hardware.
- **Installed system.** d-i installs `shim-signed` and signed GRUB on UEFI, so the
  installed system boots with Secure Boot and kernel lockdown. A future role that
  builds DKMS modules (ZFS, NVIDIA) would need MOK enrolment.

## 5. Testing

### 5.1 Automated (`go test ./...`)

- Config: valid file loads; each invalid case fails with a clear message.
- Menu: golden-file tests for flat, nested, empty and invalid-name trees;
  local boot is always the default.
- HTTP: 200 for files and `/healthz`, 404 for missing files and directories,
  traversal and symlink escapes refused, `Content-Length` set on `menu.cfg`.
- TFTP: in-process client downloads a file and the generated `grub.cfg`; bytes
  match; a large blksize request is capped.

Also `gofmt -l`, `go vet ./...`, and `shellcheck scripts/fetch-debian.sh`.

### 5.2 VM end to end (libvirt, isolated network)

`examples/libvirt/pxe-test.xml` defines a NAT network whose DHCP points at the
host (`<bootp file='debian-installer/amd64/bootnetx64.efi' server='<host IP>'/>`),
so tests never touch production DHCP. With firewalld, allow 69/udp and 80/tcp in
the `libvirt` zone. VMs use q35 and OVMF with Secure Boot keys enrolled:

```
virt-install ... --machine q35 --network network=pxe-test \
  --boot uefi,network,hd,firmware.feature0.name=secure-boot,firmware.feature0.enabled=yes,firmware.feature1.name=enrolled-keys,firmware.feature1.enabled=yes
```

Plain OVMF runs with Secure Boot off, so a pass there proves nothing about
Secure Boot. Check enforcement explicitly.

| Test | Expected |
| --- | --- |
| Phase 0 spike: SB on, boot to menu | Menu shown; confirms the GRUB variable and HTTP points in 4.3 |
| SB on, menu timeout | Falls through to local disk / next boot option |
| SB on, negative check: an unsigned EFI file (e.g. Debian's `ipxe.efi`) as DHCP filename | Firmware refuses it (proves enforcement) |
| SB on, select Debian 13 | Unattended install completes, reboots, menu times out to disk |
| After install | `mokutil --sb-state` = enabled; `/var/log/mennotech-provision.log` shows install and first boot success |
| SB off, same install | Completes |
| Add / remove an `images/` directory | Menu changes on the next boot, no restart |

### 5.3 Bare metal

Per hardware model, record: firmware version, UEFI network stack and IPv4 PXE
enabled, Microsoft third-party CA setting, boot order, whether GRUB `exit`
reaches the disk, and whether the NIC needed `firmware.cpio.gz`. Run the full
install with Secure Boot on.

## 6. Documentation (in PR B)

- Root `README.md`: introduce `debian/` (provisioning) and `pxe/` (network boot).
- `pxe/README.md`: build, `fetch-debian.sh`, directory layout, writing `boot.cfg`,
  DHCP examples, systemd, firewall, Secure Boot (chain, firmware settings, CA
  notes), the VM test procedure, troubleshooting (common not-found requests,
  "No kernel modules were found", Secure Boot violation, menu not loading).
- `debian/README.md`: flow diagram shows the PXE server; the preseed copy goes in
  `/srv/provision/images/Debian/13/preseed.cfg`.
- `AGENTS.md`: `pxe/` layout and conventions, and the checks (`gofmt`, `go vet`,
  `go test ./...`, shellcheck).
- `CHANGELOG.md`: one changelog and tag stream for the repo; PXE entries are
  prefixed `pxe:`. Adding the server needs no change to existing setups.

## 7. Effort

| Step | Estimate |
| --- | --- |
| PR A: disk selection, test under iVentoy, docs | 3–5 h |
| Phase 0 spike: hand-written stub/menu served by any TFTP/HTTP, SB-on VM reaches the installer | 2–4 h |
| Skeleton, config, logging, shutdown | 2–3 h |
| HTTP + TFTP | 4–6 h |
| Menu generator | 3–4 h |
| `fetch-debian.sh` | 2–3 h |
| Automated tests | 4–6 h |
| VM end-to-end matrix | 3–5 h |
| Bare metal (per model, first one) | 4–8 h |
| Docs | 3–4 h |
| **Total** | **30–48 h** |

Do the Phase 0 spike first: it proves the signed chain and the GRUB details in
4.3 on a Secure Boot VM before any Go is written.

## 8. Definition of done

- [ ] PR A merged; preseed installs work under iVentoy without `$$VT_…$$`.
- [ ] `go build ./...`, `go test ./...`, `go vet ./...` pass; `gofmt -l` is empty.
- [ ] Secure Boot VM (enforcement verified) installs Debian 13 end to end.
- [ ] Same with Secure Boot off.
- [ ] At least one bare-metal model installs end to end with Secure Boot on.
- [ ] Menu default is local disk; adding a directory adds an entry without restart.
- [ ] No binaries or secrets committed; preseed secrets exposure documented.
- [ ] READMEs, `AGENTS.md` and `CHANGELOG.md` updated.

## 9. Out of scope

DHCP/ProxyDHCP, legacy BIOS, iPXE, UEFI HTTP Boot, Windows, web UI, database,
ISO extraction, per-machine profiles, preseed secret management.

## 10. Findings from implementation (VM tests on OVMF, Debian 13 host)

- **Phase 0 confirmed.** Shim → GRUB (`2.12-9+deb13u4`) → TFTP `grub.cfg` → HTTP
  menu works with Secure Boot on; `$net_default_server` is set under efinet, and
  exported variables survive `configfile` and `source`. GRUB didn't ask for
  per-machine `grub.cfg-*` files; shim asks for `revocations_sku.efi`,
  `revocations_sbat.efi` and `shim_certificate_0.efi` (logged at debug).
- **`exit` doesn't reach the disk on OVMF.** EDK2 shows its setup page after a
  boot option returns, whatever the status (`exit` and `exit 1` both tested).
  Decision: keep "Boot from local disk" as the default fail-safe, don't chase
  fall-through; machines put PXE after the disk or use the one-time boot menu
  (documented in README.md).
- **`grub-installer/bootdev default`** picks the first disk. With several disks
  and the install on a later one, "Install the GRUB boot loader" failed; PR A's
  `early_command` now sets `bootdev` to the chosen disk too.
- **`firmware.cpio.gz` is ~500 MB** for trixie: ~22 s over GRUB HTTP on a VM;
  2 GB RAM was enough.
- **Negative check:** an unsigned `ipxe.efi` as DHCP filename is refused by OVMF
  with "Access Denied".
