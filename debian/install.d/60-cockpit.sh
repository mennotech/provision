#!/usr/bin/env bash
# Optional Cockpit web console. Off by default; intended for bare-metal hosts
# that run VMs. Enable per role in provision.env:
#
#   MT_COCKPIT_BAREMETAL=yes      (or MT_COCKPIT=yes for every role)
#   MT_COCKPIT_ADMIN_HASH='$y$...' crypted password for the "mt-cockpit" user
#
# Cockpit refuses root logins by default (/etc/cockpit/disallowed-users) and
# does not use SSH keys, so it needs a local user with a password. That user is
# created only here, and SSH password logins stay disabled (see 30-access.sh).
# Generate the hash with: mkpasswd -m yescrypt
set -eu
# shellcheck source=../lib/common.sh
. "$(dirname "$0")/../lib/common.sh"

if [[ $(mt_var COCKPIT) != yes ]]; then
    mt_log "cockpit: not enabled for role $MT_ROLE, skipping"
    exit 0
fi

mt_log "cockpit: installing"
apt-get update
# cockpit-machines manages libvirt VMs; libvirt itself comes from 40-packages.sh on bare metal.
mt_apt_install cockpit cockpit-machines
systemctl enable cockpit.socket

if [[ -z ${MT_COCKPIT_ADMIN_HASH:-} ]]; then
    mt_log "cockpit: WARNING MT_COCKPIT_ADMIN_HASH not set; nobody can log in (root is disallowed)"
    exit 0
fi

if ! id mt-cockpit >/dev/null 2>&1; then
    useradd --create-home --shell /bin/bash --comment "Mennotech Cockpit admin" mt-cockpit
fi
usermod --password "$MT_COCKPIT_ADMIN_HASH" mt-cockpit
mt_apt_install sudo
usermod -aG sudo mt-cockpit
mt_log "cockpit: enabled, login as mt-cockpit on port 9090"
