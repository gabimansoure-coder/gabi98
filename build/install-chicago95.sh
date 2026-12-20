#!/bin/bash
# Install the pinned Chicago95 theme into DESTDIR, strip every Microsoft-derived
# file, apply the Win98 patches and drop in our generated assets.
# Usage: install-chicago95.sh DESTDIR ASSETS_DIR
#   ASSETS_DIR is the output of: python3 build/render-assets.py ASSETS_DIR
# Linux only (GNU coreutils, make, git, zip, patch, python3 with Pillow).
# CHICAGO95_SRC=/path reuses an existing checkout (it must be at the pinned commit).
set -euo pipefail

PINNED=5da19b8b1e2a886ebf6628403023d5fac3acc3ee
REPO_URL=https://github.com/grassmunk/Chicago95.git
FORBIDDEN='(win9[58]|windows|microsoft|msft|w95|branding_w95)'

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
PATCH_DIR=$HERE/../config/chicago95-98/patches

die() { echo "install-chicago95: $*" >&2; exit 1; }
log() { echo "== $*"; }

# Fetch exactly the pinned commit into $1.
fetch_chicago95() {
  local dir=$1
  mkdir -p "$dir"
  git -C "$dir" init -q
  git -C "$dir" remote add origin "$REPO_URL"
  git -C "$dir" fetch -q --depth 1 origin "$PINNED"
  git -C "$dir" checkout -q FETCH_HEAD
  [ "$(git -C "$dir" rev-parse HEAD)" = "$PINNED" ] || die "checkout is not $PINNED"
}

# Run only the allowed Makefile targets, copy the cursors, then the Cronyx bitmap fonts.
# install_cursors is not usable at the pinned commit: the Makefile looks for
# "Cursors/Chicago95 Animated Hourglass Cursors" (spaces) but the tree has underscores.
# So the cursor themes are copied directly, exactly what that target does.
install_subset() {
  local src=$1 dest=$2 d
  make -C "$src" DESTDIR="$dest" prefix=/usr install_fonts install_gtk_theme install_icons
  install -dm0755 "$dest/usr/share/icons"
  for d in "$src"/Cursors/*/; do
    cp -pr "${d%/}" "$dest/usr/share/icons/"
  done
  [ -d "$dest/usr/share/icons/Chicago95_Cursor_White" ] || die "cursor theme Chicago95_Cursor_White missing"
  find "$dest"/usr/share/icons/Chicago95_* ! -type d -exec chmod 0644 {} +
  install -dm0755 "$dest/usr/share/fonts/X11/cronyx"
  install -m0644 -t "$dest/usr/share/fonts/X11/cronyx" "$src"/Fonts/bitmap/cronyx-cyrillic/*.otb
}

# Delete everything whose path matches the forbidden pattern, plus all stock
# branding banners and misc/. Dangling icon symlinks left behind are removed too.
strip_forbidden() {
  local dest=$1 theme=$1/usr/share/themes/Chicago95
  # gtk-3.0/gtk.css imports "gtk-scrolledwindows.css": the name contains "windows",
  # so rename the file and its @import instead of deleting it.
  if [ -f "$theme/gtk-3.0/gtk-scrolledwindows.css" ]; then
    mv "$theme/gtk-3.0/gtk-scrolledwindows.css" "$theme/gtk-3.0/gtk-scrolled.css"
    sed -i 's/gtk-scrolledwindows\.css/gtk-scrolled.css/' "$theme/gtk-3.0/gtk.css"
    grep -q 'gtk-scrolled\.css' "$theme/gtk-3.0/gtk.css" || die "gtk.css import rename failed"
  fi
  rm -rf "$theme/misc"
  [ ! -e "$theme/misc" ] || die "misc/ still exists"
  find "$theme" -path '*/assets/branding_*' -delete
  (cd "$dest" && find . -depth -regextype posix-extended -iregex ".*$FORBIDDEN.*" -exec rm -rf {} +)
  find "$dest/usr/share/icons" -xtype l -delete
  local bad
  bad=$(cd "$dest" && find . | grep -Ei "$FORBIDDEN" || true)
  [ -z "$bad" ] || die "forbidden paths remain: $bad"
}

# Apply patches/*.patch to the theme; dry-run first so drift fails loudly.
apply_patches() {
  local dest=$1 theme=$1/usr/share/themes/Chicago95 p
  for p in "$PATCH_DIR"/*.patch; do
    log "patch $(basename "$p")"
    patch -p1 --dry-run -d "$theme" < "$p" > /dev/null || die "$(basename "$p") no longer applies"
    patch -p1 -d "$theme" < "$p"
  done
}

# Our generated title bars, whisker banner, Internet icon and Start buttons.
install_our_assets() {
  local dest=$1 assets=$2 theme=$1/usr/share/themes/Chicago95 n s v
  for n in 1 2 3 4 5; do
    for s in active inactive; do
      [ -f "$theme/xfwm4/title-$n-$s.xpm" ] || die "Chicago95 has no xfwm4/title-$n-$s.xpm to replace"
      install -m0644 "$assets/xfwm4/title-$n-$s.xpm" "$theme/xfwm4/title-$n-$s.xpm"
    done
  done
  # Not in Chicago95: xfwm4 stretches these over the whole title bar.
  for s in active inactive; do
    install -m0644 "$assets/xfwm4/title-$s-stretch.xpm" "$theme/xfwm4/title-$s-stretch.xpm"
  done
  for v in 3.22 3.24; do
    install -Dm0644 "$assets/whisker/branding_98.png" "$theme/gtk-$v/assets/branding_98.png"
  done
  for n in 16 32 48; do
    install -Dm0644 "$assets/icons/gabi98-internet-$n.png" \
      "$dest/usr/share/icons/Chicago95/apps/$n/gabi98-internet.png"
  done
  install -Dm0644 "$assets/icons/start-button-16.png" "$dest/usr/share/gabi98/start-button.png"
  install -Dm0644 "$assets/icons/start-button-32.png" "$dest/usr/share/gabi98/start-button-32.png"
}

# Replace the distro/start logos in every Chicago95 icon theme with scaled copies
# of our logo, keeping file names (PNG scaled; SVG wraps a 48px PNG).
replace_logo_icons() {
  local dest=$1 assets=$2
  python3 - "$dest/usr/share/icons" "$assets/icons/gabi98-logo-48.png" <<'PY'
import base64, io, os, re, sys
from PIL import Image

icons, logo_path = sys.argv[1:3]
logo = Image.open(logo_path).convert("RGBA")
NAMES = re.compile(r"^(distributor-logo|start-here|xfdesktop-menu)\.(.+)$")
count = 0
for theme in sorted(os.listdir(icons)):
    if not theme.startswith("Chicago95"):
        continue
    for root, _dirs, files in os.walk(os.path.join(icons, theme)):
        for name in files:
            m = NAMES.match(name)
            if not m:
                continue
            path = os.path.join(root, name)
            ext = m.group(2)
            leaf = os.path.basename(root)
            size = int(leaf) if leaf.isdigit() else 48
            buf = io.BytesIO()
            logo.resize((size, size), Image.LANCZOS).save(buf, "PNG")
            if os.path.lexists(path):
                os.remove(path)  # may be a symlink: never write through it
            if ext == "png":
                data = buf.getvalue()
            elif ext == "svg":
                b64 = base64.b64encode(buf.getvalue()).decode()
                data = ('<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" '
                        'width="48" height="48" viewBox="0 0 %d %d"><image width="%d" height="%d" '
                        'xlink:href="data:image/png;base64,%s"/></svg>\n' % (size, size, size, size, b64)).encode()
            else:
                sys.exit("unexpected logo icon type: " + path)
            with open(path, "wb") as f:
                f.write(data)
            count += 1
if count == 0:
    sys.exit("no logo icons found to replace")
print("replaced %d logo icons" % count)
PY
}

# alias=source: Icon= names our overlay uses that Chicago95 may lack, and the
# Chicago95 icon each should look like. Created as relative symlinks next to the
# source, in every size directory where the source exists, only when absent.
ICON_ALIASES=(
  org.xfce.mousepad=accessories-text-editor
  galculator=accessories-calculator
  org.gnome.Mines=applications-games
  org.xfce.taskmanager=utilities-system-monitor
  org.xfce.settings.manager=preferences-system
  org.xfce.thunar=system-file-manager
  thunderbird=internet-mail
  libreoffice-writer=x-office-document
  multimedia-video-player=applications-multimedia
)

add_icon_aliases() {
  local icons=$1/usr/share/icons/Chicago95 pair name from f dir base ext
  for pair in "${ICON_ALIASES[@]}"; do
    name=${pair%%=*}
    from=${pair#*=}
    while IFS= read -r f; do
      dir=$(dirname "$f")
      base=$(basename "$f")
      ext=${base#"$from".}
      if [ -z "$(find "$dir" -maxdepth 1 -name "$name.*" -print -quit)" ]; then
        ln -s "$base" "$dir/$name.$ext"
      fi
    done < <(find "$icons" \( -type f -o -type l \) -name "$from.*")
    [ -n "$(find "$icons" -name "$name.*" -print -quit)" ] || die "icon alias $name has no source $from"
  done
}

# The LibreOffice icon set (build.sh needs 7za, so zip it directly).
build_libreoffice_iconset() {
  local src=$1 dest=$2
  local iconset=$src/Extras/libreoffice-chicago95-iconset/Chicago95-theme/iconsets/c95
  local out=$dest/usr/lib/libreoffice/share/config/images_chicago95.zip
  [ -d "$iconset" ] || die "icon set directory missing: $iconset"
  mkdir -p "$(dirname "$out")"
  rm -f "$out"
  (cd "$iconset" && zip -qr "$out" .)
  [ -s "$out" ] || die "images_chicago95.zip is empty"
}

write_commit_marker() {
  local dest=$1
  mkdir -p "$dest/usr/share/gabi98"
  echo "$PINNED" > "$dest/usr/share/gabi98/CHICAGO95_COMMIT"
}

main() {
  [ $# -eq 2 ] || die "usage: $0 DESTDIR ASSETS_DIR"
  local dest assets src
  dest=$(mkdir -p "$1" && cd "$1" && pwd)
  assets=$(cd "$2" && pwd)
  tmp=$(mktemp -d)  # global: the EXIT trap runs after main returns
  trap 'rm -rf "$tmp"' EXIT
  if [ -n "${CHICAGO95_SRC:-}" ]; then
    src=$CHICAGO95_SRC
    [ "$(git -C "$src" rev-parse HEAD)" = "$PINNED" ] || die "CHICAGO95_SRC is not at $PINNED"
  else
    src=$tmp/Chicago95
    log "fetch Chicago95 $PINNED"
    fetch_chicago95 "$src"
  fi
  log "install subset"; install_subset "$src" "$dest"
  log "strip forbidden"; strip_forbidden "$dest"
  log "apply patches"; apply_patches "$dest"
  log "our assets"; install_our_assets "$dest" "$assets"
  log "logo icons"; replace_logo_icons "$dest" "$assets"
  log "icon aliases"; add_icon_aliases "$dest"
  log "LibreOffice icon set"; build_libreoffice_iconset "$src" "$dest"
  write_commit_marker "$dest"
  log "done"
}

main "$@"
