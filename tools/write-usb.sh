#!/usr/bin/env bash
# Usage: write-usb.sh IMG_XZ [diskN] [--dry-run]
# Writes the Gabi98 image to an external disk on macOS after explicit confirmation.
# Exit codes: 0 ok, 1 error, 2 refused or aborted.
# Test hooks, honoured only with --dry-run: GABI98_FAKE_DISKUTIL=path, GABI98_FAKE_IMG_SIZE=bytes,
# GABI98_ANSWERS='disk4\nYES'. A real write ignores them (with a warning).
set -euo pipefail

usage() { echo "Usage: write-usb.sh IMG_XZ [diskN] [--dry-run]"; }
refuse() { echo "refused: $1" >&2; exit 2; }

IMG=
DISK=
DRY=0
for a in "$@"; do
  case "$a" in
    -h|--help) usage; exit 0 ;;
    --dry-run) DRY=1 ;;
    *) if [ -z "$IMG" ]; then IMG=$a; elif [ -z "$DISK" ]; then DISK=$a; else usage >&2; exit 1; fi ;;
  esac
done
[ -n "$IMG" ] || { usage >&2; exit 1; }

FAKE_DISKUTIL=
FAKE_IMG_SIZE=
ANSWERS=
if [ "$DRY" = 1 ]; then
  FAKE_DISKUTIL=${GABI98_FAKE_DISKUTIL:-}
  FAKE_IMG_SIZE=${GABI98_FAKE_IMG_SIZE:-}
  ANSWERS=${GABI98_ANSWERS:-}
elif [ -n "${GABI98_ANSWERS:-}" ] || compgen -e | grep '^GABI98_FAKE_' >/dev/null; then
  echo "warning: test hooks GABI98_FAKE_* / GABI98_ANSWERS are set; ignored without --dry-run" >&2
fi

DISKUTIL=${FAKE_DISKUTIL:-diskutil}
dutil() { "$DISKUTIL" "$@"; }

norm_disk() { # accepts disk4, /dev/disk4, /dev/rdisk4
  local d=${1#/dev/}
  d=${d#r}
  case "$d" in
    disk[0-9]*) case "${d#disk}" in *[!0-9]*) return 1 ;; esac; echo "$d" ;;
    *) return 1 ;;
  esac
}

info_field() { # DEVICE REGEX  -> value after "Field:"
  dutil info "/dev/$1" 2>/dev/null | sed -n "s/^ *$2: *//p" | head -1
}

volumes_in() { # DISK  (stdin: diskutil list text) -> ids diskNsM of that disk
  awk -v d="/dev/$1" '
    /^\/dev\// { cur = ($1 == d) }
    cur && $NF ~ ("^" substr(d, 6) "s[0-9]+$") { print $NF }'
}

# Volumes of DISK: its own slices, plus the slices of any APFS container it holds
# (the mounted volumes of an APFS disk live on the synthesized disk, not on DISK).
volumes_of() { # DISK  (reads the cached external list)
  local m
  printf '%s\n' "$LIST" | volumes_in "$1"
  for m in $(printf '%s\n' "$LIST" | awk -v d="/dev/$1" '
      /^\/dev\// { cur = ($1 == d) }
      cur { for (i = 1; i < NF; i++) if ($i == "Container" && $(i + 1) ~ /^disk[0-9]+$/) print $(i + 1) }'); do
    dutil list "$m" | volumes_in "$m"
  done
}

# Prints the number of top-level entries, or "?" when the folder cannot be read.
count_items() {
  local out
  # shellcheck disable=SC2012 # only the number of entries matters, not their names
  out=$(ls -A "$1" 2>/dev/null) || { echo "?"; return; }
  if [ -z "$out" ]; then echo 0; else printf '%s\n' "$out" | wc -l | tr -d ' '; fi
}

# Prints one line per mounted volume of DISK: "ID|NAME|MOUNTPOINT|ITEMS"
mounted_volumes() {
  local v mp name
  for v in $(volumes_of "$1"); do
    mp=$(info_field "$v" "Mount Point")
    case "$mp" in /*) ;; *) continue ;; esac
    name=$(info_field "$v" "Volume Name")
    echo "$v|$name|$mp|$(count_items "$mp")"
  done
}

items_text() { if [ "$1" = "?" ]; then echo "unreadable (treated as non-empty)"; else echo "$1 items"; fi; }

if [ -z "$FAKE_IMG_SIZE" ]; then
  command -v xz >/dev/null 2>&1 || { echo "xz is missing: brew install xz" >&2; exit 1; }
fi

if [ -n "$FAKE_IMG_SIZE" ]; then
  IMG_BYTES=$FAKE_IMG_SIZE
else
  [ -f "$IMG" ] || { echo "image not found: $IMG" >&2; exit 1; }
  IMG_BYTES=$(xz --robot --list "$IMG" | awk '$1 == "totals" { print $5 }')
  [ -n "$IMG_BYTES" ] || { echo "cannot read the image size from $IMG" >&2; exit 1; }
fi

if [ -n "$ANSWERS" ]; then
  exec 0< <(printf '%b\n' "$ANSWERS")
fi

LIST=$(dutil list external physical)
CANDIDATES=$(printf '%s\n' "$LIST" | sed -n 's|^/dev/\(disk[0-9][0-9]*\) (external, physical).*|\1|p')
[ -n "$CANDIDATES" ] || refuse "no external disk found"

check_disk() { # DISKID : refuses unsafe disks, sets DISK_BYTES
  [ "$1" != disk0 ] || refuse "internal disk"
  printf '%s\n' "$CANDIDATES" | grep -qx "$1" || refuse "not an external physical disk"
  DISK_BYTES=$(dutil info "/dev/$1" | grep -E '^ *(Disk|Total) Size:' | sed -n 's/.*(\([0-9][0-9]*\) Bytes).*/\1/p' | head -1)
  [ -n "$DISK_BYTES" ] || { echo "cannot read the size of $1" >&2; exit 1; }
  [ "$DISK_BYTES" -ge "$IMG_BYTES" ] || refuse "disk too small ($DISK_BYTES bytes, image needs $IMG_BYTES)"
}

if [ -n "$DISK" ]; then
  DISK=$(norm_disk "$DISK") || refuse "bad disk id"
  check_disk "$DISK"
fi

echo "External disks:"
printf '%s\n' "$LIST"
for c in $CANDIDATES; do
  mounted_volumes "$c" | while IFS='|' read -r id name mp items; do
    echo "  $c: volume $id \"$name\" mounted at $mp holds $(items_text "$items")"
  done
done
echo

printf 'Type the id of the disk to ERASE (for example disk4): '
read -r TYPED || TYPED=
echo
TYPED=$(norm_disk "$TYPED") || { echo "aborted" >&2; exit 2; }
if [ -n "$DISK" ] && [ "$TYPED" != "$DISK" ]; then echo "aborted" >&2; exit 2; fi
DISK=$TYPED
check_disk "$DISK"

WORD=YES
REASON=
if [ "$(info_field "$DISK" "Removable Media")" = Fixed ]; then
  WORD=ERASE
  REASON="$DISK reports Removable Media: Fixed (a hard disk, not a USB stick)."
fi
VOLS=$(mounted_volumes "$DISK")
NONEMPTY=$(printf '%s\n' "$VOLS" | awk -F'|' '$4 == "?" || $4 > 0')
if [ -n "$NONEMPTY" ]; then
  WORD=ERASE
  REASON="${REASON:+$REASON }$DISK holds files."
fi
if [ "$WORD" = ERASE ]; then
  echo "WARNING: $REASON"
  printf '%s\n' "$VOLS" | while IFS='|' read -r id name mp items; do
    if [ -n "$id" ]; then echo "  volume \"$name\" ($id) at $mp: $(items_text "$items")"; fi
  done
  printf 'Everything on %s will be destroyed. To continue, type ERASE: ' "$DISK"
else
  printf 'ALL DATA on %s will be destroyed. To continue, type YES: ' "$DISK"
fi
read -r ANSWER || ANSWER=
echo
[ "$ANSWER" = "$WORD" ] || { echo "aborted" >&2; exit 2; }

QIMG=$(printf '%q' "$IMG")
if [ "$DRY" = 1 ]; then
  echo "dry run, nothing is executed. Commands:"
  echo "diskutil unmountDisk force /dev/$DISK"
  echo "xz -dc $QIMG | sudo dd of=/dev/r$DISK bs=4m status=progress"
  echo "sync"
  echo "diskutil eject /dev/$DISK"
  exit 0
fi

dutil unmountDisk force "/dev/$DISK"
xz -dc "$IMG" | sudo dd of="/dev/r$DISK" bs=4m status=progress
sync
dutil eject "/dev/$DISK"
echo "done: the stick is written and ejected."
