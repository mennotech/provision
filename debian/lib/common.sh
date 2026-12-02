# shellcheck shell=bash
# Shared helpers, sourced by provision.sh and every module.

MT_ENV_FILE=${MT_ENV_FILE:-/etc/mennotech/provision.env}
MT_LOG_FILE=${MT_LOG_FILE:-/var/log/mennotech-provision.log}

mt_log() {
    printf '%s %s\n' "$(date -u +%FT%TZ)" "$*" | tee -a "$MT_LOG_FILE" >&2
}

# Site-specific values (tokens, keys) live in this file, written by the preseed.
# They are deliberately not in the repository.
mt_load_env() {
    if [[ -r $MT_ENV_FILE ]]; then
        set -a
        # shellcheck disable=SC1090
        . "$MT_ENV_FILE"
        set +a
    fi
}

# MT_PLATFORM=vm|baremetal. Honour an explicit override, otherwise detect.
mt_detect_platform() {
    if [[ ${MT_PLATFORM:-} == vm || ${MT_PLATFORM:-} == baremetal ]]; then
        return
    fi
    local virt
    virt=$(systemd-detect-virt --vm 2>/dev/null || true)
    if [[ -z $virt || $virt == none ]]; then
        MT_PLATFORM=baremetal
    else
        MT_PLATFORM=vm
    fi
}

# mt_var NAME: value of MT_<NAME>_<PLATFORM> if set, else MT_<NAME>.
# e.g. MT_NINJA_URL_VM overrides MT_NINJA_URL on virtual machines.
mt_var() {
    local plat_var="MT_${1}_${MT_PLATFORM^^}" plain_var="MT_${1}"
    printf '%s' "${!plat_var:-${!plain_var:-}}"
}

# Work out which roles apply: "base" always, then MT_ROLES (space separated),
# then MT_ROLES_<PLATFORM>. Sets MT_ACTIVE_ROLES. An unknown role is logged and
# skipped, and the function returns 1 so the caller can flag the run as failed.
mt_resolve_roles() {
    local plat_var="MT_ROLES_${MT_PLATFORM^^}" role rc=0
    MT_ACTIVE_ROLES=base
    for role in ${MT_ROLES:-} ${!plat_var:-}; do
        if [[ ! $role =~ ^[a-z0-9][a-z0-9-]*$ || ! -d $MT_PROVISION_ROOT/roles/$role ]]; then
            mt_log "ERROR: unknown role '$role' (see debian/roles/), skipping"
            rc=1
        elif [[ " $MT_ACTIVE_ROLES " != *" $role "* ]]; then
            MT_ACTIVE_ROLES+=" $role"
        fi
    done
    return $rc
}

# mt_run_role_scripts install|firstboot: run roles/<role>/<phase>.sh for each
# active role that has one. Runs them all and fails if any failed.
mt_run_role_scripts() {
    local phase=$1 role script rc=0
    for role in ${MT_ACTIVE_ROLES:-base}; do
        script=$MT_PROVISION_ROOT/roles/$role/$phase.sh
        [[ -f $script ]] || continue
        mt_log "role $role: $phase.sh"
        if ! MT_ROLE_NAME=$role MT_ROLE_DIR=$MT_PROVISION_ROOT/roles/$role bash "$script"; then
            mt_log "ERROR: role $role $phase.sh failed"
            rc=1
        fi
    done
    return $rc
}

mt_apt_install() {
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "$@"
}

# Interface carrying the default route (the one the installer used), falling
# back to the first physical NIC.
mt_primary_iface() {
    local iface
    iface=$(awk '$2 == "00000000" && $1 != "Iface" { print $1; exit }' /proc/net/route)
    if [[ -z $iface ]]; then
        for path in /sys/class/net/*; do
            if [[ -e $path/device ]]; then
                iface=$(basename "$path")
                break
            fi
        done
    fi
    printf '%s' "$iface"
}
