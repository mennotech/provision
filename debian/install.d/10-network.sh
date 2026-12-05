#!/usr/bin/env bash
# Make sure the installed system brings its NIC up.
#
# Fallback for when d-i's netcfg didn't complete and left the target with a
# loopback-only /etc/network/interfaces: write a DHCP stanza for the primary
# NIC when nothing else is configured. Normally a no-op.
set -eu
# shellcheck source=../lib/common.sh
. "$(dirname "$0")/../lib/common.sh"

if grep -hE '^[[:space:]]*iface[[:space:]]+' /etc/network/interfaces.d/* /etc/network/interfaces 2>/dev/null \
    | grep -qvE 'iface[[:space:]]+lo[[:space:]]'; then
    mt_log "network: interface already configured, leaving as is"
    exit 0
fi

if [[ -d /etc/NetworkManager/system-connections ]] && compgen -G '/etc/NetworkManager/system-connections/*' >/dev/null; then
    mt_log "network: NetworkManager connections present, leaving as is"
    exit 0
fi

iface=$(mt_primary_iface)
if [[ -z $iface ]]; then
    mt_log "network: no physical interface found"
    exit 1
fi

mt_log "network: configuring $iface for DHCP"
cat >> /etc/network/interfaces <<EOF

# Added by mennotech provisioning
allow-hotplug $iface
iface $iface inet dhcp
EOF
