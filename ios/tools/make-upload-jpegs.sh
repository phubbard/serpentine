#!/bin/bash
# Turn the captured PNG screenshots into the opaque JPEGs App Store Connect accepts.
#
# ASC rejects an alpha channel, and every one of our captures has one: `simctl io screenshot`
# writes RGBA, and a `screencapture -l <windowid>` of a Mac window writes RGBA too. The error ASC
# gives for it does not mention alpha, so this is worth doing by rule rather than by diagnosis.
#
# The 6.5" set is derived from the 6.9" captures rather than captured separately. The two aspect
# ratios are not identical (0.4603 against 0.4622), so this pads rather than stretches: a stretched
# screenshot is subtly wrong in a way reviewers do notice, and letterboxing at the top and bottom
# of a screenshot that is already mostly map is not.
#
# Usage: ios/tools/make-upload-jpegs.sh          # everything
#        ios/tools/make-upload-jpegs.sh 6.9      # one size
set -euo pipefail

cd "$(dirname "$0")/.."
root="AppStore/screenshots"
want="${1:-all}"

# The sizes ASC expects, as of 2026-12. A `case` rather than an associative array: macOS still
# ships bash 3.2, where `declare -A` silently becomes an indexed array and a key like "6.9" is
# then parsed as arithmetic.
dims() {
  case "$1" in
    6.9) echo "1320 2868" ;;
    6.5) echo "1284 2778" ;;
    13)  echo "2064 2752" ;;
    mac) echo "2880 1800" ;;
  esac
}

jpeg() { # src dst
  sips -s format jpeg -s formatOptions 90 "$1" --out "$2" >/dev/null
}

for size in 6.9 6.5 13 mac; do
  [ "$want" = all ] || [ "$want" = "$size" ] || continue
  read -r w h <<<"$(dims "$size")"
  src="$root/$size"
  out="$src/upload"
  mkdir -p "$out"

  # 6.5" has no captures of its own: it is the 6.9" set, padded to the narrower aspect.
  if [ "$size" = 6.5 ]; then
    src="$root/6.9"
  fi

  shopt -s nullglob
  pngs=("$src"/*.png)
  shopt -u nullglob
  if [ ${#pngs[@]} -eq 0 ]; then
    echo "  $size: no PNGs in $src — capture them first" >&2
    continue
  fi

  for png in "${pngs[@]}"; do
    name="$(basename "${png%.png}").jpg"
    dst="$out/$name"
    if [ "$size" = 6.5 ]; then
      tmp="$(mktemp -t serp-shot).jpg"
      jpeg "$png" "$tmp"
      # -p pads to exactly w x h on a white field rather than distorting the aspect.
      # sips prints a CGColor line to stderr for --padColor; it is noise, not a warning.
      sips -p "$h" "$w" --padColor FFFFFF "$tmp" --out "$dst" >/dev/null 2>&1
      rm -f "$tmp"
    else
      jpeg "$png" "$dst"
    fi
    got="$(sips -g pixelWidth -g pixelHeight "$dst" | awk '/pixel/{printf "%s ", $2}')"
    if [ "$got" != "$w $h " ]; then
      echo "  $size/$name: got ${got}want $w $h — ASC will refuse this" >&2
      exit 1
    fi
    # ASC rejects alpha; prove it is gone rather than assuming sips dropped it.
    if sips -g hasAlpha "$dst" | grep -q "hasAlpha: yes"; then
      echo "  $size/$name: still has an alpha channel" >&2
      exit 1
    fi
    echo "  $size/$name  ${w}x${h}"
  done
done
