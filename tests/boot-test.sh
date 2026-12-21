#!/bin/bash
# CI boot test: boots a raw Gabi98 image in QEMU and checks that it reaches the desktop.
# Usage: tests/boot-test.sh IMG MODE OUTDIR [--crash|--resize]
#   MODE: uefi-sb (OVMF, Secure Boot, Microsoft keys), uefi (OVMF), bios (SeaBIOS, 2 GiB RAM)
#   --crash  (uefi only): hard power-off after READY, boot again, expect BOOT_COUNT=2
#   --resize (bios only): boot a 32 GiB overlay, expect HOME_SIZE_MB >= 14000
# The base image is never written: every boot runs on a qcow2 overlay in OUTDIR.
# Every READY must report START_TITLE=Start, WHISKER_USER_RC=0, MOUNTED_NONUSB=0 and
# HOSTDISK_HIDDEN=1 (the virtio host disk is hidden from the file manager) (gabi98-ready).
# Writes OUTDIR/serial.log, OUTDIR/shot-{10,30,60,ready,shutdown}.png, OUTDIR/result.txt;
# uefi-sb mode also opens Mousepad (Ctrl+Alt+N) and checks OUTDIR/shot-window.png --titlebar.
# Environment: GABI98_READY_TIMEOUT (default 90 s with KVM, 600 s with TCG),
#              GABI98_REQUIRE_KVM=1 (fail instead of falling back to TCG; set in CI),
#              GABI98_OVMF_DIR (default /usr/share/OVMF).
set -euo pipefail
export PATH=$PATH:/usr/sbin:/sbin

HERE=$(cd "$(dirname "$0")" && pwd)
OVMF_DIR=${GABI98_OVMF_DIR:-/usr/share/OVMF}
SHUTDOWN_LIMIT=60    # seconds QEMU may take to exit after system_powerdown
RESIZE_MIN_MB=14000
WINDOW_WAIT=4        # seconds between Ctrl+Alt+N and the first window screenshot
WINDOW_LIMIT=20      # last window screenshot no later than this after Ctrl+Alt+N

IMG=''
MODE=''
OUT=''
CRASH=0
RESIZE=0
DISK=''
ACCEL=''
TIMEOUT=''
QEMU_PID=''
BOOT_T0=0
SERIAL=''
PREFIX='shot-'
READY_AT=''
CATCH_UP=1
READY_SECONDS=''
READY_SECONDS_BOOT2=''
HOME_SIZE_MB=''
MOUNTED_NONUSB=''
HOSTDISK_HIDDEN=''
SCALE=''
BOOT_COUNT=''
DESKTOP_WAIT=''
START_TITLE=''
WHISKER_USER_RC=''
SHUTDOWN_SECONDS=''
RESULT=FAIL
REASON=''
COMMON=() MODEARGS=()

log() { printf '[%s] %s\n' "$(date +%T)" "$*"; }
die() { REASON=$*; log "FAIL: $*" >&2; exit 1; }

usage() {
  echo "usage: $0 IMG {uefi-sb|uefi|bios} OUTDIR [--crash|--resize]" >&2
  exit 2
}

now() { date +%s; }

qemu_alive() {
  [ -n "$QEMU_PID" ] || return 1
  kill -0 "$QEMU_PID" 2>/dev/null || return 1
  [ "$(ps -o stat= -p "$QEMU_PID" 2>/dev/null | cut -c1)" != Z ]
}

# Base image untouched: one qcow2 overlay per mode (32 GiB for --resize), plus the
# 64 MiB "internal drive" of the PC with one ext4 partition.
prepare_disk() {
  local size=()
  if [ "$RESIZE" = 1 ]; then
    DISK=$OUT/grow.qcow2
    size=(-o size=32G)
  else
    DISK=$OUT/stick.qcow2
  fi
  rm -f "$DISK" "$OUT/hostdisk.img"
  qemu-img create -q -f qcow2 -F raw -b "$IMG" "${size[@]}" "$DISK"
  qemu-img info "$DISK" | sed 's/^/  /'

  truncate -s 64M "$OUT/hostdisk.img"
  printf 'label: dos\n2048,,83\n' | sfdisk -q "$OUT/hostdisk.img"
  mkfs.ext4 -q -F -L HOSTDISK -E offset=$((2048 * 512)) "$OUT/hostdisk.img" 63M
  sfdisk -l "$OUT/hostdisk.img" | sed 's/^/  /'

  case "$MODE" in
    uefi-sb) cp "$OVMF_DIR/OVMF_VARS_4M.ms.fd" "$OUT/vars.fd" ;;
    uefi) cp "$OVMF_DIR/OVMF_VARS_4M.fd" "$OUT/vars.fd" ;;
  esac
  if [ -f "$OUT/vars.fd" ]; then chmod u+w "$OUT/vars.fd"; fi
}

qemu_args_common() {
  local serial=$1
  if [ -w /dev/kvm ]; then
    ACCEL=kvm
    COMMON=(-enable-kvm -cpu host)
  else
    ACCEL=tcg
    COMMON=(-accel tcg -cpu max)
  fi
  COMMON+=(-smp 2 -vga std -display none
    -serial "file:$serial"
    -monitor "unix:$OUT/mon.sock,server,nowait"
    -device qemu-xhci
    -drive "if=none,id=stick,format=qcow2,file=$DISK"
    -device "usb-storage,drive=stick,bootindex=0"
    -netdev "user,id=n0" -device "e1000,netdev=n0"
    -drive "if=none,id=host,format=raw,file=$OUT/hostdisk.img"
    -device "virtio-blk-pci,drive=host")
}

qemu_args_mode() {
  case "$MODE" in
    uefi-sb)
      MODEARGS=(-machine "q35,smm=on" -m 3072
        -global "driver=cfi.pflash01,property=secure,value=on"
        -drive "if=pflash,format=raw,readonly=on,file=$OVMF_DIR/OVMF_CODE_4M.ms.fd"
        -drive "if=pflash,format=raw,file=$OUT/vars.fd") ;;
    uefi)
      MODEARGS=(-machine q35 -m 3072
        -drive "if=pflash,format=raw,readonly=on,file=$OVMF_DIR/OVMF_CODE_4M.fd"
        -drive "if=pflash,format=raw,file=$OUT/vars.fd") ;;
    bios)
      MODEARGS=(-machine q35 -m 2048) ;;
  esac
}

# start_qemu SERIAL_NAME: boots the overlay in the background, waits for the monitor socket.
start_qemu() {
  SERIAL=$OUT/$1
  rm -f "$SERIAL" "$OUT/mon.sock"
  qemu_args_common "$SERIAL"
  qemu_args_mode
  log "accelerator: $ACCEL, READY deadline ${TIMEOUT}s"
  log "qemu-system-x86_64 ${COMMON[*]} ${MODEARGS[*]}"
  qemu-system-x86_64 -name "gabi98-$MODE" "${COMMON[@]}" "${MODEARGS[@]}" \
    >> "$OUT/qemu.log" 2>&1 &
  QEMU_PID=$!
  BOOT_T0=$(now)
  local i
  for i in $(seq 50); do
    [ -S "$OUT/mon.sock" ] && return 0
    qemu_alive || break
    sleep 0.2
  done
  cat "$OUT/qemu.log" >&2 || true
  die "QEMU did not start (no monitor socket after ${i} tries)"
}

monitor_cmd() {
  printf '%s\n' "$1" | socat -t 1 - "UNIX-CONNECT:$OUT/mon.sock" > /dev/null
}

ppm_to_png() { # PPM PNG
  python3 -c 'import sys; from PIL import Image; Image.open(sys.argv[1]).save(sys.argv[2])' "$1" "$2" 2>/dev/null
}

# screenshot NAME: OUT/NAME.png from the VGA screen; returns 1 if it could not be taken.
screenshot() {
  local ppm=$OUT/$1.ppm png=$OUT/$1.png i
  rm -f "$ppm" "$png"
  monitor_cmd "screendump $ppm" || { log "screenshot $1: monitor not reachable"; return 1; }
  for i in $(seq 20); do
    if [ -s "$ppm" ] && ppm_to_png "$ppm" "$png"; then
      rm -f "$ppm"
      log "screenshot $1.png ($(( $(now) - BOOT_T0 ))s after start)"
      return 0
    fi
    sleep 0.5
  done
  log "screenshot $1: no usable PPM"
  return 1
}

serial_value() { # KEY: last value of KEY=... in the current serial log
  tr -d '\r' < "$SERIAL" | sed -n "s/^$1=//p" | tail -n 1
}

# wait_ready: screenshots at 10/30/60 s, polls the serial log for the ready report.
# Sets READY_AT (seconds), HOME_SIZE_MB, MOUNTED_NONUSB, HOSTDISK_HIDDEN, SCALE, BOOT_COUNT.
wait_ready() {
  local el s taken=" "
  while :; do
    el=$(( $(now) - BOOT_T0 ))
    for s in 10 30 60; do
      if [ "$el" -ge "$s" ] && [[ $taken != *" $s "* ]]; then
        screenshot "${PREFIX}$s" || true
        taken="$taken$s "
      fi
    done
    if grep -q DESKTOP_READY "$SERIAL" 2>/dev/null && grep -q BOOT_COUNT= "$SERIAL"; then
      READY_AT=$el
      break
    fi
    qemu_alive || die "QEMU exited before DESKTOP_READY (${el}s)"
    if [ "$el" -ge "$TIMEOUT" ]; then
      screenshot "${PREFIX}timeout" || true
      die "no DESKTOP_READY within ${TIMEOUT}s ($ACCEL)"
    fi
    sleep 2
  done
  log "DESKTOP_READY after ${READY_AT}s"
  HOME_SIZE_MB=$(serial_value HOME_SIZE_MB)
  MOUNTED_NONUSB=$(serial_value MOUNTED_NONUSB)
  HOSTDISK_HIDDEN=$(serial_value HOSTDISK_HIDDEN)
  SCALE=$(serial_value SCALE)
  BOOT_COUNT=$(serial_value BOOT_COUNT)
  DESKTOP_WAIT=$(serial_value DESKTOP_WAIT)
  START_TITLE=$(serial_value START_TITLE)
  WHISKER_USER_RC=$(serial_value WHISKER_USER_RC)
  log "ready report: DESKTOP_WAIT=$DESKTOP_WAIT HOME_SIZE_MB=$HOME_SIZE_MB MOUNTED_NONUSB=$MOUNTED_NONUSB HOSTDISK_HIDDEN=$HOSTDISK_HIDDEN SCALE=$SCALE START_TITLE=$START_TITLE WHISKER_USER_RC=$WHISKER_USER_RC BOOT_COUNT=$BOOT_COUNT"
  screenshot "${PREFIX}ready" || die "could not take ${PREFIX}ready"
  # The 60 s picture is part of the record even when READY came earlier,
  # except on the crash run's first boot, which must lose power right after READY.
  [ "$CATCH_UP" = 1 ] || return 0
  for s in 10 30 60; do
    if [[ $taken != *" $s "* ]]; then
      el=$(( $(now) - BOOT_T0 ))
      if [ "$el" -lt "$s" ]; then sleep $(( s - el )); fi
      screenshot "${PREFIX}$s" || true
      taken="$taken$s "
    fi
  done
}

check_desktop() {
  python3 "$HERE/check-screenshot.py" "$OUT/${PREFIX}ready.png" --desktop \
    || die "${PREFIX}ready.png is not the Win98 desktop"
  [ "$MOUNTED_NONUSB" = 0 ] || die "MOUNTED_NONUSB=$MOUNTED_NONUSB: a disk of the host PC was mounted"
  # The one virtio host disk must be udisks HintIgnore, so Thunar never lists or mounts it.
  [ "$HOSTDISK_HIDDEN" = 1 ] || die "HOSTDISK_HIDDEN=$HOSTDISK_HIDDEN: the host disk is not hidden from the file manager"
  # Whisker reads the Start button from xfconf; a per-user rc would be migrated over it.
  [ "$START_TITLE" = Start ] || die "START_TITLE=$START_TITLE: the Start button lost its title"
  [ "$WHISKER_USER_RC" = 0 ] || die "WHISKER_USER_RC=$WHISKER_USER_RC: a per-user whiskermenu-1.rc exists"
}

# do_shutdown: ACPI power button, expect the orange-on-black shutdown screen and QEMU to exit.
do_shutdown() {
  local t0 el seen=0 shot last=
  log "system_powerdown"
  monitor_cmd system_powerdown || die "monitor not reachable for system_powerdown"
  t0=$(now)
  sleep 3
  while qemu_alive; do
    el=$(( $(now) - t0 ))
    if [ "$el" -ge "$SHUTDOWN_LIMIT" ]; then
      screenshot shot-shutdown-stuck || true
      die "QEMU still running ${SHUTDOWN_LIMIT}s after system_powerdown"
    fi
    if [ "$seen" = 0 ]; then
      shot=$(printf 'shot-shutdown-%02ds' "$el")
      if screenshot "$shot"; then
        last=$shot
        if python3 "$HERE/check-screenshot.py" "$OUT/$shot.png" --shutdown; then
          cp "$OUT/$shot.png" "$OUT/shot-shutdown.png"
          seen=1
          log "shutdown screen seen ${el}s after system_powerdown"
        fi
      fi
    fi
    sleep 1
  done
  wait "$QEMU_PID" 2>/dev/null || true
  QEMU_PID=
  SHUTDOWN_SECONDS=$(( $(now) - t0 ))
  log "QEMU exited ${SHUTDOWN_SECONDS}s after system_powerdown"
  if [ "$seen" = 0 ]; then
    if [ -n "$last" ]; then cp "$OUT/$last.png" "$OUT/shot-shutdown.png"; fi
    die "shutdown screen never seen (last picture: ${last:-none})"
  fi
}

# do_crash: hard power-off after READY, then the same stick must boot again with /home intact.
do_crash() {
  local i
  [ "$BOOT_COUNT" = 1 ] || die "first boot reported BOOT_COUNT=$BOOT_COUNT, expected 1"
  log "quit (hard power-off) $(( $(now) - BOOT_T0 - READY_AT ))s after READY"
  monitor_cmd quit || true
  for i in $(seq 30); do
    qemu_alive || break
    sleep 0.5
  done
  qemu_alive && die "QEMU did not quit"
  wait "$QEMU_PID" 2>/dev/null || true
  QEMU_PID=
  PREFIX='shot-boot2-'
  CATCH_UP=1
  start_qemu serial-boot2.log
  wait_ready
  # Boot 1 was cut short: its missing 10/30/60 s pictures come from boot 2.
  local s
  for s in 10 30 60; do
    if [ ! -e "$OUT/shot-$s.png" ] && [ -e "$OUT/shot-boot2-$s.png" ]; then
      cp "$OUT/shot-boot2-$s.png" "$OUT/shot-$s.png"
      log "shot-$s.png copied from shot-boot2-$s.png (boot 1 lost power before ${s}s)"
    fi
  done
  READY_SECONDS_BOOT2=$READY_AT
  check_desktop
  [ "$BOOT_COUNT" = 2 ] || die "second boot reported BOOT_COUNT=$BOOT_COUNT, expected 2"
  log "crash recovery ok: BOOT_COUNT=2"
}

# do_window (uefi-sb): Ctrl+Alt+N opens Mousepad through the skel keyboard shortcut;
# its active title bar must show the #000080 -> #1084D0 gradient. First picture
# WINDOW_WAIT s after the key, then every 2 s up to WINDOW_LIMIT s.
do_window() {
  local t0 el
  log "sendkey ctrl-alt-n (Mousepad)"
  monitor_cmd "sendkey ctrl-alt-n" || die "monitor not reachable for sendkey"
  t0=$(now)
  sleep "$WINDOW_WAIT"
  while :; do
    el=$(( $(now) - t0 ))
    screenshot shot-window || die "could not take shot-window"
    if python3 "$HERE/check-screenshot.py" "$OUT/shot-window.png" --titlebar; then
      log "title gradient seen ${el}s after Ctrl+Alt+N"
      return 0
    fi
    [ "$el" -lt "$WINDOW_LIMIT" ] || die "shot-window.png has no Win98 title gradient ${el}s after Ctrl+Alt+N"
    sleep 2
  done
}

do_resize() {
  case "$HOME_SIZE_MB" in
    '' | *[!0-9]*) die "HOME_SIZE_MB missing from the ready report" ;;
  esac
  [ "$HOME_SIZE_MB" -ge "$RESIZE_MIN_MB" ] \
    || die "HOME_SIZE_MB=$HOME_SIZE_MB < $RESIZE_MIN_MB: /home did not grow to the 32 GiB disk"
  log "resize ok: HOME_SIZE_MB=$HOME_SIZE_MB"
}

write_result() {
  {
    printf 'MODE=%s ACCEL=%s READY_SECONDS=%s HOME_SIZE_MB=%s MOUNTED_NONUSB=%s' \
      "$MODE" "${ACCEL:-none}" "${READY_SECONDS:-none}" "${HOME_SIZE_MB:-none}" "${MOUNTED_NONUSB:-none}"
    printf ' SCALE=%s BOOT_COUNT=%s DESKTOP_WAIT=%s READY_TIMEOUT=%s SHUTDOWN_SECONDS=%s' \
      "${SCALE:-none}" "${BOOT_COUNT:-none}" "${DESKTOP_WAIT:-none}" "${TIMEOUT:-none}" "${SHUTDOWN_SECONDS:-none}"
    printf ' START_TITLE=%s WHISKER_USER_RC=%s HOSTDISK_HIDDEN=%s' "${START_TITLE:-none}" "${WHISKER_USER_RC:-none}" "${HOSTDISK_HIDDEN:-none}"
    if [ "$CRASH" = 1 ]; then printf ' READY_SECONDS_BOOT2=%s' "${READY_SECONDS_BOOT2:-none}"; fi
    printf ' RESULT=%s\n' "$RESULT"
    if [ -n "$REASON" ]; then printf 'REASON=%s\n' "$REASON"; fi
  } > "$OUT/result.txt"
}

on_exit() {
  local rc=$? f
  set +e
  if qemu_alive; then
    kill "$QEMU_PID" 2>/dev/null
    sleep 1
    kill -9 "$QEMU_PID" 2>/dev/null
  fi
  for f in "$OUT"/*.ppm; do
    [ -e "$f" ] && ppm_to_png "$f" "${f%.ppm}.png" && rm -f "$f"
  done
  rm -f "$OUT/mon.sock"
  if [ "$rc" = 0 ]; then RESULT=PASS; else [ -n "$REASON" ] || REASON="exit status $rc"; fi
  write_result
  echo "---- $OUT/result.txt"
  cat "$OUT/result.txt"
  if [ "$rc" != 0 ]; then
    for f in "$OUT"/serial*.log "$OUT/qemu.log"; do
      [ -e "$f" ] || continue
      echo "---- tail $f"
      tail -n 40 "$f" | tr -d '\r'
    done
  fi
  echo "---- ls -la $OUT"
  ls -la "$OUT"
}

main() {
  [ $# -ge 3 ] && [ $# -le 4 ] || usage
  IMG=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
  MODE=$2
  OUT=$3
  case "${4:-}" in
    '') ;;
    --crash) CRASH=1 ;;
    --resize) RESIZE=1 ;;
    *) usage ;;
  esac
  case "$MODE" in uefi-sb | uefi | bios) ;; *) usage ;; esac
  [ "$CRASH" = 0 ] || [ "$MODE" = uefi ] || usage
  [ "$RESIZE" = 0 ] || [ "$MODE" = bios ] || usage
  mkdir -p "$OUT"
  OUT=$(cd "$OUT" && pwd)
  : > "$OUT/qemu.log"
  trap on_exit EXIT

  [ -r "$IMG" ] || die "image not readable: $IMG"
  local tool f
  for tool in qemu-system-x86_64 qemu-img socat sfdisk mkfs.ext4 python3; do
    command -v "$tool" > /dev/null || die "missing tool: $tool"
  done
  if [ "$MODE" != bios ]; then
    ls -l "$OVMF_DIR"/OVMF_CODE_4M*.fd "$OVMF_DIR"/OVMF_VARS_4M*.fd || true
  fi
  case "$MODE" in
    uefi-sb) for f in OVMF_CODE_4M.ms.fd OVMF_VARS_4M.ms.fd; do
        [ -r "$OVMF_DIR/$f" ] || die "missing $OVMF_DIR/$f"; done ;;
    uefi) for f in OVMF_CODE_4M.fd OVMF_VARS_4M.fd; do
        [ -r "$OVMF_DIR/$f" ] || die "missing $OVMF_DIR/$f"; done ;;
  esac
  if [ -w /dev/kvm ]; then
    TIMEOUT=${GABI98_READY_TIMEOUT:-90}
  elif [ "${GABI98_REQUIRE_KVM:-0}" = 1 ]; then
    die "GABI98_REQUIRE_KVM=1 but /dev/kvm is not writable: refusing to fall back to TCG"
  else
    TIMEOUT=${GABI98_READY_TIMEOUT:-600}
  fi
  log "mode=$MODE crash=$CRASH resize=$RESIZE image=$IMG out=$OUT"

  prepare_disk
  if [ "$CRASH" = 1 ]; then CATCH_UP=0; fi
  start_qemu serial.log
  wait_ready
  READY_SECONDS=$READY_AT
  check_desktop
  if [ "$RESIZE" = 1 ]; then do_resize; fi
  if [ "$CRASH" = 1 ]; then do_crash; fi
  # uefi-sb: a clean first-boot session on the Secure Boot path (uefi --crash cuts
  # boot 1 right after READY, so its boot 2 session follows a power cut).
  if [ "$MODE" = uefi-sb ]; then do_window; fi
  do_shutdown
  log "PASS: $MODE"
}

main "$@"
