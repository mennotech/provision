#!/usr/bin/env bash
# Replace placeholder hostnames. d-i leaves "localhost"/"unassigned-hostname"
# when netcfg did not run, which would make every machine look identical in
# NinjaOne.
#
# MT_HOSTNAME   explicit short hostname (optional)
# MT_DOMAIN     domain, default mennotech.net
set -eu
# shellcheck source=../lib/common.sh
. "$(dirname "$0")/../lib/common.sh"

current=$(cat /etc/hostname 2>/dev/null || true)
case $current in
    ""|localhost|unassigned-hostname|debian) ;;
    *)
        if [[ -z ${MT_HOSTNAME:-} ]]; then
            mt_log "hostname: keeping $current"
            exit 0
        fi
        ;;
esac

new=${MT_HOSTNAME:-}
if [[ -z $new ]]; then
    prefix=bm
    [[ $MT_PLATFORM == vm ]] && prefix=vm
    iface=$(mt_primary_iface)
    mac=$(tr -d ':' < "/sys/class/net/$iface/address" 2>/dev/null || true)
    new="mt-$prefix-${mac: -6}"
    [[ -z $mac ]] && new="mt-$prefix-$(tr -dc 'a-f0-9' < /dev/urandom | head -c 6)"
fi
new=${new,,}
domain=${MT_DOMAIN:-mennotech.net}

mt_log "hostname: setting $new.$domain"
echo "$new" > /etc/hostname
sed -i '/^127\.0\.1\.1[[:space:]]/d' /etc/hosts
sed -i "/^127\.0\.0\.1[[:space:]]/a 127.0.1.1\t$new.$domain $new" /etc/hosts

# Only meaningful on a running system, harmless failure in the chroot.
hostname "$new" 2>/dev/null || true
