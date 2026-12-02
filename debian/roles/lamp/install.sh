#!/usr/bin/env bash
# lamp role, install phase (installer chroot: services can't start here).
set -eu
# shellcheck source=../../lib/common.sh
. "$MT_PROVISION_ROOT/lib/common.sh"

a2enmod rewrite headers >/dev/null
systemctl enable apache2.service mariadb.service
mt_log "lamp: apache modules rewrite+headers enabled, services enabled"
