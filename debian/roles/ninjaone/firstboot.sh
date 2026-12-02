#!/usr/bin/env bash
# Install the NinjaOne agent.
#
# Preferred: the generic installer plus a registration token, exactly like
# NinjaOne's own Linux script (curl the generic .deb, then `TOKENID=... dpkg -i`).
#   MT_NINJA_TOKEN         token ID for the org/location (the UUID in the installer URL)
#   MT_NINJA_TOKEN_<PLATFORM>  optional per-platform override (VM / BAREMETAL)
#   MT_NINJA_GENERIC_URL   generic installer URL (default: the Canadian instance)
#
# Alternative: a pre-built per-location installer URL, no token needed.
#   MT_NINJA_URL, MT_NINJA_URL_<PLATFORM>
#
# ninjaone role, first boot (not the installer chroot) because the agent
# registers itself and starts a service on install.
set -eu
# shellcheck source=../../lib/common.sh
. "$MT_PROVISION_ROOT/lib/common.sh"

token=$(mt_var NINJA_TOKEN)
url=$(mt_var NINJA_URL)
generic_url=${MT_NINJA_GENERIC_URL:-https://ca.ninjarmm.com/ws/api/v2/generic-installer/NinjaOneAgent-x86_64.deb}

if [[ -z $token && -z $url ]]; then
    mt_log "ninjaone: no MT_NINJA_TOKEN or MT_NINJA_URL configured, skipping"
    exit 0
fi

marker=/var/lib/mennotech/ninjaone.done
if [[ -e $marker ]]; then
    mt_log "ninjaone: agent already installed"
    exit 0
fi

if [[ -n $token && $(uname -m) != x86_64 ]]; then
    # The generic installer is x86_64 only; a per-architecture URL takes over.
    if [[ -z $url ]]; then
        mt_log "ninjaone: the generic installer is x86_64 only; set MT_NINJA_URL for $(uname -m)"
        exit 1
    fi
    mt_log "ninjaone: generic installer is x86_64 only; using MT_NINJA_URL on $(uname -m)"
    token=
fi

# Neither the token nor a per-location URL (which embeds one) goes in the log.
pkg=$(mktemp /var/tmp/ninjaone.XXXXXX.deb)
trap 'rm -f "$pkg"' EXIT

if [[ -n $token ]]; then
    src=$generic_url
else
    src=$url
fi

mt_log "ninjaone: downloading agent"
curl -fsSL --retry 10 --retry-delay 15 --retry-connrefused -o "$pkg" "$src"

mt_log "ninjaone: installing agent"
export DEBIAN_FRONTEND=noninteractive
if [[ -n $token ]]; then
    # The package's postinst reads TOKENID to register the agent. dpkg -i, as in
    # NinjaOne's script; apt -f then pulls in any missing dependencies.
    if ! TOKENID=$token dpkg -i "$pkg"; then
        TOKENID=$token apt-get install -f -y
    fi
else
    apt-get install -y "$pkg"
fi

# The marker, not the presence of /opt/NinjaRMMAgent, is what stops retries: a
# failed postinst can leave that directory behind, so check the package state.
ninja_pkg=$(dpkg-deb -f "$pkg" Package)
if [[ $(dpkg-query -W -f='${db:Status-Status}' "$ninja_pkg" 2>/dev/null) != installed ]]; then
    mt_log "ninjaone: package $ninja_pkg is not fully installed"
    exit 1
fi
date -u +%FT%TZ > "$marker"
mt_log "ninjaone: agent installed"
