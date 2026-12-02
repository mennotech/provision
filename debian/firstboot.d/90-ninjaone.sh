#!/usr/bin/env bash
# Install the NinjaOne agent.
#
# MT_NINJA_URL           installer download URL (.deb) for the org/location
# MT_NINJA_URL_<ROLE>    optional per-role override (VM / BAREMETAL)
#
# Runs at first boot rather than in the installer chroot because the agent
# registers itself and starts a service on install.
set -eu
# shellcheck source=../lib/common.sh
. "$(dirname "$0")/../lib/common.sh"

url=$(mt_var NINJA_URL)
if [[ -z $url ]]; then
    mt_log "ninjaone: no MT_NINJA_URL configured, skipping"
    exit 0
fi

marker=/var/lib/mennotech/ninjaone.done
if [[ -e $marker ]]; then
    mt_log "ninjaone: agent already installed"
    exit 0
fi

# The installer URL embeds the registration token; keep it out of the log.
pkg=$(mktemp /var/tmp/ninjaone.XXXXXX.deb)
trap 'rm -f "$pkg"' EXIT

mt_log "ninjaone: downloading agent"
curl -fsSL --retry 10 --retry-delay 15 --retry-connrefused -o "$pkg" "$url"

mt_log "ninjaone: installing agent"
DEBIAN_FRONTEND=noninteractive apt-get install -y "$pkg"

# apt-get succeeded, so the package is fully configured. The marker, not the
# presence of /opt/NinjaRMMAgent, is what stops retries: a failed postinst can
# leave that directory behind.
[[ -d /opt/NinjaRMMAgent ]] || { mt_log "ninjaone: install finished but /opt/NinjaRMMAgent missing"; exit 1; }
date -u +%FT%TZ > "$marker"
mt_log "ninjaone: agent installed"
