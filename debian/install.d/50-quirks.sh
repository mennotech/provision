#!/usr/bin/env bash
# Silence boot-time warnings from units that cannot work on these machines.
set -eu
# shellcheck source=../lib/common.sh
. "$(dirname "$0")/../lib/common.sh"

# Debian 13 (systemd 257): systemd-ssh-generator queries the local AF_VSOCK CID
# on every generator run. The guest has /dev/vsock (the vsock modules load) but
# the QEMU VM has no vhost-vsock device, so it logs "Failed to query local
# AF_VSOCK CID: Cannot assign requested address" and exits 1 each time.
# It only provides SSH over vsock/AF_UNIX, which we don't use; sshd is
# unaffected. Not needed on bare metal where it doesn't fail.
if [[ $MT_PLATFORM == vm ]]; then
    install -d /etc/systemd/system-generators
    ln -sf /dev/null /etc/systemd/system-generators/systemd-ssh-generator
    mt_log "quirks: masked systemd-ssh-generator (no AF_VSOCK device)"
fi

# nfs-common (pulled in by the standard task) starts blkmapd for pNFS block
# layouts, which fails with "open pipe file /run/rpc_pipefs/nfs/blocklayout
# failed". Only mask it when the unit exists; NFS mounts still work.
if [[ -e /usr/lib/systemd/system/nfs-blkmap.service || -e /lib/systemd/system/nfs-blkmap.service ]]; then
    systemctl mask nfs-blkmap.service
    mt_log "quirks: masked nfs-blkmap.service (pNFS block layout unused)"
fi
