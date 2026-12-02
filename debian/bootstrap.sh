#!/bin/sh
# Entry point for the preseed late_command. Runs inside the target chroot
# (in-target) with the installer's network still up.
#
#   in-target sh -c 'curl -fsSL https://raw.githubusercontent.com/mennotech/provision/main/debian/bootstrap.sh | sh'
#
# It fetches this repository to /opt/mennotech/provision and runs the install
# phase. It never exits non-zero: a failing late_command stalls an unattended
# install, so problems are logged to /var/log/mennotech-provision.log instead.

MT_ENV_FILE=/etc/mennotech/provision.env
MT_DIR=/opt/mennotech/provision
LOG=/var/log/mennotech-provision.log

# shellcheck disable=SC1090
[ -r "$MT_ENV_FILE" ] && . "$MT_ENV_FILE"
MT_REPO=${MT_REPO:-mennotech/provision}
MT_REF=${MT_REF:-main}

log() { printf '%s bootstrap: %s\n' "$(date -u +%FT%TZ)" "$*" | tee -a "$LOG" >&2; }

tmp=$(mktemp -d) || exit 0
trap 'rm -rf "$tmp"' EXIT

log "fetching $MT_REPO@$MT_REF"
if ! curl -fsSL --retry 5 --retry-delay 3 \
    "https://codeload.github.com/$MT_REPO/tar.gz/$MT_REF" -o "$tmp/repo.tar.gz"; then
    log "ERROR: download failed; nothing provisioned"
    exit 0
fi

rm -rf "$MT_DIR"
mkdir -p "$MT_DIR"
if ! tar -xzf "$tmp/repo.tar.gz" -C "$MT_DIR" --strip-components=1; then
    log "ERROR: extract failed; nothing provisioned"
    exit 0
fi

if ! bash "$MT_DIR/debian/provision.sh" install; then
    log "WARNING: install phase reported failures, see $LOG"
fi
exit 0
