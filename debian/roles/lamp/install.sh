#!/usr/bin/env bash
# lamp role, install phase (installer chroot: services can't start here).
set -eu
# shellcheck source=../../lib/common.sh
. "$MT_PROVISION_ROOT/lib/common.sh"

a2enmod rewrite headers >/dev/null

# Apache: conf-enabled is read in name order and Debian's security.conf sets
# ServerTokens OS, so this file is named to load after it.
cat > /etc/apache2/conf-available/zz-mennotech-hardening.conf <<'EOF'
# Managed by mennotech provisioning
ServerTokens Prod
ServerSignature Off
TraceEnable Off

# No directory listings unless a site opts back in with "Options +Indexes".
<Directory /var/www/>
    Options -Indexes
</Directory>
EOF
a2enconf zz-mennotech-hardening >/dev/null

# PHP: an ini with a late priority in each installed version's mods-available
# (Debian keeps these per version), enabled for every SAPI (apache2, cli, ...).
for mods in /etc/php/*/mods-available; do
    [[ -d $mods ]] || continue
    cat > "$mods/mennotech.ini" <<'EOF'
; Managed by mennotech provisioning
; priority=99
expose_php = Off
display_errors = Off
display_startup_errors = Off
log_errors = On
allow_url_include = Off
session.cookie_httponly = 1
session.use_strict_mode = 1
EOF
done
phpenmod -v ALL -s ALL mennotech

systemctl enable apache2.service mariadb.service
mt_log "lamp: apache modules rewrite+headers enabled, apache and php hardened, services enabled"
