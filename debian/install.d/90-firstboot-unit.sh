#!/usr/bin/env bash
# Install the first-boot unit that runs `provision.sh firstboot`.
set -eu
# shellcheck source=../lib/common.sh
. "$(dirname "$0")/../lib/common.sh"

install -m 644 "$MT_PROVISION_ROOT/files/mennotech-firstboot.service" /etc/systemd/system/mennotech-firstboot.service
systemctl enable mennotech-firstboot.service
mt_log "firstboot: unit enabled"
