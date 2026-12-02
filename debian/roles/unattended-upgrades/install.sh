#!/usr/bin/env bash
# unattended-upgrades role, install phase: apply Debian security updates
# automatically, never reboot on its own. Debian's default 50unattended-upgrades
# already limits origins to the stable and security archives.
set -eu
# shellcheck source=../../lib/common.sh
. "$MT_PROVISION_ROOT/lib/common.sh"

cat > /etc/apt/apt.conf.d/20auto-upgrades <<'EOF'
// Managed by mennotech provisioning
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
EOF

cat > /etc/apt/apt.conf.d/52mennotech-unattended-upgrades <<'EOF'
// Managed by mennotech provisioning: patch, but leave reboots to an operator.
Unattended-Upgrade::Automatic-Reboot "false";
Unattended-Upgrade::Remove-Unused-Dependencies "true";
EOF

mt_log "unattended-upgrades: automatic security updates enabled, no automatic reboot"
