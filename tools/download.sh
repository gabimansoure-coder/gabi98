#!/usr/bin/env bash
# Usage: download.sh [DEST]   (default ~/Downloads/gabi98)
# Downloads the image of the latest successful build, verifies its sha256 and
# prints the .img.xz path as the last line of stdout. Progress goes to stderr.
set -euo pipefail

REPO=gabimansoure-coder/gabi98

case "${1:-}" in
  -h|--help) echo "Usage: download.sh [DEST]   (default ~/Downloads/gabi98)"; exit 0 ;;
esac

command -v gh >/dev/null 2>&1 || { echo "gh is missing: brew install gh" >&2; exit 1; }
command -v shasum >/dev/null 2>&1 || { echo "shasum is missing" >&2; exit 1; }
gh auth status >/dev/null 2>&1 || { echo "gh is not logged in: run  gh auth login" >&2; exit 1; }

DEST=${1:-$HOME/Downloads/gabi98}
mkdir -p "$DEST"

# Newest successful run that really carries the image: workflow_dispatch runs with
# image_run skip the build job and only upload screenshots.
ID=
for RUN in $(gh run list -R "$REPO" --workflow build.yml --status success --limit 20 --json databaseId -q '.[].databaseId // empty'); do
  HAS=$(gh api "repos/$REPO/actions/runs/$RUN/artifacts" -q '[.artifacts[] | select(.name == "gabi98-image" and (.expired | not))] | length')
  if [ "${HAS:-0}" -gt 0 ]; then ID=$RUN; break; fi
done
[ -n "$ID" ] || { echo "no successful build with a gabi98-image artifact found for $REPO" >&2; exit 1; }
echo "downloading artifact gabi98-image of run $ID ..." >&2

# Stage inside DEST so older images there never get mixed into the check.
STAGE=$(mktemp -d "$DEST/.download.XXXXXX")
trap 'rm -rf "$STAGE"' EXIT
gh run download "$ID" -R "$REPO" -n gabi98-image -D "$STAGE" >&2

SUM=
for f in "$STAGE"/*.img.xz.sha256; do SUM=$f; done
[ -f "$SUM" ] || { echo "artifact has no .img.xz.sha256 file" >&2; exit 1; }
(cd "$STAGE" && shasum -a 256 -c "$(basename "$SUM")" >&2) || { echo "checksum mismatch, image is corrupt" >&2; exit 1; }

NAME=$(basename "$SUM" .sha256)
for f in "$STAGE"/*; do mv -f "$f" "$DEST/"; done
# Older images go, so the guide's gabi98-*.img.xz glob matches exactly one file.
for f in "$DEST"/gabi98-*.img.xz "$DEST"/gabi98-*.img.xz.sha256; do
  [ -e "$f" ] || continue
  case "$(basename "$f")" in
    "$NAME" | "$NAME.sha256") ;;
    *) rm -f "$f"; echo "removed older $(basename "$f")" >&2 ;;
  esac
done
echo "verified: $DEST/$NAME" >&2
echo "$DEST/$NAME"
