#!/usr/bin/env bash
# Role-specific packages. Add to the arrays below to extend a role.
set -eu
# shellcheck source=../lib/common.sh
. "$(dirname "$0")/../lib/common.sh"

common=(curl ca-certificates)
vm=(qemu-guest-agent)
baremetal=(smartmontools nvme-cli lm-sensors libvirt-daemon-system libvirt-clients qemu-system-x86 qemu-utils ovmf swtpm swtpm-tools nfs-common)

case $MT_ROLE in
    vm) packages=("${common[@]}" "${vm[@]}") ;;
    baremetal) packages=("${common[@]}" "${baremetal[@]}") ;;
    *) mt_log "packages: unknown role $MT_ROLE"; exit 1 ;;
esac

mt_log "packages: installing ${packages[*]}"
apt-get update || mt_log "packages: apt-get update reported errors (e.g. the installer's CD source), continuing"
mt_apt_install "${packages[@]}"

# The packaged "default" NAT network is defined but not autostarted. Do this by
# symlink since libvirtd isn't running in the installer chroot.
if [[ $MT_ROLE == baremetal && -e /etc/libvirt/qemu/networks/default.xml ]]; then
    install -d /etc/libvirt/qemu/networks/autostart
    ln -sf ../default.xml /etc/libvirt/qemu/networks/autostart/default.xml
    mt_log "packages: libvirt default network set to autostart"
fi
