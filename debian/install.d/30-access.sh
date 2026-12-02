#!/usr/bin/env bash
# Authorise the provisioning public key(s) for root:
#   - debian/files/authorized_keys (public keys committed to this repo)
#   - MT_SSH_KEY, an optional extra key from provision.env
set -eu
# shellcheck source=../lib/common.sh
. "$(dirname "$0")/../lib/common.sh"

install -d -m 700 -o root -g root /root/.ssh
touch /root/.ssh/authorized_keys

add_key() {
    grep -qxF "$1" /root/.ssh/authorized_keys || echo "$1" >> /root/.ssh/authorized_keys
}

while IFS= read -r key; do
    [[ -z $key || $key == \#* ]] && continue
    add_key "$key"
done < "$MT_PROVISION_ROOT/files/authorized_keys"

[[ -n ${MT_SSH_KEY:-} ]] && add_key "$MT_SSH_KEY"

chown root:root /root/.ssh/authorized_keys
chmod 600 /root/.ssh/authorized_keys
mt_log "access: root authorized_keys updated"

# Key-only SSH. Never lock out: only harden when a key is actually installed.
if ! grep -qE '^(ssh|ecdsa|sk)-' /root/.ssh/authorized_keys; then
    mt_log "access: no keys installed, leaving sshd password settings alone"
    exit 0
fi

dropin=/etc/ssh/sshd_config.d/10-mennotech.conf
install -d /etc/ssh/sshd_config.d
cat > "$dropin" <<EOF
# Managed by mennotech provisioning
PermitRootLogin prohibit-password
PasswordAuthentication no
KbdInteractiveAuthentication no
EOF

if command -v sshd >/dev/null; then
    # The privilege-separation dir is normally created by ssh.service, which
    # hasn't run in the installer chroot; without it sshd -t fails on valid config.
    install -d -m 755 /run/sshd
    if ! sshd -t; then
        rm -f "$dropin"
        mt_log "access: sshd config test failed, removed $dropin"
        exit 1
    fi
fi
mt_log "access: sshd set to key-only"
