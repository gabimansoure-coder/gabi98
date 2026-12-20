#!/bin/bash
# Build the Gabi98 disk image.
# Usage: build-image.sh OUTDIR   (root, Linux x86_64; env IMAGE_NAME)
# Produces OUTDIR/$IMAGE_NAME.img.xz, its .sha256 and OUTDIR/manifest.txt.
set -euo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO=$(cd "$HERE/.." && pwd)
# shellcheck source=build/lib.sh
. "$HERE/lib.sh"

IMG_SIZE=17G
ROOT_SIZE=16GiB
ESP_SIZE=512MiB
HOME_SIZE=256MiB
SUITE=trixie
MIRROR=http://deb.debian.org/debian
COMPONENTS=main,contrib,non-free-firmware
FORBIDDEN='win9[58]|windows|microsoft|msft|w95|branding_w95'

IMAGE_NAME=${IMAGE_NAME:-gabi98-$(date -u +%F)}
OUTDIR=
WORK=
IMG=

# All package names from config/packages/*.txt, comma separated.
packages() {
  sed -e 's/#.*//' -e 's/[[:space:]]//g' "$REPO"/config/packages/*.txt | grep -v '^$' | paste -sd, -
}

# The container has no udev: create missing partition nodes and the
# /dev/disk/by-uuid link of the root filesystem (grub-mkconfig only writes
# root=UUID= when that link exists).
ensure_dev_nodes() {
  local name=${LOOPDEV#/dev/} p part n uuid
  for n in $(seq 1 50); do
    [ -e "/sys/block/$name/${name}p4" ] && break
    [ "$n" -lt 50 ] || die "kernel did not create partitions of $LOOPDEV"
    sleep 0.2
  done
  for p in /sys/block/"$name"/"$name"p*; do
    part=/dev/$(basename "$p")
    if [ ! -b "$part" ]; then
      mknod "$part" b "$(cut -d: -f1 "$p/dev")" "$(cut -d: -f2 "$p/dev")"
      log "created $part"
    fi
  done
  if [ "${1:-}" = uuid ]; then
    uuid=$(blkid -s UUID -o value "${LOOPDEV}p3")
    [ -n "$uuid" ] || die "no UUID on ${LOOPDEV}p3"
    mkdir -p /dev/disk/by-uuid
    ln -sfn "../../${LOOPDEV#/dev/}p3" "/dev/disk/by-uuid/$uuid"
    log "root UUID $uuid"
  fi
}

make_image() {
  log "image $IMG ($IMG_SIZE, sparse)"
  rm -f "$IMG"
  truncate -s "$IMG_SIZE" "$IMG"
  sgdisk -n1:0:+1MiB -t1:ef02 \
         -n2:0:+"$ESP_SIZE" -t2:ef00 -c2:GABI98-EFI \
         -n3:0:+"$ROOT_SIZE" -t3:8300 -c3:GABI98 \
         -n4:0:+"$HOME_SIZE" -t4:8300 -c4:GABI98-HOME "$IMG"
  LOOPDEV=$(losetup -fP --show "$IMG")
  log "attached $LOOPDEV"
  ensure_dev_nodes
}

make_filesystems() {
  log "filesystems"
  mkfs.vfat -F32 -n GABI98-EFI "${LOOPDEV}p2"
  mkfs.ext4 -q -L GABI98 -E lazy_itable_init=0,lazy_journal_init=0 "${LOOPDEV}p3"
  mkfs.ext4 -q -L GABI98-HOME "${LOOPDEV}p4"
  ensure_dev_nodes uuid
  ROOT=$WORK/root
  mkdir -p "$ROOT"
  mount "${LOOPDEV}p3" "$ROOT"
}

# mmdebstrap wants an empty target (lost+found allowed), so the ESP and /home
# are mounted after it.
bootstrap() {
  log "mmdebstrap $SUITE"
  mmdebstrap --variant=minbase --components="$COMPONENTS" --include="$(packages)" \
    --aptopt='Acquire::Retries "3"' --aptopt='Apt::Install-Recommends "true"' \
    "$SUITE" "$ROOT" "$MIRROR"
  mkdir -p "$ROOT/boot/efi" "$ROOT/home"
  mount "${LOOPDEV}p2" "$ROOT/boot/efi"
  mount "${LOOPDEV}p4" "$ROOT/home"
}

apply_overlay() {
  log "overlay"
  cp -a --no-preserve=ownership "$REPO/config/overlay/." "$ROOT"/
  install -m0755 "$REPO/build/firstboot.sh" "$ROOT/usr/local/sbin/gabi98-firstboot"
}

# Chicago95 goes into a staging DESTDIR first: install-chicago95.sh deletes
# every forbidden-looking path under its DESTDIR, which must not be the whole
# root filesystem. Then files from Debian packages with forbidden names in the
# artwork directories are removed (Global Constraints) and listed.
install_assets() {
  local stage=$WORK/chicago95 d
  log "assets"
  python3 "$REPO/build/render-assets.py" "$WORK/assets"
  install -m0644 -t "$ROOT/usr/share/plymouth/themes/gabi98/" "$WORK"/assets/plymouth/*.png
  mkdir -p "$ROOT/usr/share/sounds"
  cp -r "$WORK/assets/sounds/gabi98" "$ROOT/usr/share/sounds/gabi98"
  bash "$REPO/build/install-chicago95.sh" "$stage" "$WORK/assets"
  cp -a "$stage/." "$ROOT"/
  for d in usr/share/themes usr/share/icons usr/share/plymouth usr/share/sounds \
           usr/share/backgrounds usr/share/gabi98 etc/skel; do
    if [ -e "$ROOT/$d" ]; then
      find "$ROOT/$d" -depth -regextype posix-extended -iregex ".*($FORBIDDEN)[^/]*" -print -exec rm -rf {} +
    fi
  done
}

write_fstab() {
  log "fstab"
  cat > "$ROOT/etc/fstab" <<'FSTAB'
LABEL=GABI98 / ext4 noatime,commit=60,errors=remount-ro 0 1
LABEL=GABI98-HOME /home ext4 noatime,commit=60 0 2
LABEL=GABI98-EFI /boot/efi vfat umask=0077 0 1
FSTAB
}

configure_chroot() {
  log "chroot configure"
  install -m0755 "$REPO/build/chroot-configure.sh" "$ROOT/tmp/"
  mount_chroot "$ROOT"
  run_chroot "$ROOT" /tmp/chroot-configure.sh "$LOOPDEV"
  umount_chroot "$ROOT"
  rm "$ROOT/tmp/chroot-configure.sh"
}

finish() {
  log "manifest"
  COLUMNS=200 dpkg --root="$ROOT" -l > "$OUTDIR/manifest.txt"
  # Freed blocks (downloaded .debs, apt lists) still hold data; discard punches
  # them back into holes of the sparse file so xz sees zeros.
  log "trim"
  fstrim -v "$ROOT/home"
  fstrim -v "$ROOT/boot/efi"
  fstrim -v "$ROOT"
  umount "$ROOT/home" "$ROOT/boot/efi" "$ROOT"
  ROOT=
  losetup -d "$LOOPDEV"
  LOOPDEV=
  log "compress"
  xz -T0 -6 -c "$IMG" > "$OUTDIR/$IMAGE_NAME.img.xz"
  (cd "$OUTDIR" && sha256sum "$IMAGE_NAME.img.xz" > "$IMAGE_NAME.img.xz.sha256")
  rm -rf "$WORK"
  log "done: $OUTDIR/$IMAGE_NAME.img.xz ($(du -h "$OUTDIR/$IMAGE_NAME.img.xz" | cut -f1))"
}

main() {
  [ $# -eq 1 ] || die "usage: $0 OUTDIR"
  require_root
  [ "$(uname -m)" = x86_64 ] || die "x86_64 only"
  OUTDIR=$(mkdir -p "$1" && cd "$1" && pwd)
  WORK=$OUTDIR/work
  rm -rf "$WORK"
  mkdir -p "$WORK"
  IMG=$WORK/$IMAGE_NAME.img
  make_image
  make_filesystems
  bootstrap
  apply_overlay
  install_assets
  write_fstab
  configure_chroot
  finish
}

main "$@"
