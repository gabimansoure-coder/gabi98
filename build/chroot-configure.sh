#!/bin/bash
# Runs inside the image root (chroot) from build-image.sh.
# Usage: chroot-configure.sh LOOPDEV   (the whole-disk loop device, for BIOS GRUB)
set -euo pipefail

LOOPDEV=${1:?usage: chroot-configure.sh LOOPDEV}

log() { echo "== chroot: $*"; }
die() { echo "chroot-configure: $*" >&2; exit 1; }

configure_locale_time() {
  log "locale and time zone"
  locale-gen
  check_locales
  ln -sf /usr/share/zoneinfo/Asia/Jerusalem /etc/localtime
}

# Every uncommented entry of /etc/locale.gen must be in the archive
# (locale-gen skips an unknown locale and still exits 0).
check_locales() {
  local have name lang cs norm
  have=$(localedef --list-archive)
  while read -r name _; do
    lang=${name%%.*}
    cs=${name#*.}
    norm=$lang.$(tr -d '-' <<<"$cs" | tr '[:upper:]' '[:lower:]')
    grep -qx "$norm" <<<"$have" || die "locale $name was not generated"
    log "locale $norm generated"
  done < <(grep -Ev '^[[:space:]]*(#|$)' /etc/locale.gen)
}

create_user() {
  local groups=sudo,audio,video,netdev,plugdev,lpadmin,bluetooth,dialout,cdrom
  log "user gabi"
  if getent group scanner > /dev/null; then
    groups=$groups,scanner
  else
    log "no scanner group; gabi joins without it"
  fi
  useradd -m -s /bin/bash -G "$groups" gabi
  echo gabi:98 | chpasswd
  chmod 0440 /etc/sudoers.d/gabi98
  visudo -cf /etc/sudoers.d/gabi98
}

populate_home() {
  log "home"
  chmod +x /etc/skel/Desktop/*.desktop
  cp -a /etc/skel/. /home/gabi/
  mkdir -p /home/gabi/Documents /home/gabi/Downloads /home/gabi/Pictures
  chown -R gabi:gabi /home/gabi
}

configure_fonts() {
  log "fonts"
  rm -f /etc/fonts/conf.d/70-no-bitmaps*.conf
  rm -f /usr/share/fonts/X11/*dpi/helv*
  fc-cache -f
}

# Rebuild icon caches: Chicago95 was copied in without one and package
# themes lost files to the forbidden-name removal.
update_icon_caches() {
  local d
  log "icon caches"
  for d in /usr/share/icons/*/; do
    if [ -f "$d/index.theme" ]; then
      gtk-update-icon-cache -f -t -q "$d"
      log "icon cache ${d%/}"
    fi
  done
}

# The overlay adds 90_gabi98.gschema.override after the packages compiled their
# schemas: compile again and prove nm-applet's notification defaults took.
compile_schemas() {
  local key
  log "gsettings schemas"
  glib-compile-schemas /usr/share/glib-2.0/schemas
  for key in disable-connected-notifications disable-disconnected-notifications \
    disable-vpn-notifications suppress-wireless-networks-available; do
    [ "$(GSETTINGS_BACKEND=memory gsettings get org.gnome.nm-applet "$key")" = true ] \
      || die "org.gnome.nm-applet $key is not true"
  done
}

configure_firefox() {
  log "firefox policies"
  mkdir -p /usr/lib/firefox-esr/distribution
  ln -sfn /etc/firefox-esr/policies/policies.json /usr/lib/firefox-esr/distribution/policies.json
}

remove_os_prober() {
  if dpkg-query -W -f='${Status}' os-prober 2> /dev/null | grep -q 'ok installed'; then
    log "purge os-prober"
    apt-get purge -y os-prober
  fi
}

enable_services() {
  log "services"
  systemctl enable lightdm NetworkManager bluetooth cups avahi-daemon tlp zramswap \
    gabi98-firstboot unattended-upgrades
  systemctl set-default graphical.target
}

configure_plymouth() {
  log "plymouth"
  plymouth-set-default-theme gabi98
  update-initramfs -u -k all
}

install_grub() {
  log "grub (UEFI, Secure Boot chain)"
  grub-install --target=x86_64-efi --efi-directory=/boot/efi --bootloader-id=debian \
    --removable --uefi-secure-boot --no-nvram
  log "grub (BIOS) on $LOOPDEV"
  grub-install --target=i386-pc --boot-directory=/boot "$LOOPDEV"
  update-grub
  grep -q 'root=UUID=' /boot/grub/grub.cfg || die "grub.cfg lacks root=UUID="
  if grep -q 'root=/dev/' /boot/grub/grub.cfg; then die "grub.cfg uses root=/dev/"; fi
  log "ESP contents:"
  find /boot/efi -type f
}

# The apt hook that refreshes EFI/BOOT after shim/GRUB upgrades must find a fresh
# build current and change nothing.
check_efi_refresh() {
  local out
  log "EFI refresh hook (no-op on a fresh build)"
  [ -x /usr/local/sbin/gabi98-refresh-efi ] || die "/usr/local/sbin/gabi98-refresh-efi missing"
  out=$(/usr/local/sbin/gabi98-refresh-efi 2>&1)
  echo "$out"
  grep -q 'EFI boot files are current' <<<"$out" || die "gabi98-refresh-efi was not a no-op"
}

reset_identity() {
  log "machine identity and apt caches"
  truncate -s0 /etc/machine-id
  rm -f /var/lib/dbus/machine-id
  apt-get clean
  rm -rf /var/lib/apt/lists/*
  rm -f /etc/resolv.conf
}

main() {
  configure_locale_time
  create_user
  populate_home
  configure_fonts
  update_icon_caches
  compile_schemas
  configure_firefox
  remove_os_prober
  enable_services
  configure_plymouth
  install_grub
  check_efi_refresh
  reset_identity
}

main "$@"
