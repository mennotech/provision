#!/usr/bin/env bash
# Download Debian's signed netboot chain and installer for the PXE server.
#
# Fills, under $MT_PXE_ROOT (default /srv/provision):
#   tftp/debian-installer/amd64/bootnetx64.efi   shim (Microsoft-signed)
#   tftp/debian-installer/amd64/grubx64.efi      GRUB (Debian-signed)
#   images/<MT_PXE_IMAGE>/linux                  installer kernel (Debian-signed)
#   images/<MT_PXE_IMAGE>/initrd.gz              installer initrd
#   images/<MT_PXE_IMAGE>/firmware.cpio.gz       non-free firmware for the installer
#
# boot.cfg and preseed.cfg in the image directory are left alone.
#
# netboot.tar.gz is checked against SHA256SUMS, whose hash is taken from the
# suite's Release file after verifying Release.gpg with the Debian archive
# keyring (sqv or gpgv). firmware.cpio.gz is checked against the cdimage
# SHA256SUMS over HTTPS only (its signing key is not in the archive keyring).
#
# Files are replaced atomically and only when they changed, so the script is
# safe to re-run, e.g. after every Debian point release. Run as root.
#
# Settings (environment):
#   MT_PXE_ROOT          storage root (default /srv/provision)
#   MT_PXE_IMAGE         image directory below images/ (default Debian/13)
#   MT_PXE_SUITE         Debian suite (default trixie)
#   MT_PXE_MIRROR        Debian mirror (default https://deb.debian.org/debian)
#   MT_PXE_FIRMWARE_URL  firmware directory (default https://cdimage.debian.org/cdimage/firmware/$MT_PXE_SUITE/current)
#   MT_PXE_KEYRING       archive keyring (default /usr/share/keyrings/debian-archive-keyring.pgp, or .gpg)
set -eu
set -o pipefail

root=${MT_PXE_ROOT:-/srv/provision}
image=${MT_PXE_IMAGE:-Debian/13}
suite=${MT_PXE_SUITE:-trixie}
mirror=${MT_PXE_MIRROR:-https://deb.debian.org/debian}
fw_url=${MT_PXE_FIRMWARE_URL:-https://cdimage.debian.org/cdimage/firmware/$suite/current}
keyring=${MT_PXE_KEYRING:-}

log() { printf 'fetch-debian: %s\n' "$*" >&2; }
die() { log "error: $*"; exit 1; }

case $image in
    /* | *..* | '') die "MT_PXE_IMAGE must be a relative path without '..': $image" ;;
esac

if [ -z "$keyring" ]; then
    for k in /usr/share/keyrings/debian-archive-keyring.pgp /usr/share/keyrings/debian-archive-keyring.gpg; do
        if [ -r "$k" ]; then keyring=$k; break; fi
    done
fi
[ -n "$keyring" ] && [ -r "$keyring" ] || die "no Debian archive keyring found; install debian-archive-keyring or set MT_PXE_KEYRING"

if command -v sqv >/dev/null 2>&1; then
    verify() { sqv --keyring "$keyring" "$1" "$2" >/dev/null; }
elif command -v gpgv >/dev/null 2>&1; then
    verify() { gpgv --keyring "$keyring" "$1" "$2" 2>/dev/null; }
else
    die "neither sqv nor gpgv is installed"
fi
command -v curl >/dev/null 2>&1 || die "curl is not installed"

tmp=$(mktemp -d)
staged=()
trap 'rm -rf "$tmp"; rm -f "${staged[@]}"' EXIT

fetch() { curl -fsSL --retry 3 -o "$2" "$1" || die "download failed: $1"; }

# check_sum FILE SUMSFILE NAME: FILE must match NAME's entry in SUMSFILE.
check_sum() {
    local want got
    want=$(awk -v n="$3" '$2 == n { print $1; exit }' "$2")
    [ -n "$want" ] || die "$3 is not listed in $(basename "$2")"
    got=$(sha256sum "$1" | cut -d' ' -f1)
    [ "$want" = "$got" ] || die "checksum mismatch for $3 (expected $want, got $got)"
}

d_i=main/installer-amd64/current/images
log "verifying $mirror/dists/$suite/Release"
fetch "$mirror/dists/$suite/Release" "$tmp/Release"
fetch "$mirror/dists/$suite/Release.gpg" "$tmp/Release.gpg"
verify "$tmp/Release.gpg" "$tmp/Release" || die "Release signature does not verify against $keyring"

# The SHA256 section of Release lists " <hash> <size> <path>".
awk '/^SHA256:/ { s = 1; next } /^[^ ]/ { s = 0 } s { print $1 "  " $3 }' "$tmp/Release" > "$tmp/Release.sha256"
fetch "$mirror/dists/$suite/$d_i/SHA256SUMS" "$tmp/SHA256SUMS"
check_sum "$tmp/SHA256SUMS" "$tmp/Release.sha256" "$d_i/SHA256SUMS"

log "downloading netboot.tar.gz"
fetch "$mirror/dists/$suite/$d_i/netboot/netboot.tar.gz" "$tmp/netboot.tar.gz"
check_sum "$tmp/netboot.tar.gz" "$tmp/SHA256SUMS" ./netboot/netboot.tar.gz

log "downloading firmware.cpio.gz"
fetch "$fw_url/SHA256SUMS" "$tmp/firmware.SHA256SUMS"
fetch "$fw_url/firmware.cpio.gz" "$tmp/firmware.cpio.gz"
check_sum "$tmp/firmware.cpio.gz" "$tmp/firmware.SHA256SUMS" firmware.cpio.gz

mkdir "$tmp/x"
a=./debian-installer/amd64
tar -xzf "$tmp/netboot.tar.gz" -C "$tmp/x" "$a/bootnetx64.efi" "$a/grubx64.efi" "$a/linux" "$a/initrd.gz" \
    || die "netboot.tar.gz does not contain the expected files"

# install_file SRC DESTDIR: atomic replace, skipped when unchanged.
changed=0
install_file() {
    local dest=$2/${1##*/} stage
    if [ -f "$dest" ] && cmp -s "$1" "$dest"; then
        log "unchanged: $dest"
        return
    fi
    install -d -m 0755 "$2"
    # A staging file unique to this run, so overlapping runs don't publish each other's copies.
    stage=$(mktemp "$dest.XXXXXX")
    staged+=("$stage")
    install -m 0644 "$1" "$stage"
    mv -f "$stage" "$dest"
    log "updated:   $dest"
    changed=1
}

tftp_dir=$root/tftp/debian-installer/amd64
img_dir=$root/images/$image
install_file "$tmp/x/$a/bootnetx64.efi" "$tftp_dir"
install_file "$tmp/x/$a/grubx64.efi" "$tftp_dir"
install_file "$tmp/x/$a/linux" "$img_dir"
install_file "$tmp/x/$a/initrd.gz" "$img_dir"
install_file "$tmp/firmware.cpio.gz" "$img_dir"

[ -f "$img_dir/boot.cfg" ] || log "note: $img_dir/boot.cfg is missing, so the menu won't list this image (see pxe/examples/images/)"
[ -f "$img_dir/preseed.cfg" ] || log "note: $img_dir/preseed.cfg is missing (copy debian/preseed/debian-13.cfg and fill in the REPLACE_ME values)"
if [ "$changed" = 1 ]; then log "done (files updated)"; else log "done (already current)"; fi
