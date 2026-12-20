# shellcheck shell=bash
# MS-DOS style prompt helpers for Gabi98. Only changes PS1 inside the MS-DOS Prompt window
# (gabi98-dosprompt sets GABI98_DOS=1); ordinary shells are left alone.
# Based on the prompt idea of Laszlo Szathmary (2011) as adapted in Chicago95 (GPL-3.0+).

msdos_pwd() {
  local dir=$PWD
  printf '%s\n' "${dir//\//\\}"
}

drive_letter() {
  # A: and B: stay reserved for floppies, so the first mounted disk is C:.
  local letters=(C D E F G H I J K L M N O P Q R S T U V W X Y Z)
  local devs thisdev n
  devs=$(df -x tmpfs -x devtmpfs -x efivarfs --output=source 2>/dev/null | tail -n +2)
  thisdev=$(df --output=source . 2>/dev/null | tail -n +2)
  if [ -z "$thisdev" ]; then
    echo C
    return
  fi
  n=$(printf '%s\n' "$devs" | grep -Fxn -- "$thisdev" | head -n 1 | cut -d: -f1)
  if [ -n "$n" ] && [ "$n" -ge 1 ] && [ "$n" -le 24 ]; then
    echo "${letters[n - 1]}"
  else
    echo C
  fi
}

if [ -n "${GABI98_DOS:-}" ]; then
  PS1='$(drive_letter):$(msdos_pwd)> '
fi
