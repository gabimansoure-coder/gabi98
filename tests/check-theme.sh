#!/bin/bash
# CI check (Linux): install the pinned Chicago95 into a temporary DESTDIR with
# build/install-chicago95.sh and assert that the Win98 patches are applied,
# no Microsoft-derived name survives, and every Icon= in the overlay resolves.
set -euo pipefail

REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
PINNED=5da19b8b1e2a886ebf6628403023d5fac3acc3ee
FORBIDDEN='win9[58]|windows|microsoft|msft|w95|branding_w95'

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
ROOT=$TMP/root
THEME=$ROOT/usr/share/themes/Chicago95
ICONS=$ROOT/usr/share/icons/Chicago95

pass() { echo "ok: $*"; }
fail() { echo "FAIL: $*" >&2; exit 1; }

echo "== generate assets and install =="
python3 "$REPO/build/render-assets.py" "$TMP/assets"
bash "$REPO/build/install-chicago95.sh" "$ROOT" "$TMP/assets"

echo "== forbidden names =="
bad=$(cd "$ROOT" && find . | grep -Ei "$FORBIDDEN" || true)
[ -z "$bad" ] || fail "forbidden paths under DESTDIR: $(echo "$bad" | head -5 | tr '\n' ' ')"
pass "no path matches $FORBIDDEN"

for p in usr/share/plymouth usr/share/sounds usr/share/backgrounds \
         usr/share/themes/Chicago95/misc; do
  [ ! -e "$ROOT/$p" ] || fail "$p must not exist"
  pass "$p absent"
done
bad=$(find "$THEME/gtk-3.0/assets" -name 'branding_*' ! -name branding_98.png)
[ -z "$bad" ] || fail "foreign branding images: $bad"
pass "only branding_98.png in gtk-3.0/assets"
for v in 3.22 3.24; do
  [ -f "$THEME/gtk-$v/assets/branding_98.png" ] || fail "gtk-$v/assets/branding_98.png missing"
  pass "gtk-$v/assets/branding_98.png present"
done

echo "== patches =="
for v in 3.22 3.24; do
  grep -q 'branding_98.png' "$THEME/gtk-$v/apps/whiskermenu.css" \
    || fail "gtk-$v whiskermenu.css does not use branding_98.png"
  pass "gtk-$v whiskermenu.css uses branding_98.png"
done
block=$(awk '/\.view header button label[ ,{]/{f=1} f{print} f&&/}/{exit}' "$THEME/gtk-3.0/gtk-viewports.css")
[ -n "$block" ] || fail "'.view header button label' block not found"
if grep -q 'margin-bottom: -' <<<"$block"; then fail "negative margin-bottom still in gtk-viewports.css"; fi
pass "no negative margin-bottom in .view header button label"
grep -q -- '-XfdesktopIconView-cell-text-width-proportion: 2.5;' "$THEME/gtk-3.0/apps/xfce.css" \
  || fail "apps/xfce.css lacks the desktop icon label width"
pass "desktop icon label width 2.5 in apps/xfce.css"

[ -f "$ROOT/usr/share/icons/Chicago95_Cursor_White/index.theme" ] || fail "cursor theme Chicago95_Cursor_White missing"
pass "cursor theme installed"

echo "== titles, commit marker, LibreOffice =="
grep -qi '#1084D0' "$THEME/xfwm4/title-3-active.xpm" || fail "title-3-active.xpm lacks #1084D0"
pass "title-3-active.xpm has #1084D0"
for n in 1 2 3 4 5; do
  for s in active inactive; do
    cmp -s "$TMP/assets/xfwm4/title-$n-$s.xpm" "$THEME/xfwm4/title-$n-$s.xpm" \
      || fail "title-$n-$s.xpm is not ours"
  done
done
pass "all ten title XPMs are ours"
for s in active inactive; do
  cmp -s "$TMP/assets/xfwm4/title-$s-stretch.xpm" "$THEME/xfwm4/title-$s-stretch.xpm" \
    || fail "title-$s-stretch.xpm is not ours"
done
pass "title-{active,inactive}-stretch.xpm installed"
[ "$(cat "$ROOT/usr/share/gabi98/CHICAGO95_COMMIT")" = "$PINNED" ] || fail "CHICAGO95_COMMIT is not $PINNED"
pass "CHICAGO95_COMMIT = $PINNED"
[ -s "$ROOT/usr/lib/libreoffice/share/config/images_chicago95.zip" ] || fail "images_chicago95.zip missing"
pass "images_chicago95.zip exists"
[ -f "$ROOT/usr/share/gabi98/start-button.png" ] || fail "start-button.png missing"
[ -f "$ROOT/usr/share/gabi98/start-button-32.png" ] || fail "start-button-32.png missing"
pass "start buttons present"
ls "$ROOT"/usr/share/fonts/X11/cronyx/*.otb >/dev/null || fail "cronyx fonts missing"
pass "cronyx fonts installed"
cmp -s "$ICONS/places/48/start-here.png" "$ICONS/places/48/distributor-logo.png" \
  || fail "places/48/start-here.png differs from distributor-logo.png (our logo)"
pass "start-here is our logo"

echo "== Icon= names resolve =="
names=$(grep -rhE '^Icon=' "$REPO/config/overlay" --include='*.desktop' | cut -d= -f2- | sort -u)
[ -n "$names" ] || fail "no Icon= found in overlay"
while IFS= read -r name; do
  case "$name" in /*) continue ;; esac
  if [ -z "$(find "$ICONS" -name "$name.*" -print -quit)" ]; then
    fail "Icon=$name does not resolve under Chicago95"
  fi
  pass "Icon=$name"
done <<<"$names"

echo "check-theme: all assertions passed"
