#!/usr/bin/env bash
# cockpit role, install phase.
#
#   MT_COCKPIT_ADMIN_HASH   crypted password for the "mt-cockpit" user
#                           (mkpasswd -m yescrypt)
#
# Cockpit refuses root logins by default (/etc/cockpit/disallowed-users) and
# does not use SSH keys, so it needs a local user with a password. That user is
# created only by this role, and SSH password logins stay disabled (see
# install.d/30-access.sh).
set -eu
# shellcheck source=../../lib/common.sh
. "$MT_PROVISION_ROOT/lib/common.sh"

systemctl enable cockpit.socket

if [[ -z ${MT_COCKPIT_ADMIN_HASH:-} ]]; then
    mt_log "cockpit: WARNING MT_COCKPIT_ADMIN_HASH not set; nobody can log in (root is disallowed)"
    exit 0
fi

if ! id mt-cockpit >/dev/null 2>&1; then
    useradd --create-home --shell /bin/bash --comment "Mennotech Cockpit admin" mt-cockpit
fi
usermod --password "$MT_COCKPIT_ADMIN_HASH" mt-cockpit
usermod -aG sudo mt-cockpit
mt_log "cockpit: enabled, login as mt-cockpit on port 9090"
