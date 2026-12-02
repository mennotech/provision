#!/usr/bin/env bash
# base role, install phase (installer chroot).
set -eu
# shellcheck source=../../lib/common.sh
. "$MT_PROVISION_ROOT/lib/common.sh"

# The packaged libvirt "default" NAT network is defined but not autostarted. Do
# this by symlink since libvirtd isn't running in the installer chroot. The
# definition comes from libvirt-daemon-system (40-packages.sh); if it is missing
# that install failed, so fail here too and let first boot retry both.
if [[ $MT_PLATFORM == baremetal ]]; then
    if [[ ! -e /etc/libvirt/qemu/networks/default.xml ]]; then
        mt_log "base: libvirt default network definition missing (packages not installed?)"
        exit 1
    fi
    install -d /etc/libvirt/qemu/networks/autostart
    ln -sf ../default.xml /etc/libvirt/qemu/networks/autostart/default.xml
    mt_log "base: libvirt default network set to autostart"
fi
