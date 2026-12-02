#!/usr/bin/env bash
# Runs every module in debian/<phase>.d/ in order.
#
#   provision.sh install     during installation (chroot, network up, no running systemd)
#   provision.sh firstboot   on the first real boot (systemd unit, see files/)
#
# A failing module does not stop the others; the exit status is non-zero if
# any failed. Failed install modules are recorded and retried at the start of
# the firstboot phase. The firstboot phase only marks itself done when
# everything succeeds, so the unit retries on the next boot otherwise.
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
mt_detect_platform
export MT_PLATFORM MT_PROVISION_ROOT="$root" MT_PHASE="$phase"

state=/var/lib/mennotech
retry_file=$state/install-failed
install -d "$state"

failed=0
mt_resolve_roles || failed=1
export MT_ACTIVE_ROLES

mt_log "phase=$phase platform=$MT_PLATFORM roles=$MT_ACTIVE_ROLES"

# Settings replaced in 0.0.4; flag them rather than silently ignoring them.
for old in MT_ROLE MT_COCKPIT MT_COCKPIT_VM MT_COCKPIT_BAREMETAL; do
    [[ -n ${!old:-} ]] && mt_log "WARNING: $old is no longer used (see MT_PLATFORM and MT_ROLES)"
done

run_module() {
    local dir=$1 name=$2
    mt_log "--> $dir.d/$name"
    if bash "$root/$dir.d/$name"; then
        return 0
    fi
    mt_log "ERROR: $dir.d/$name failed"
    return 1
}

if [[ $phase == install ]]; then
    : > "$retry_file"
elif [[ -s $retry_file ]]; then
    mapfile -t pending < "$retry_file"
    : > "$retry_file"
    mt_log "retrying failed install modules: ${pending[*]}"
    for name in "${pending[@]}"; do
        if ! run_module install "$name"; then
            echo "$name" >> "$retry_file"
            failed=1
        fi
    done
fi

for module in "$root/$phase.d"/*.sh; do
    name=$(basename "$module")
    if ! run_module "$phase" "$name"; then
        failed=1
        [[ $phase == install ]] && echo "$name" >> "$retry_file"
    fi
done

if [[ $phase == firstboot && $failed -eq 0 ]]; then
    date -u +%FT%TZ > "$state/firstboot.done"
fi

mt_log "phase=$phase finished (failed=$failed)"
exit "$failed"
