#!/usr/bin/env bash
# Install the packages for every active role (base, MT_ROLES, MT_ROLES_<PLATFORM>):
# debian/roles/<role>/common.list plus <platform>.list (vm or baremetal).
# One package per line, # for comments; a missing list is skipped.
set -eu
# shellcheck source=../lib/common.sh
. "$(dirname "$0")/../lib/common.sh"

case $MT_PLATFORM in
    vm|baremetal) ;;
    *) mt_log "packages: unknown platform $MT_PLATFORM"; exit 1 ;;
esac

packages=()
for role in ${MT_ACTIVE_ROLES:-base}; do
    for list in common "$MT_PLATFORM"; do
        file=$MT_PROVISION_ROOT/roles/$role/$list.list
        [[ -r $file ]] || continue
        while read -r pkg _ || [[ -n $pkg ]]; do
            [[ -z $pkg || $pkg == \#* ]] && continue
            packages+=("$pkg")
        done < "$file"
    done
done

if [[ ${#packages[@]} -eq 0 ]]; then
    mt_log "packages: nothing to install"
    exit 0
fi

mt_log "packages: installing ${packages[*]}"
apt-get update || mt_log "packages: apt-get update reported errors (e.g. the installer's CD source), continuing"
mt_apt_install "${packages[@]}"
