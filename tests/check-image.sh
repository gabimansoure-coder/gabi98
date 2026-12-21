#!/bin/bash
# CI check (Linux, root): offline assertions on a raw, uncompressed Gabi98 image.
# Usage: sudo bash tests/check-image.sh IMG
# Prints each assertion; exits non-zero on the first failure; always unmounts
# and detaches the loop device.
set -euo pipefail

FORBIDDEN='win9[58]|windows|microsoft|msft|w95|branding_w95'

IMG=${1:?usage: check-image.sh IMG}
MNT=$(mktemp -d)
ESP=$MNT/esp
ROOT=$MNT/root
LOOP=

pass() { echo "ok: $*"; }
fail() { echo "FAIL: $*" >&2; exit 1; }

cleanup() {
  local m
  for m in "$ESP" "$ROOT"; do
    if mountpoint -q "$m"; then umount "$m"; fi
  done
  if [ -n "$LOOP" ]; then losetup -d "$LOOP"; fi
  rm -rf "$MNT"
}
trap cleanup EXIT

# Resolve PATH (absolute, inside the image) following symlinks relative to ROOT.
# Prints the host path of the final target.
resolve_in_root() {
  local path=$1 hops=0 target
  while [ -L "$ROOT$path" ]; do
    hops=$((hops + 1))
    [ "$hops" -le 20 ] || fail "symlink loop at $path"
    target=$(readlink "$ROOT$path")
    case "$target" in
      /*) path=$target ;;
      *) path=$(dirname "$path")/$target ;;
    esac
  done
  echo "$ROOT$path"
}

assert_partitions() {
  local table codes
  table=$(sgdisk -p "$IMG")
  codes=$(awk '/^Number/{f=1; next} f && NF {print $6}' <<<"$table" | tr '\n' ' ')
  [ "$codes" = "EF02 EF00 8300 8300 " ] || fail "partition type codes are '$codes', want 'EF02 EF00 8300 8300'"
  pass "4 partitions EF02 EF00 8300 8300"
}

attach() {
  local n
  LOOP=$(losetup -fP --show "$IMG")
  udevadm settle || echo "udevadm settle failed; waiting for nodes"
  for n in $(seq 1 50); do
    [ -b "${LOOP}p4" ] && break
    [ "$n" -lt 50 ] || fail "${LOOP}p4 did not appear"
    sleep 0.2
  done
  pass "attached $IMG at $LOOP"
}

assert_labels() {
  local part want got
  for part in 2:GABI98-EFI 3:GABI98 4:GABI98-HOME; do
    want=${part#*:}
    got=$(blkid -s LABEL -o value "${LOOP}p${part%%:*}")
    [ "$got" = "$want" ] || fail "p${part%%:*} label is '$got', want '$want'"
    pass "p${part%%:*} label $want"
  done
}

mount_parts() {
  mkdir -p "$ESP" "$ROOT"
  mount -o ro "${LOOP}p3" "$ROOT"
  mount -o ro "${LOOP}p2" "$ESP"
  pass "mounted p3 and p2 read-only"
}

assert_shim() {
  local boot=$ESP/EFI/BOOT/BOOTX64.EFI shim want got
  [ -f "$boot" ] || fail "EFI/BOOT/BOOTX64.EFI missing"
  shim=$(resolve_in_root /usr/lib/shim/shimx64.efi.signed)
  [ -f "$shim" ] || fail "/usr/lib/shim/shimx64.efi.signed missing in the image"
  want=$(sha256sum < "$shim" | cut -d' ' -f1)
  got=$(sha256sum < "$boot" | cut -d' ' -f1)
  [ "$got" = "$want" ] || fail "BOOTX64.EFI ($got) is not the image's shimx64.efi.signed ($want)"
  pass "EFI/BOOT/BOOTX64.EFI is shimx64.efi.signed ($want)"
}

assert_grub_efi() {
  local stub
  [ -f "$ESP/EFI/BOOT/grubx64.efi" ] || fail "EFI/BOOT/grubx64.efi missing"
  pass "EFI/BOOT/grubx64.efi present"
  stub=$(find "$ESP/EFI" -iname grub.cfg -exec grep -l 'search.fs_uuid' {} + | head -1)
  [ -n "$stub" ] || fail "no grub.cfg with search.fs_uuid under EFI/"
  pass "stub ${stub#"$ESP"/} uses search.fs_uuid"
}

assert_efi_refresh() {
  local grub want got
  [ -f "$ROOT/etc/apt/apt.conf.d/90gabi98-refresh-efi" ] || fail "apt hook 90gabi98-refresh-efi missing"
  grep -q 'DPkg::Post-Invoke.*/usr/local/sbin/gabi98-refresh-efi' "$ROOT/etc/apt/apt.conf.d/90gabi98-refresh-efi" \
    || fail "90gabi98-refresh-efi does not run gabi98-refresh-efi after dpkg"
  pass "apt hook 90gabi98-refresh-efi present"
  [ -f "$ROOT/usr/local/sbin/gabi98-refresh-efi" ] && [ -x "$ROOT/usr/local/sbin/gabi98-refresh-efi" ] \
    || fail "/usr/local/sbin/gabi98-refresh-efi missing or not executable"
  pass "/usr/local/sbin/gabi98-refresh-efi executable"
  grub=$(resolve_in_root /usr/lib/grub/x86_64-efi-signed/grubx64.efi.signed)
  [ -f "$grub" ] || fail "/usr/lib/grub/x86_64-efi-signed/grubx64.efi.signed missing in the image"
  want=$(sha256sum < "$grub" | cut -d' ' -f1)
  got=$(sha256sum < "$ESP/EFI/BOOT/grubx64.efi" | cut -d' ' -f1)
  [ "$got" = "$want" ] || fail "EFI/BOOT/grubx64.efi ($got) is not the image's grubx64.efi.signed ($want)"
  pass "EFI/BOOT/grubx64.efi is grubx64.efi.signed ($want)"
}

assert_tlp() {
  local f=$ROOT/etc/tlp.d/10-gabi98.conf
  [ -f "$f" ] || fail "/etc/tlp.d/10-gabi98.conf missing"
  grep -qx 'USB_AUTOSUSPEND=0' "$f" || fail "/etc/tlp.d/10-gabi98.conf lacks USB_AUTOSUSPEND=0"
  pass "tlp USB_AUTOSUSPEND=0"
}

assert_hostname() {
  [ "$(cat "$ROOT/etc/hostname")" = "GABI-98" ] || fail "/etc/hostname is not GABI-98"
  pass "/etc/hostname GABI-98"
}

assert_adjtime() {
  [ "$(sed -n 3p "$ROOT/etc/adjtime")" = "LOCAL" ] || fail "/etc/adjtime third line is not LOCAL"
  pass "/etc/adjtime LOCAL"
}

assert_firstboot() {
  [ -f "$ROOT/usr/local/sbin/gabi98-firstboot" ] && [ -x "$ROOT/usr/local/sbin/gabi98-firstboot" ] \
    || fail "/usr/local/sbin/gabi98-firstboot missing or not executable"
  pass "/usr/local/sbin/gabi98-firstboot executable"
  [ -L "$ROOT/etc/systemd/system/multi-user.target.wants/gabi98-firstboot.service" ] \
    || fail "gabi98-firstboot.service not enabled in multi-user.target.wants"
  pass "gabi98-firstboot.service enabled"
}

assert_files() {
  local f
  for f in /usr/share/plymouth/themes/gabi98/logo.png /usr/share/gabi98/start-button.png \
           /usr/share/sounds/gabi98/stereo/desktop-login.wav; do
    [ -s "$ROOT$f" ] || fail "$f missing"
    pass "$f present"
  done
}

assert_sudoers_mode() {
  local mode
  mode=$(stat -c %a "$ROOT/etc/sudoers.d/gabi98")
  [ "$mode" = "440" ] || fail "/etc/sudoers.d/gabi98 mode is $mode, want 440"
  pass "/etc/sudoers.d/gabi98 mode 440"
}

assert_firefox_policies() {
  local link=/usr/lib/firefox-esr/distribution/policies.json target
  [ -L "$ROOT$link" ] || fail "$link is not a symlink"
  target=$(resolve_in_root "$link")
  [ -s "$target" ] && [ "$(realpath "$target")" = "$(realpath "$ROOT/etc/firefox-esr/policies/policies.json")" ] \
    || fail "$link does not resolve to /etc/firefox-esr/policies/policies.json"
  pass "$link -> /etc/firefox-esr/policies/policies.json"
}

assert_packages() {
  local status=$ROOT/var/lib/dpkg/status p
  for p in shim-signed firmware-atheros xfce4-whiskermenu-plugin; do
    grep -qx "Package: $p" "$status" || fail "package $p not installed"
    pass "package $p installed"
  done
  if grep -qx 'Package: os-prober' "$status"; then fail "os-prober is installed"; fi
  pass "os-prober absent"
}

assert_grub_cfg() {
  local cfg=$ROOT/boot/grub/grub.cfg n
  [ -f "$cfg" ] || fail "/boot/grub/grub.cfg missing"
  n=$(grep -c 'root=UUID=' "$cfg" || [ $? -eq 1 ])
  [ "$n" -ge 1 ] || fail "grub.cfg has no root=UUID="
  pass "grub.cfg has $n root=UUID= lines"
  if grep -q 'root=/dev/' "$cfg"; then fail "grub.cfg has root=/dev/"; fi
  pass "grub.cfg has no root=/dev/"
}

assert_locales() {
  local archive=$ROOT/usr/lib/locale/locale-archive names l
  [ -s "$archive" ] || fail "/usr/lib/locale/locale-archive missing"
  names=$(strings "$archive")
  for l in en_US.utf8 ar_JO.utf8 he_IL.utf8; do
    grep -qx "$l" <<<"$names" || fail "locale $l not in locale-archive"
    pass "locale $l in locale-archive"
  done
}

assert_icon_caches() {
  local d t
  for t in Chicago95 Adwaita hicolor; do
    [ -s "$ROOT/usr/share/icons/$t/icon-theme.cache" ] || fail "no icon-theme.cache for $t"
    pass "icon-theme.cache for $t"
  done
  for d in "$ROOT"/usr/share/icons/*/; do
    # Cursor-only themes declare no icon Directories=, so they have no cache.
    grep -qs '^Directories=' "$d/index.theme" || continue
    [ "$d/icon-theme.cache" -nt "$d/index.theme" ] \
      || fail "icon-theme.cache of ${d#"$ROOT"} missing or older than index.theme"
  done
  pass "every icon theme with Directories= has a fresh icon-theme.cache"
}

assert_dpkg_excludes() {
  local f=$ROOT/etc/dpkg/dpkg.cfg.d/gabi98-no-ms-names
  [ -f "$f" ] || fail "/etc/dpkg/dpkg.cfg.d/gabi98-no-ms-names missing"
  grep -q '^path-exclude=/usr/share/icons/\*/preferences-system-windows\.\*$' "$f" \
    || fail "dpkg path-exclude for preferences-system-windows missing"
  pass "dpkg path-exclude drop-in present"
}

assert_forbidden_names() {
  local d dirs=() all bad
  for d in usr/share/themes usr/share/icons usr/share/plymouth usr/share/sounds \
           usr/share/backgrounds usr/share/gabi98 etc/skel; do
    if [ -e "$ROOT/$d" ]; then dirs+=("$d"); fi
  done
  all=$(cd "$ROOT" && find "${dirs[@]}")
  bad=$(grep -Ei "$FORBIDDEN" <<<"$all") && \
    fail "forbidden names: $(head -5 <<<"$bad" | tr '\n' ' ')"
  pass "no forbidden names under ${dirs[*]}"
}

assert_mbr() {
  local desc
  desc=$(dd if="$IMG" bs=512 count=1 status=none | file -)
  grep -q 'DOS/MBR boot sector' <<<"$desc" || fail "sector 0 is not a DOS/MBR boot sector: $desc"
  pass "sector 0: DOS/MBR boot sector"
  [ -n "$(dd if="$IMG" bs=440 count=1 status=none | tr -d '\0')" ] || fail "MBR boot code area is empty"
  pass "MBR boot code present"
}

main() {
  [ "$(id -u)" -eq 0 ] || fail "run as root"
  [ -f "$IMG" ] || fail "$IMG not found"
  assert_partitions
  assert_mbr
  attach
  assert_labels
  mount_parts
  assert_shim
  assert_grub_efi
  assert_efi_refresh
  assert_tlp
  assert_hostname
  assert_adjtime
  assert_firstboot
  assert_files
  assert_sudoers_mode
  assert_firefox_policies
  assert_packages
  assert_grub_cfg
  assert_locales
  assert_icon_caches
  assert_dpkg_excludes
  assert_forbidden_names
  echo "IMAGE OK"
}

main "$@"
