# provision
Containing public provisioning scripts

Do not commit secrets here; site-specific values are injected by the preseed.

- [debian/](debian/README.md): unattended Debian 13 server provisioning (bare metal and VMs), NinjaOne.
- [pxe/](pxe/README.md): `provision-pxe`, a Secure Boot capable PXE server (TFTP + HTTP, Go) that
  network-boots UEFI machines into the Debian installer with the preseed from `debian/`.

## Changes and releases

See [CHANGELOG.md](CHANGELOG.md). Add an entry under `[Unreleased]` in every PR
that changes behaviour. To release:

1. Rename `[Unreleased]` to the new version and date, add a fresh empty `[Unreleased]`, and update the compare links at the bottom.
2. After merging to `main`: `git tag -a vX.Y.Z -m "vX.Y.Z" && git push origin vX.Y.Z`, then `gh release create vX.Y.Z --notes-from-tag` (or paste the changelog section).

Installs pull from `main` by default. To pin a fleet to a released tag, set
`MT_REF='vX.Y.Z'` in the settings block of the preseed; it selects both the
`bootstrap.sh` and the repository snapshot that are downloaded.
