#!/usr/bin/env bash
# Install the packages listed in debian/packages/common.list plus the role's
# list (vm.list or baremetal.list). One package per line, # for comments.
set -eu
# shellcheck source=../lib/common.sh
. "$(dirname "$0")/../lib/common.sh"

case $MT_ROLE in
    vm|baremetal) ;;
    *) mt_log "packages: unknown role $MT_ROLE"; exit 1 ;;
esac

packages=()
for list in common "$MT_ROLE"; do
    file=$MT_PROVISION_ROOT/packages/$list.list
    [[ -r $file ]] || { mt_log "packages: missing $file"; exit 1; }
    while read -r pkg _ || [[ -n $pkg ]]; do
        [[ -z $pkg || $pkg == \#* ]] && continue
        packages+=("$pkg")
    done < "$file"
done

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
