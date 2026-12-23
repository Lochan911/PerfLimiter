#!/bin/zsh
# One render at a time on this Mac: holds the shared lock folder $GPU_LOCK, waits for it, always gives it back. Not on battery, not with little memory.
L=${GPU_LOCK:-/tmp/perflimiter-film-gpu.lock}; n=0; until mkdir $L 2>/dev/null; do sleep 1; n=$((n+1)); [ $n -gt ${GPU_WAIT:-100} ] && echo "GPU lock busy" && exit 75; done; trap 'rmdir $L 2>/dev/null' EXIT INT TERM
free=$(memory_pressure | awk '/free percentage/{gsub("%","",$NF);print $NF}'); [ "$free" -lt 25 ] && echo "only $free% memory free" && exit 76; pmset -g batt | grep -q "AC Power" || { echo "on battery"; exit 78 }
"$@"
