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

# mt_add_role ROLE [CHAIN]: append ROLE to MT_ACTIVE_ROLES after the roles it
# lists in roles/<role>/depends (space or newline separated, # comments). Returns
# 1 for an unknown role, a missing dependency or a dependency cycle; the roles
# that do exist are still added so one typo doesn't drop the rest.
mt_add_role() {
    local role=$1 chain=${2:-} dir dep deps rc=0
    dir=$MT_PROVISION_ROOT/roles/$role
    if [[ ! $role =~ ^[a-z0-9][a-z0-9-]*$ || ! -d $dir ]]; then
        mt_log "ERROR: unknown role '$role'${chain:+ (needed by${chain})}, skipping"
        return 1
    fi
    [[ " $MT_ACTIVE_ROLES " == *" $role "* ]] && return 0
    if [[ " $chain " == *" $role "* ]]; then
        mt_log "ERROR: role dependency cycle:${chain} $role"
        return 1
    fi
    if [[ -r $dir/depends ]]; then
        # Strip comments (whole-line and trailing) before splitting on whitespace.
        deps=$(sed 's/#.*//' "$dir/depends")
        for dep in $deps; do
            mt_add_role "$dep" "$chain $role" || rc=1
        done
    fi
    MT_ACTIVE_ROLES+=" $role"
    return $rc
}

# Work out which roles apply: "base" always, then MT_ROLES (space separated),
# then MT_ROLES_<PLATFORM>, each preceded by its dependencies. Sets
# MT_ACTIVE_ROLES in run order. Returns 1 if anything was wrong so the caller
# can flag the run as failed.
mt_resolve_roles() {
    local plat_var="MT_ROLES_${MT_PLATFORM^^}" role rc=0
    MT_ACTIVE_ROLES=
    for role in base ${MT_ROLES:-} ${!plat_var:-}; do
        mt_add_role "$role" || rc=1
    done
    MT_ACTIVE_ROLES=${MT_ACTIVE_ROLES# }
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
