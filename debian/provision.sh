#!/usr/bin/env bash
# Runs every module in debian/<phase>.d/ in order.
#
#   provision.sh install     during installation (chroot, network up, no running systemd)
#   provision.sh firstboot   on the first real boot (systemd unit, see files/)
#
# A failing module does not stop the others; the exit status is non-zero if
# any failed. The firstboot phase only marks itself done when all succeed, so
# the unit retries on the next boot otherwise.
set -u

phase=${1:-}
root=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

if [[ ! -d $root/$phase.d ]]; then
    echo "usage: $0 install|firstboot" >&2
    exit 2
fi

# shellcheck source=lib/common.sh
. "$root/lib/common.sh"
mt_load_env
mt_detect_role
export MT_ROLE MT_PROVISION_ROOT="$root" MT_PHASE="$phase"

mt_log "phase=$phase role=$MT_ROLE"

failed=0
for module in "$root/$phase.d"/*.sh; do
    name=$(basename "$module")
    mt_log "--> $name"
    if ! bash "$module"; then
        mt_log "ERROR: $name failed"
        failed=1
    fi
done

if [[ $phase == firstboot && $failed -eq 0 ]]; then
    install -d /var/lib/mennotech
    date -u +%FT%TZ > /var/lib/mennotech/firstboot.done
fi

mt_log "phase=$phase finished (failed=$failed)"
exit "$failed"
