# Agent notes

Public provisioning scripts for Mennotech. Currently: unattended Debian 13
installs (bare metal and VMs) network-booted by the PXE server in `pxe/`. See
[README.md](README.md), [debian/README.md](debian/README.md) and [pxe/README.md](pxe/README.md).

## Rules

- **No secrets in this repo.** It is public. The NinjaOne token and root password
  hash are `REPLACE_ME_*` placeholders in `debian/preseed/debian-13.cfg`; real
  values live only in the copy on the PXE server. Only SSH *public* keys are
  committed (`debian/files/authorized_keys`).
- **`main` is protected.** Work on a branch and open a PR; direct pushes and force
  pushes are blocked. Installs fetch scripts from `main` (or `MT_REF`) at install
  time, so merging changes what new machines get.
- **Update `CHANGELOG.md`** under `[Unreleased]` for any behaviour change. Releases
  are tags `vX.Y.Z` plus a GitHub release (steps in the README).
- Commit messages end with the trailer
  `Co-authored-by: Copilot <223556219+Copilot@users.noreply.github.com>`.

## Layout and conventions (debian/)

- `provision.sh install|firstboot` runs `install.d/*.sh` / `firstboot.d/*.sh` in
  order. Add a step by adding a numbered script. What a machine is for lives in
  roles (`debian/roles/<role>/`: `common|vm|baremetal.list` plus optional
  `install.sh` / `firstboot.sh`, `depends`); `base` is always on, others come from
  `MT_ROLES*`. Packages go in the role's `.list` files, not in a script. A failing module doesn't stop the
  others; failed `install.d` modules are retried at first boot.
- Modules are bash, `set -eu`, source `lib/common.sh`, log with `mt_log`, and must
  be idempotent. Platform (`vm` / `baremetal`) is in `$MT_PLATFORM`, active roles in
  `$MT_ACTIVE_ROLES`; use `mt_var NAME` for per-platform settings
  (`MT_NAME_<PLATFORM>` overrides `MT_NAME`).
- `install.d` runs in the installer's chroot: no running systemd, and the netinst
  CD is still in apt sources. Put anything needing a booted system in `firstboot.d`.
- Settings reach the machine through `/etc/mennotech/provision.env`, written by the
  preseed's `late_command`. Add new settings to the documented block in the preseed.

## Layout and conventions (pxe/)

- `provision-pxe` (Go, module `github.com/mennotech/provision/pxe`, `go 1.24` so it
  builds with Debian 13's `golang`; don't use newer APIs such as `os.Root.FS`).
  Deps: `pin/tftp/v3`, `yaml.v3` only. `cmd/provision-pxe` (main), `internal/config`,
  `internal/menu` (scan + GRUB rendering), `internal/server` (HTTP, TFTP).
- It serves Debian's signed shim/GRUB over TFTP and generates GRUB's `grub.cfg`
  (TFTP) and `/grub/menu.cfg` (HTTP) from `/srv/provision/images/` on every request.
  The menu's default must stay "Boot from local disk"; only GRUB built-in commands
  work with Secure Boot on. All file access goes through `os.Root`.
- No binaries in the repo; `scripts/fetch-debian.sh` downloads the netboot files.
- `pxe/Containerfile` + `examples/podman/provision-pxe.container` run it in Podman;
  it needs host networking (TFTP ephemeral ports, real client addresses).
- Checks (from `pxe/`): `gofmt -l .` (empty), `go vet ./...`, `go test ./...`,
  `shellcheck scripts/fetch-debian.sh`. Golden menus: `go test ./internal/menu -update`.
  Changelog entries for it are prefixed `pxe:`.

## Testing

No CI. Test modules in a container (podman here needs `--network host`):

```sh
podman run --rm --network host -v "$PWD/debian:/opt/mennotech/provision/debian:ro" \
  -e MT_PLATFORM=vm -e MT_PROVISION_ROOT=/opt/mennotech/provision/debian \
  -e MT_LOG_FILE=/tmp/log debian:trixie bash /opt/mennotech/provision/debian/install.d/40-packages.sh
```

`shellcheck` the scripts. A real check is a PXE install (see the VM test procedure in
`pxe/README.md`), then read
`/var/log/mennotech-provision.log` on the new machine.

## Pull requests and Copilot review

Create the PR with `gh pr create --base main`. Use the REST API for edits:
`gh pr edit` fails on this repo with a Projects (classic) GraphQL error, e.g.

```sh
gh api -X PATCH repos/mennotech/provision/pulls/<n> -F body=@body.md -f title="..."
```

**Requesting a Copilot review.** `gh pr edit --add-reviewer @copilot` fails for the
same reason, and the REST `requested_reviewers` call returned success without
registering a request (PR #2). Use the GraphQL `requestReviews` mutation with
Copilot's bot ID:

```sh
PR=<n>
PRID=$(gh api repos/mennotech/provision/pulls/$PR --jq .node_id)
gh api graphql -f query='mutation($p:ID!,$b:ID!){requestReviews(input:{pullRequestId:$p,botIds:[$b],union:true}){pullRequest{number}}}' \
  -f p="$PRID" -f b=BOT_kgDOCnlnWA
```

`BOT_kgDOCnlnWA` is `copilot-pull-request-reviewer`. Verify it registered:

```sh
gh api --paginate repos/mennotech/provision/issues/$PR/timeline \
  --jq '.[]|select(.event=="review_requested")|.requested_reviewer.login'
```

The review arrives within a few minutes. Read it and its threads with:

```sh
gh api graphql -f query='query{repository(owner:"mennotech",name:"provision"){pullRequest(number:'$PR'){reviewThreads(first:50){nodes{id isResolved path line comments(first:5){nodes{body}}}}}}}'
```

Fix what is valid, push, reply on each thread, then resolve it with the
`resolveReviewThread` mutation. `main` requires conversations to be resolved.
