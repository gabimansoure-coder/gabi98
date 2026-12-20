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

# ---- (c) gabi98-hidpi picks scale from the primary width ----
HIDPI="$ROOT/config/overlay/usr/local/bin/gabi98-hidpi"
if OUT=$(GABI98_FAKE_WIDTH=2560 GABI98_DRYRUN=1 bash "$HIDPI" 2>&1); then
  assert_contains "$OUT" "/Gdk/WindowScalingFactor -n -t int -s 2" "hidpi 2560 wide uses scale 2"
  assert_contains "$OUT" "/Xft/DPI -n -t int -s 192" "hidpi 2560 wide uses 192 dpi"
else
  fail "hidpi 2560 dry-run exits 0"; echo "$OUT"
fi
if OUT=$(GABI98_FAKE_WIDTH=1366 GABI98_DRYRUN=1 bash "$HIDPI" 2>&1); then
  assert_contains "$OUT" "/Gdk/WindowScalingFactor -n -t int -s 1" "hidpi 1366 wide uses scale 1"
  assert_contains "$OUT" "/Xft/DPI -n -t int -s 96" "hidpi 1366 wide uses 96 dpi"
else
  fail "hidpi 1366 dry-run exits 0"; echo "$OUT"
fi

# ---- (d) gabi98-desktop-colour covers every output name ----
COLOUR="$ROOT/config/overlay/usr/local/bin/gabi98-desktop-colour"
if OUT=$(GABI98_FAKE_OUTPUTS="eDP-1-1 DP-3" GABI98_DRYRUN=1 bash "$COLOUR" 2>&1); then
  assert_contains "$OUT" "monitoreDP-1-1/workspace0/rgba1" "desktop colour covers eDP-1-1"
  assert_contains "$OUT" "monitorDP-3/workspace0/rgba1" "desktop colour covers DP-3"
  assert_contains "$OUT" "-t double -s 0 -t double -s 0.5 -t double -s 0.5 -t double -s 1" "desktop colour is 0 0.5 0.5 1"
else
  fail "desktop colour dry-run exits 0"; echo "$OUT"
fi

if [ "$FAILS" -ne 0 ]; then
  echo "$FAILS test(s) failed"
  exit 1
fi
echo "all script tests passed"
