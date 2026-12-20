#!/bin/bash
# First-boot job, installed on the image as /usr/local/sbin/gabi98-firstboot.
# Grows the /home partition (p4) to fill the stick, makes sure a machine-id
# exists, then disables its own service.
# GABI98_DRYRUN=1 prints the commands without running them.
# GABI98_ROOT_DEV overrides the detected root device.
set -euo pipefail

run() {
  echo "+ $*"
  if [ "${GABI98_DRYRUN:-0}" = "1" ]; then
    return 0
  fi
  "$@"
}

main() {
  local root_dev disk home_part
  root_dev=${GABI98_ROOT_DEV:-$(findmnt -no SOURCE /)}
  # Strip the partition suffix: sda3 -> sda, nvme0n1p3 -> nvme0n1, mmcblk0p3 -> mmcblk0.
  disk=${root_dev%"${root_dev##*[!0-9]}"}
  case "$disk" in
    *[0-9]p) disk=${disk%p} ;;
  esac
  case "$disk" in
    *[0-9]) home_part="${disk}p4" ;;
    *) home_part="${disk}4" ;;
  esac

  # growpart exits 1 for NOCHANGE, which is fine on a second run.
  run growpart "$disk" 4 || [ $? -eq 1 ]
  run resize2fs "$home_part"

  if [ ! -s /etc/machine-id ]; then
    run systemd-machine-id-setup
  fi

  run mkdir -p /var/lib/gabi98
  run touch /var/lib/gabi98/firstboot-done
  run systemctl disable gabi98-firstboot.service
}

main "$@"
