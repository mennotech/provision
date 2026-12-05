#!/usr/bin/env bash
# Make sure the installed system brings its NIC up.
#
# Under iVentoy the installer's NIC is configured by the initrd, so d-i's netcfg
# never completes and the target is left with a loopback-only
# /etc/network/interfaces (see debian/README.md). Write a DHCP stanza ourselves
# when nothing else is configured. Under real netboot netcfg completes and this
# is a no-op.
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
