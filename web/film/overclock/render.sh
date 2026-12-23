#!/bin/zsh
# render.sh FILM FORMAT TEXTURES OUT FRAMES [options for scene.py]   Renders in pieces of about 100 s and gives the graphics chip back in between. Pictures that exist are kept.
here=${0:a:h}; film=$1 format=$2 tex=$3 out=$4 frames=$5; shift 5; tries=0
while true; do
  r=$($here/gpu.sh blender --background --factory-startup --python-exit-code 1 --python $here/scene.py -- --film $film --format $format --tex $tex --out $out --frames $frames --missing --seconds 100 "$@" 2>&1); echo "$r" | grep -E "PAUSE|DONE|rror|lock|memory|battery"
  echo "$r" | grep -q "ALL DONE" && exit 0; echo "$r" | grep -q "PAUSE" || { tries=$((tries+1)); [ $tries -gt 20 ] && exit 1; sleep 5; }; sleep 1
done
