#!/bin/bash
# Bash unit tests for runtime scripts. Portable to bash 3.2 (macOS) and BSD tools.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

FAILS=0
pass() { echo "ok   - $1"; }
fail() { echo "FAIL - $1"; FAILS=$((FAILS + 1)); }

assert_contains() { # OUTPUT NEEDLE LABEL
  case "$1" in
    *"$2"*) pass "$3" ;;
    *) fail "$3 (missing: $2)"; echo "---- output ----"; echo "$1"; echo "----" ;;
  esac
}
assert_not_contains() {
  case "$1" in
    *"$2"*) fail "$3 (unexpected: $2)"; echo "$1" ;;
    *) pass "$3" ;;
  esac
}

# ---- (a) NetworkManager dispatcher: unbind MAC on Wi-Fi only ----
DISPATCHER="$ROOT/config/overlay/etc/NetworkManager/dispatcher.d/90-gabi98-unbind-mac"
mkdir -p "$TMP/bin"
cat > "$TMP/bin/nmcli" <<'STUB'
#!/bin/sh
echo "$*" >> "$NMCLI_LOG"
case "$*" in
  "-g connection.type connection show "*)
    if [ -n "${STUB_CONN_TYPE:-}" ]; then echo "$STUB_CONN_TYPE"; fi ;;
esac
exit 0
STUB
chmod +x "$TMP/bin/nmcli"
export NMCLI_LOG="$TMP/nmcli.log"

: > "$NMCLI_LOG"
PATH="$TMP/bin:$PATH" STUB_CONN_TYPE=802-11-wireless CONNECTION_UUID=abc-123 \
  "$DISPATCHER" wlan0 up
LOG=$(cat "$NMCLI_LOG")
assert_contains "$LOG" "-g connection.type connection show abc-123" "dispatcher queries connection type"
assert_contains "$LOG" "connection modify abc-123 802-11-wireless.mac-address  connection.interface-name" "dispatcher clears wifi MAC and interface name"

: > "$NMCLI_LOG"
PATH="$TMP/bin:$PATH" STUB_CONN_TYPE=802-3-ethernet CONNECTION_UUID=eth-456 \
  "$DISPATCHER" eth0 up
LOG=$(cat "$NMCLI_LOG")
assert_contains "$LOG" "-g connection.type connection show eth-456" "dispatcher queries ethernet type"
assert_not_contains "$LOG" "modify" "dispatcher leaves ethernet alone"

: > "$NMCLI_LOG"
PATH="$TMP/bin:$PATH" STUB_CONN_TYPE=802-11-wireless CONNECTION_UUID=abc-123 \
  "$DISPATCHER" wlan0 down
LOG=$(cat "$NMCLI_LOG")
assert_not_contains "$LOG" "modify" "dispatcher ignores non-up events"

# ---- (b) firstboot dry-run ----
if OUT=$(GABI98_DRYRUN=1 GABI98_ROOT_DEV=/dev/sdz3 bash "$ROOT/build/firstboot.sh" 2>&1); then
  pass "firstboot dry-run exits 0"
else
  fail "firstboot dry-run exits 0"; echo "$OUT"
fi
assert_contains "$OUT" "growpart /dev/sdz 4" "firstboot grows partition 4"
assert_contains "$OUT" "resize2fs /dev/sdz4" "firstboot resizes /dev/sdz4"
assert_contains "$OUT" "systemctl disable gabi98-firstboot.service" "firstboot disables itself"

if OUT=$(GABI98_DRYRUN=1 GABI98_ROOT_DEV=/dev/nvme0n1p3 bash "$ROOT/build/firstboot.sh" 2>&1); then
  assert_contains "$OUT" "growpart /dev/nvme0n1 4" "firstboot handles nvme disk name"
  assert_contains "$OUT" "resize2fs /dev/nvme0n1p4" "firstboot handles nvme partition name"
else
  fail "firstboot nvme dry-run"; echo "$OUT"
fi

# ---- (c) gabi98-hidpi picks scale from the primary width, once per width ----
HIDPI="$ROOT/config/overlay/usr/local/bin/gabi98-hidpi"
mkdir -p "$TMP/home-hidpi"
if OUT=$(HOME="$TMP/home-hidpi" GABI98_FAKE_WIDTH=2560 GABI98_DRYRUN=1 bash "$HIDPI" 2>&1); then
  assert_contains "$OUT" "/Gdk/WindowScalingFactor -n -t int -s 2" "hidpi 2560 wide uses scale 2"
  assert_contains "$OUT" "/Xft/DPI -n -t int -s 192" "hidpi 2560 wide uses 192 dpi"
else
  fail "hidpi 2560 dry-run exits 0"; echo "$OUT"
fi
if [ -e "$TMP/home-hidpi/.config/gabi98/hidpi.2560" ]; then pass "hidpi records ~/.config/gabi98/hidpi.2560"; else
  fail "hidpi flag hidpi.2560 missing"
fi
if OUT=$(HOME="$TMP/home-hidpi" GABI98_FAKE_WIDTH=2560 GABI98_DRYRUN=1 bash "$HIDPI" 2>&1); then
  assert_not_contains "$OUT" "xfconf-query" "hidpi second login at 2560 keeps the user's scale"
  assert_contains "$OUT" "skip width 2560" "hidpi second login says it skips"
else
  fail "hidpi second dry-run exits 0"; echo "$OUT"
fi
if OUT=$(HOME="$TMP/home-hidpi" GABI98_FAKE_WIDTH=1366 GABI98_DRYRUN=1 bash "$HIDPI" 2>&1); then
  assert_contains "$OUT" "/Gdk/WindowScalingFactor -n -t int -s 1" "hidpi 1366 wide uses scale 1"
  assert_contains "$OUT" "/Xft/DPI -n -t int -s 96" "hidpi 1366 wide uses 96 dpi"
else
  fail "hidpi 1366 dry-run exits 0"; echo "$OUT"
fi

# ---- (d) gabi98-desktop-colour covers every output name, once per output ----
COLOUR="$ROOT/config/overlay/usr/local/bin/gabi98-desktop-colour"
mkdir -p "$TMP/home-colour"
if OUT=$(HOME="$TMP/home-colour" GABI98_FAKE_OUTPUTS="eDP-1-1 DP-3" GABI98_DRYRUN=1 bash "$COLOUR" 2>&1); then
  assert_contains "$OUT" "monitoreDP-1-1/workspace0/rgba1" "desktop colour covers eDP-1-1"
  assert_contains "$OUT" "monitorDP-3/workspace0/rgba1" "desktop colour covers DP-3"
  assert_contains "$OUT" "-t double -s 0 -t double -s 0.5 -t double -s 0.5 -t double -s 1" "desktop colour is 0 0.5 0.5 1"
else
  fail "desktop colour dry-run exits 0"; echo "$OUT"
fi
if [ -e "$TMP/home-colour/.config/gabi98/desktop-colour.eDP-1-1" ] && [ -e "$TMP/home-colour/.config/gabi98/desktop-colour.DP-3" ]; then
  pass "desktop colour records one flag per output"
else
  fail "desktop colour flags missing"
fi
if OUT=$(HOME="$TMP/home-colour" GABI98_FAKE_OUTPUTS="eDP-1-1 DP-3 HDMI-2" GABI98_DRYRUN=1 bash "$COLOUR" 2>&1); then
  assert_not_contains "$OUT" "monitoreDP-1-1/" "desktop colour second login leaves eDP-1-1 alone"
  assert_not_contains "$OUT" "monitorDP-3/" "desktop colour second login leaves DP-3 alone"
  assert_contains "$OUT" "skip eDP-1-1" "desktop colour second login says it skips"
  assert_contains "$OUT" "monitorHDMI-2/workspace0/rgba1" "desktop colour paints a new output"
else
  fail "desktop colour second dry-run exits 0"; echo "$OUT"
fi
# the done marker gabi98-ready waits for is written even when every output is skipped
mkdir -p "$TMP/run-colour" "$TMP/xrbin"
cat > "$TMP/xrbin/xrandr" <<'STUB'
#!/bin/sh
echo "eDP-1-1 connected primary 1366x768+0+0"
STUB
cat > "$TMP/xrbin/sleep" <<'STUB'
#!/bin/sh
echo "sleep $*" >> "$TMP_SLEEP_LOG"
STUB
chmod +x "$TMP/xrbin/xrandr" "$TMP/xrbin/sleep"
cat > "$TMP/xrbin/xfconf-query" <<'STUB'
#!/bin/sh
echo "xfconf-query $*" >> "$XFCONF_LOG"
exit 0
STUB
chmod +x "$TMP/xrbin/xfconf-query"
export XFCONF_LOG="$TMP/xfconf.log" TMP_SLEEP_LOG="$TMP/sleep.log"
: > "$XFCONF_LOG"
PATH="$TMP/xrbin:$PATH" HOME="$TMP/home-colour" XDG_RUNTIME_DIR="$TMP/run-colour" bash "$COLOUR"
if [ -e "$TMP/run-colour/gabi98-desktop-colour.done" ]; then pass "desktop colour writes its done marker when it skips"; else
  fail "desktop colour done marker missing after a skip"
fi
assert_not_contains "$(cat "$XFCONF_LOG")" "--create" "desktop colour real run skips a painted output"

# ---- (e) tools/write-usb.sh with a fake diskutil ----
WU="$ROOT/tools/write-usb.sh"
GB=$((1024 * 1024 * 1024))
cat > "$TMP/fake-diskutil" <<'STUB'
#!/bin/sh
d=${FAKE_DU_DIR:?}
case "$1" in
  list)
    if [ -n "${2:-}" ] && [ "$2" != external ]; then cat "$d/list-$2"; else cat "$d/list"; fi ;;
  info)
    n=${2#/dev/}
    if [ -f "$d/info-$n" ]; then cat "$d/info-$n"; else echo "no such disk: $n" >&2; exit 1; fi ;;
  *) echo "$*" >> "$d/unexpected"; exit 1 ;;
esac
STUB
chmod +x "$TMP/fake-diskutil"

# mk_scenario DIR DISK_BYTES REMOVABLE|Fixed MOUNTPOINT  (MOUNTPOINT empty = not mounted)
mk_scenario() {
  mkdir -p "$1"
  cat > "$1/list" <<LIST
/dev/disk0 (internal, physical):
   #:                       TYPE NAME                    SIZE       IDENTIFIER
   0:      GUID_partition_scheme                        *500.3 GB   disk0
   1:                 Apple_APFS Container disk1         494.4 GB   disk0s2

/dev/disk4 (external, physical):
   #:                       TYPE NAME                    SIZE       IDENTIFIER
   0:      GUID_partition_scheme                        *31.9 GB    disk4
   1:           Microsoft Basic Data EXAMS                31.9 GB    disk4s1
LIST
  cat > "$1/info-disk0" <<INFO
   Device Identifier:         disk0
   Device Location:           Internal
   Removable Media:           Fixed
   Disk Size:                 500.3 GB (500277792768 Bytes) (exactly 977105061 512-Byte-Units)
INFO
  cat > "$1/info-disk4" <<INFO
   Device Identifier:         disk4
   Device Location:           External
   Removable Media:           $3
   Disk Size:                 31.9 GB ($2 Bytes) (exactly 62333952 512-Byte-Units)
INFO
  if [ -n "$4" ]; then mp=$4; else mp="Not applicable (no file system)"; fi
  cat > "$1/info-disk4s1" <<INFO
   Device Identifier:         disk4s1
   Volume Name:               EXAMS
   Mount Point:               $mp
INFO
}

run_wu() { # ARGS... ; env FAKE_DU_DIR, GABI98_ANSWERS, GABI98_FAKE_IMG_SIZE set by caller
  if OUT=$(GABI98_FAKE_DISKUTIL="$TMP/fake-diskutil" bash "$WU" "$@" 2>&1); then RC=0; else RC=$?; fi
}

IMG17=$((17 * GB))
mk_scenario "$TMP/du-stick" $((32 * GB)) Removable ""
mk_scenario "$TMP/du-small" $((8 * GB)) Removable ""
mkdir -p "$TMP/vol-exams"
touch "$TMP/vol-exams/a.docx" "$TMP/vol-exams/b.xlsx" "$TMP/vol-exams/c.pdf"
mk_scenario "$TMP/du-fixed" $((1000 * GB)) Fixed "$TMP/vol-exams"
mkdir -p "$TMP/vol-empty"
mk_scenario "$TMP/du-emptyvol" $((32 * GB)) Removable "$TMP/vol-empty"
mk_scenario "$TMP/du-removable-full" $((32 * GB)) Removable "$TMP/vol-exams"

export GABI98_FAKE_IMG_SIZE=$IMG17

# (a) internal disk refused
FAKE_DU_DIR="$TMP/du-stick" GABI98_ANSWERS='' run_wu x.img.xz disk0 --dry-run
if [ "$RC" -eq 2 ]; then pass "write-usb refuses disk0 with exit 2"; else
  fail "write-usb disk0 exit $RC"
fi
assert_contains "$OUT" "refused: internal disk" "write-usb disk0 message"

# (b) disk smaller than the image
FAKE_DU_DIR="$TMP/du-small" GABI98_ANSWERS='disk4\nYES' run_wu x.img.xz disk4 --dry-run
if [ "$RC" -eq 2 ]; then pass "write-usb refuses 8 GB disk with exit 2"; else
  fail "write-usb small exit $RC"
fi
assert_contains "$OUT" "refused: disk too small" "write-usb small message"

# (c) plain removable 32 GB stick: YES is enough, commands printed, nothing executed
rm -f "$TMP/du-stick/unexpected"
FAKE_DU_DIR="$TMP/du-stick" GABI98_ANSWERS='disk4\nYES' run_wu x.img.xz --dry-run
if [ "$RC" -eq 0 ]; then pass "write-usb stick dry-run exits 0"; else
  fail "write-usb stick exit $RC";
  echo "$OUT";
fi
assert_contains "$OUT" "dd of=/dev/rdisk4 bs=4m" "write-usb prints the dd command"
assert_contains "$OUT" "diskutil unmountDisk force /dev/disk4" "write-usb prints unmount"
assert_contains "$OUT" "diskutil eject /dev/disk4" "write-usb prints eject"
assert_not_contains "$OUT" "type ERASE" "plain stick does not ask for ERASE"
if [ ! -e "$TMP/du-stick/unexpected" ]; then pass "dry-run never unmounts or ejects"; else
  fail "dry-run called diskutil mutators"
fi

# disk id typed as /dev/disk4 is accepted; wrong confirmation word aborts
FAKE_DU_DIR="$TMP/du-stick" GABI98_ANSWERS='/dev/disk4\nYES' run_wu x.img.xz --dry-run
if [ "$RC" -eq 0 ]; then pass "write-usb accepts /dev/disk4 typed"; else
  fail "write-usb /dev/disk4 exit $RC"
fi
FAKE_DU_DIR="$TMP/du-stick" GABI98_ANSWERS='disk4\nyes' run_wu x.img.xz --dry-run
if [ "$RC" -eq 2 ]; then pass "write-usb lower-case yes aborts"; else
  fail "write-usb yes exit $RC"
fi
assert_contains "$OUT" "aborted" "write-usb abort message"

# an empty mounted volume on a removable stick still needs only YES
FAKE_DU_DIR="$TMP/du-emptyvol" GABI98_ANSWERS='disk4\nYES' run_wu x.img.xz --dry-run
if [ "$RC" -eq 0 ]; then pass "empty mounted volume needs only YES"; else
  fail "emptyvol exit $RC";
  echo "$OUT";
fi

# (d) fixed-media disk holding files: candidate listing shows the contents, ERASE required
FAKE_DU_DIR="$TMP/du-fixed" GABI98_ANSWERS='disk4\nYES' run_wu x.img.xz --dry-run
if [ "$RC" -eq 2 ]; then pass "fixed disk: YES refused with exit 2"; else
  fail "fixed YES exit $RC";
  echo "$OUT";
fi
assert_contains "$OUT" "type ERASE" "fixed disk asks for ERASE"
assert_contains "$OUT" "EXAMS" "fixed disk shows the volume name"
assert_contains "$OUT" "3 items" "fixed disk shows the item count"
FAKE_DU_DIR="$TMP/du-fixed" GABI98_ANSWERS='disk4\nERASE' run_wu x.img.xz --dry-run
if [ "$RC" -eq 0 ]; then pass "fixed disk: ERASE accepted in dry-run"; else
  fail "fixed ERASE exit $RC";
  echo "$OUT";
fi
assert_contains "$OUT" "dd of=/dev/rdisk4 bs=4m" "fixed disk ERASE prints dd"

# (d2) fixed disk whose volumes are already unmounted (e.g. after a failed first attempt):
# the ERASE prompt must still appear instead of the script dying in the volume loop
mk_scenario "$TMP/du-fixed-unmounted" $((1000 * GB)) Fixed ""
FAKE_DU_DIR="$TMP/du-fixed-unmounted" GABI98_ANSWERS='disk4\nERASE' run_wu x.img.xz --dry-run
if [ "$RC" -eq 0 ]; then pass "unmounted fixed disk: dry run completes"; else
  fail "unmounted fixed disk exit $RC";
  echo "$OUT";
fi
assert_contains "$OUT" "type ERASE" "unmounted fixed disk asks for ERASE"
assert_contains "$OUT" "dd of=/dev/rdisk4 bs=4m" "unmounted fixed disk ERASE prints dd"

# removable but holding files also needs ERASE
FAKE_DU_DIR="$TMP/du-removable-full" GABI98_ANSWERS='disk4\nYES' run_wu x.img.xz --dry-run
if [ "$RC" -eq 2 ]; then pass "non-empty removable volume needs ERASE"; else
  fail "removable-full exit $RC"
fi
assert_contains "$OUT" "type ERASE" "non-empty removable asks for ERASE"

# unreadable mount point counts as non-empty (needs ERASE)
mk_scenario "$TMP/du-unreadable" $((32 * GB)) Removable "$TMP/vol-locked"
mkdir -p "$TMP/vol-locked"; touch "$TMP/vol-locked/x"; chmod 000 "$TMP/vol-locked"
FAKE_DU_DIR="$TMP/du-unreadable" GABI98_ANSWERS='disk4\nYES' run_wu x.img.xz --dry-run
if [ -n "$(find "$TMP/vol-locked" -mindepth 1 -maxdepth 1 2>/dev/null)" ]; then
  echo "skip - running as a user that can read mode 000 folders"
else
  if [ "$RC" -eq 2 ]; then pass "unreadable volume: YES refused"; else fail "unreadable exit $RC"; fi
  assert_contains "$OUT" "type ERASE" "unreadable volume asks for ERASE"
  assert_contains "$OUT" "unreadable" "unreadable volume is labelled"
fi
chmod 755 "$TMP/vol-locked"
mk_scenario "$TMP/du-gone" $((32 * GB)) Removable "$TMP/does-not-exist"
FAKE_DU_DIR="$TMP/du-gone" GABI98_ANSWERS='disk4\nYES' run_wu x.img.xz --dry-run
if [ "$RC" -eq 2 ]; then pass "missing mount point: YES refused"; else fail "gone exit $RC"; fi

# APFS stick: volumes live on the synthesized disk5
mk_apfs() { # DIR MOUNTPOINT
  mk_scenario "$1" $((32 * GB)) Removable ""
  cat > "$1/list" <<LIST
/dev/disk4 (external, physical):
   #:                       TYPE NAME                    SIZE       IDENTIFIER
   0:      GUID_partition_scheme                        *31.9 GB    disk4
   1:                 Apple_APFS Container disk5         31.9 GB    disk4s1

/dev/disk5 (synthesized):
   #:                       TYPE NAME                    SIZE       IDENTIFIER
   0:      APFS Container Scheme -                      +31.9 GB    disk5
   1:                APFS Volume EXAMS                   1.0 MB     disk5s1
LIST
  cat > "$1/list-disk5" <<LIST
/dev/disk5 (synthesized):
   #:                       TYPE NAME                    SIZE       IDENTIFIER
   0:      APFS Container Scheme -                      +31.9 GB    disk5
   1:                APFS Volume EXAMS                   1.0 MB     disk5s1
LIST
  printf '   Device Identifier:         disk4s1\n   Mount Point:               Not applicable (no file system)\n' > "$1/info-disk4s1"
  printf '   Device Identifier:         disk5s1\n   Volume Name:               EXAMS\n   Mount Point:               %s\n' "$2" > "$1/info-disk5s1"
}
mk_apfs "$TMP/du-apfs-full" "$TMP/vol-exams"
FAKE_DU_DIR="$TMP/du-apfs-full" GABI98_ANSWERS='disk4\nYES' run_wu x.img.xz --dry-run
if [ "$RC" -eq 2 ]; then pass "APFS stick with files: YES refused"; else fail "apfs full exit $RC"; fi
assert_contains "$OUT" "type ERASE" "APFS stick with files asks for ERASE"
assert_contains "$OUT" "3 items" "APFS volume item count shown"
FAKE_DU_DIR="$TMP/du-apfs-full" GABI98_ANSWERS='disk4\nERASE' run_wu x.img.xz --dry-run
if [ "$RC" -eq 0 ]; then pass "APFS stick with files: ERASE accepted"; else fail "apfs erase exit $RC"; fi
mk_apfs "$TMP/du-apfs-empty" "$TMP/vol-empty"
FAKE_DU_DIR="$TMP/du-apfs-empty" GABI98_ANSWERS='disk4\nYES' run_wu x.img.xz --dry-run
if [ "$RC" -eq 0 ]; then pass "APFS stick, empty volume: YES accepted"; else fail "apfs empty exit $RC"; fi

# disk not in the external list is refused
FAKE_DU_DIR="$TMP/du-stick" GABI98_ANSWERS='' run_wu x.img.xz disk7 --dry-run
if [ "$RC" -eq 2 ]; then pass "unlisted disk refused"; else
  fail "unlisted exit $RC"
fi
assert_contains "$OUT" "refused: not an external physical disk" "unlisted disk message"

# no external disk at all
mkdir -p "$TMP/du-none"; : > "$TMP/du-none/list"
FAKE_DU_DIR="$TMP/du-none" GABI98_ANSWERS='' run_wu x.img.xz --dry-run
if [ "$RC" -eq 2 ]; then pass "no external disk refused"; else
  fail "no-disk exit $RC"
fi
assert_contains "$OUT" "refused: no external disk" "no-disk message"

# test hooks are ignored without --dry-run: stubs on PATH (not hooks) stand in for
# diskutil, xz and sudo so a regression could never touch a real disk
mkdir -p "$TMP/realbin"
cp "$TMP/fake-diskutil" "$TMP/realbin/diskutil"
cat > "$TMP/hook-diskutil" <<'STUB'
#!/bin/sh
echo "hook diskutil $*" >> "$FAKE_DU_DIR/hook-used"; exit 1
STUB
cat > "$TMP/realbin/xz" <<'STUB'
#!/bin/sh
if [ "$1" = --robot ]; then printf 'totals\t1\t1\t10\t%s\n' 1048576; exit 0; fi
echo "xz $*" >> "$FAKE_DU_DIR/unexpected"; exit 1
STUB
cat > "$TMP/realbin/sudo" <<'STUB'
#!/bin/sh
echo "sudo $*" >> "$FAKE_DU_DIR/unexpected"; exit 1
STUB
chmod +x "$TMP/realbin/diskutil" "$TMP/hook-diskutil" "$TMP/realbin/xz" "$TMP/realbin/sudo"
: > "$TMP/real.img.xz"
rm -f "$TMP/du-stick/unexpected" "$TMP/du-stick/hook-used"
if OUT=$(PATH="$TMP/realbin:$PATH" FAKE_DU_DIR="$TMP/du-stick" GABI98_ANSWERS='disk4\nYES' \
    GABI98_FAKE_IMG_SIZE=1 GABI98_FAKE_DISKUTIL="$TMP/hook-diskutil" \
    bash "$WU" "$TMP/real.img.xz" < /dev/null 2>&1); then RC=0; else RC=$?; fi
if [ "$RC" -eq 2 ]; then pass "write-usb without --dry-run ignores GABI98_ANSWERS (exit 2)"; else
  fail "write-usb hooks without --dry-run exit $RC"; echo "$OUT"
fi
assert_contains "$OUT" "aborted" "write-usb without --dry-run aborts at the prompt"
assert_contains "$OUT" "ignored without --dry-run" "write-usb warns about the ignored hooks"
if [ ! -e "$TMP/du-stick/unexpected" ] && [ ! -e "$TMP/du-stick/hook-used" ]; then
  pass "write-usb without --dry-run ran no mutator and no hook"
else
  fail "write-usb without --dry-run: $(cat "$TMP/du-stick/unexpected" "$TMP/du-stick/hook-used" 2>/dev/null)"
fi

# help, missing image
if OUT=$(bash "$WU" -h 2>&1); then pass "write-usb -h exits 0"; else fail "write-usb -h"; fi
assert_contains "$OUT" "Usage:" "write-usb usage line"
unset GABI98_FAKE_IMG_SIZE
FAKE_DU_DIR="$TMP/du-stick" GABI98_ANSWERS='disk4\nYES' run_wu "$TMP/nope.img.xz" --dry-run
if [ "$RC" -ne 0 ]; then pass "missing image fails"; else
  fail "missing image exit 0"
fi
assert_contains "$OUT" "image not found" "missing image message"

# ---- (f) tools/download.sh with stub gh ----
DL="$ROOT/tools/download.sh"
mkdir -p "$TMP/ghbin"
cat > "$TMP/ghbin/gh" <<'STUB'
#!/bin/sh
echo "gh $*" >> "$GH_LOG"
case "$1 $2" in
  "auth status") exit 0 ;;
  "run list") printf '%s\n' 60000000001 50705881598 ;;
  "api "*)
    case "$2" in
      *runs/50705881598/artifacts) if [ "${GH_NO_ART:-0}" = 1 ]; then echo 0; else echo 1; fi ;;
      *) echo 0 ;;
    esac ;;
  "run download")
    shift 3
    while [ $# -gt 0 ]; do
      if [ "$1" = "-D" ]; then dir=$2; fi
      shift
    done
    mkdir -p "$dir"
    printf 'image-bytes' > "$dir/gabi98-2026-12-20.img.xz"
    if [ "${GH_CORRUPT:-0}" = 1 ]; then
      echo "0000000000000000000000000000000000000000000000000000000000000000  gabi98-2026-12-20.img.xz" > "$dir/gabi98-2026-12-20.img.xz.sha256"
    else
      (cd "$dir" && shasum -a 256 gabi98-2026-12-20.img.xz > gabi98-2026-12-20.img.xz.sha256)
    fi
    echo manifest > "$dir/manifest.txt" ;;
  *) exit 1 ;;
esac
STUB
chmod +x "$TMP/ghbin/gh"
export GH_LOG="$TMP/gh.log"
: > "$GH_LOG"
if OUT=$(PATH="$TMP/ghbin:$PATH" bash "$DL" "$TMP/dl" 2>"$TMP/dl.err"); then
  if [ "$OUT" = "$TMP/dl/gabi98-2026-12-20.img.xz" ]; then pass "download prints only the img.xz path"; else
    fail "download stdout: $OUT"
  fi
  if [ -f "$TMP/dl/gabi98-2026-12-20.img.xz" ]; then pass "download leaves the image in DEST"; else
    fail "download image missing"
  fi
else
  fail "download exits 0"; cat "$TMP/dl.err"
fi
assert_contains "$(cat "$GH_LOG")" "run list -R gabimansoure-coder/gabi98 --workflow build.yml --status success --limit 20" "download queries latest successful run"
assert_contains "$(cat "$GH_LOG")" "run download 50705881598" "download fetches that run"
# an older image in DEST is removed once the new one is verified
mkdir -p "$TMP/dl5"
printf 'old' > "$TMP/dl5/gabi98-2026-12-01.img.xz"
printf 'old' > "$TMP/dl5/gabi98-2026-12-01.img.xz.sha256"
printf 'keep' > "$TMP/dl5/notes.txt"
if PATH="$TMP/ghbin:$PATH" bash "$DL" "$TMP/dl5" >/dev/null 2>"$TMP/dl5.err"; then
  if [ ! -e "$TMP/dl5/gabi98-2026-12-01.img.xz" ] && [ ! -e "$TMP/dl5/gabi98-2026-12-01.img.xz.sha256" ]; then
    pass "download removes the older image and its checksum"
  else
    fail "download left the older image in DEST"
  fi
  if [ -f "$TMP/dl5/gabi98-2026-12-20.img.xz" ] && [ -f "$TMP/dl5/gabi98-2026-12-20.img.xz.sha256" ] && [ -f "$TMP/dl5/notes.txt" ]; then
    pass "download keeps the new image, its checksum and other files"
  else
    fail "download removed too much: $(find "$TMP/dl5" -type f)"
  fi
else
  fail "download with an older image exits 0"; cat "$TMP/dl5.err"
fi
if GH_NO_ART=1 PATH="$TMP/ghbin:$PATH" bash "$DL" "$TMP/dl4" >/dev/null 2>"$TMP/dl4.err"; then
  fail "download fails when no run has the image"
else
  assert_contains "$(cat "$TMP/dl4.err")" "gabi98-image artifact" "download says no run carries the image"
fi
if GH_CORRUPT=1 PATH="$TMP/ghbin:$PATH" bash "$DL" "$TMP/dl2" >/dev/null 2>&1; then
  fail "download accepts a bad checksum"
else
  pass "download fails on checksum mismatch"
fi
if OUT=$(/usr/bin/env PATH="$TMP/empty" /bin/bash "$DL" "$TMP/dl3" 2>&1); then
  fail "download without gh exits non-zero"
else
  assert_contains "$OUT" "brew install gh" "download tells how to install gh"
fi

if [ "$FAILS" -ne 0 ]; then
  echo "$FAILS test(s) failed"
  exit 1
fi
echo "all script tests passed"
