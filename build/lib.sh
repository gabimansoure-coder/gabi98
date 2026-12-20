#!/bin/bash
# Shared helpers for build-image.sh. Source it; it installs the EXIT trap.
# cleanup() tears down whatever the build left behind, using the globals
# ROOT (mounted root filesystem) and LOOPDEV (attached loop device).

ROOT=${ROOT:-}
LOOPDEV=${LOOPDEV:-}

log() { echo "== $(date -u +%T) $*"; }
die() { echo "build: $*" >&2; exit 1; }

require_root() {
  [ "$(id -u)" -eq 0 ] || die "must run as root"
}

# Bind the host's pseudo filesystems into ROOT for chroot use.
mount_chroot() {
  local root=$1 d
  for d in dev dev/pts proc sys run; do
    mkdir -p "$root/$d"
    mount --bind "/$d" "$root/$d"
  done
}

# Undo mount_chroot in reverse; fall back to a lazy forced unmount.
umount_chroot() {
  local root=$1 d
  for d in run sys proc dev/pts dev; do
    if mountpoint -q "$root/$d"; then
      umount "$root/$d" || umount -lf "$root/$d"
    fi
  done
}

# Run a command inside ROOT with a clean environment.
run_chroot() {
  local root=$1
  shift
  chroot "$root" /usr/bin/env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin LANG=C.UTF-8 \
    DEBIAN_FRONTEND=noninteractive "$@"
}

# Unmount everything under ROOT and detach LOOPDEV (EXIT trap; no-op once finished).
cleanup() {
  local status=$? m
  if [ -n "$ROOT" ] && [ -d "$ROOT" ]; then
    umount_chroot "$ROOT"
    for m in "$ROOT/home" "$ROOT/boot/efi" "$ROOT"; do
      if mountpoint -q "$m"; then
        umount "$m" || umount -lf "$m"
      fi
    done
  fi
  if [ -n "$LOOPDEV" ]; then
    losetup -d "$LOOPDEV" || echo "build: could not detach $LOOPDEV" >&2
  fi
  exit "$status"
}
trap cleanup EXIT
