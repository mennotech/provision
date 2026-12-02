#!/usr/bin/env bash
# base role, install phase (installer chroot).
set -eu
# shellcheck source=../../lib/common.sh
. "$MT_PROVISION_ROOT/lib/common.sh"

# The packaged libvirt "default" NAT network is defined but not autostarted. Do
# this by symlink since libvirtd isn't running in the installer chroot.
if [[ $MT_PLATFORM == baremetal && -e /etc/libvirt/qemu/networks/default.xml ]]; then
    install -d /etc/libvirt/qemu/networks/autostart
    ln -sf ../default.xml /etc/libvirt/qemu/networks/autostart/default.xml
    mt_log "base: libvirt default network set to autostart"
fi
