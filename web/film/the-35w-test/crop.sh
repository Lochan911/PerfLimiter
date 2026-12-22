#!/bin/sh
# Turns the app's own 6x snapshots into this film's stills. Usage: crop.sh <snapshot folder>   (needs ImageMagick)
# Snapshots: see web/README.md, "New app pictures", with three changes in the scratch copy only: scale `k` 6 instead of 4,
# and in state(): model.helperReachable = true, model.config.gpuReferenceWatts = 70 (the calibrated value of the test Mac, so 50% reads 35 W).
# Run it with PERFLIMITER_SNAPSHOT_OVERCLOCK=off PERFLIMITER_SNAPSHOT_TABS=check and a temporary CFFIXED_USER_HOME.
set -e
out="$(dirname "$0")/stills"; mkdir -p "$out"
for n in p-linked p-gpu100 p-gpu90 p-gpu80 p-gpu70 p-gpu60 p-gpu50 p-on; do
  # Snapshots draw a switch without its tint, so the "on" picture gets the app's own amber (1, .62, .1).
  if [ $n = p-on ]; then set -- "$1" -fill '#ff9e1a' -draw 'roundrectangle 1386,433.5 1613,561.5 64,64' -fill white -draw 'circle 1549.5,497.5 1549.5,556'; else set -- "$1"; fi
  src="$1/$n.png"; keep="$1"; shift
  magick "$src" "$@" -crop 2160x1980+0+18 +repage -quality 88 -define webp:method=6 "$out/$n.webp"; set -- "$keep"
done
magick "$1/settings-check.png" -crop 4320x750+300+255 +repage -resize 2880x -quality 88 "$out/check.webp"
