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

# MT_ROLE=vm|baremetal. Honour an explicit override, otherwise detect.
mt_detect_role() {
    if [[ ${MT_ROLE:-} == vm || ${MT_ROLE:-} == baremetal ]]; then
        return
    fi
    local virt
    virt=$(systemd-detect-virt --vm 2>/dev/null || true)
    if [[ -z $virt || $virt == none ]]; then
        MT_ROLE=baremetal
    else
        MT_ROLE=vm
    fi
}

# mt_var NAME: value of MT_<NAME>_<ROLE> if set, else MT_<NAME>.
# e.g. MT_NINJA_URL_VM overrides MT_NINJA_URL on virtual machines.
mt_var() {
    local role_var="MT_${1}_${MT_ROLE^^}" plain_var="MT_${1}"
    printf '%s' "${!role_var:-${!plain_var:-}}"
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
