#!/usr/bin/env bash
# lamp role, first boot: make sure the services are running.
# MariaDB's root account uses unix_socket auth on Debian, so it is not
# network-accessible with a password by default.
set -eu
# shellcheck source=../../lib/common.sh
. "$MT_PROVISION_ROOT/lib/common.sh"

systemctl enable --now apache2.service mariadb.service
for unit in apache2 mariadb; do
    systemctl is-active --quiet "$unit" || { mt_log "lamp: $unit is not running"; exit 1; }
done
mt_log "lamp: apache2 and mariadb running"
