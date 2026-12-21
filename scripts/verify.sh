#!/bin/bash
# Measures the effect of each limit level with a CPU / GPU stress load.
# Needs the helper installed. Usage: scripts/verify.sh
set -u
cd "$(dirname "$0")/.."
CTL=${CTL:-/usr/local/bin/plctl}
BENCH=${BENCH:-build/plbench}
OUT=${OUT:-build/verify}
mkdir -p "$OUT"

avg() { # file → averages of CPU%, cores, CPU W, GPU%, GPU W, cap, chip W, Mac W
  awk 'NR>1 && $1 ~ /s$/ { n++; c+=$2; k+=$3; cw+=$4; g+=$5; gw+=$6; cap=$7; sw+=$12; mw+=$13 }
       END { if (n) printf "cpu=%5.1f%% (%4.1f cores) cpuW=%5.1f  gpu=%5.1f%% gpuW=%5.1f cap=%-5s chipW=%5.1f macW=%5.1f", c/n, k/n, cw/n, g/n, gw/n, cap, sw/n, mw/n }' "$1"
}
bavg() { # bench log ("t=  3s  cpu= 5409.3 Mops/s  gpu=    0.0 GFLOP/s") → average of the last 6 lines
  tail -6 "$1" | sed -E 's/.*cpu= *([0-9.]+).*gpu= *([0-9.]+).*/\1 \2/' |
    awk '{ c+=$1; g+=$2; n++ } END { printf "bench: cpu %5.0f Mops/s  gpu %5.0f GFLOP/s", c/n, g/n }'
}
run() { # name, plctl-args, bench-mode
  local name=$1 mode=$3
  $CTL $2 >/dev/null
  $BENCH $mode 14 > "$OUT/$name.bench" &
  local b=$!
  sleep 6
  $CTL watch 6 --helper > "$OUT/$name.watch"
  $CTL pm > "$OUT/$name.pm"
  wait $b
  printf "%-14s %s  %s  pm: %s\n" "$name" "$(avg "$OUT/$name.watch")" "$(bavg "$OUT/$name.bench")" \
    "$(grep -E '^(CPU|GPU) Power' "$OUT/$name.pm" | tr '\n' ' ')"
}

# The app would push its own slider values if someone touched it mid-run: quit it while measuring.
APP_WAS_RUNNING=0
if pgrep -x PerfLimiter >/dev/null; then APP_WAS_RUNNING=1; osascript -e 'quit app "PerfLimiter"' >/dev/null 2>&1; sleep 2; fi
$CTL chip
echo "== CPU levels (GPU unlimited), 16-thread CPU load"
for l in 100 50 10; do run "cpu$l" "set --unlink --cpu $l --gpu 100" "cpu 16"; done
echo "== GPU levels (CPU unlimited), Metal matmul load"
for l in 100 50 10; do run "gpu$l" "set --unlink --cpu 100 --gpu $l" "gpu"; done
echo "== Linked, CPU+GPU load"
for l in 100 50 10; do run "all$l" "set --link --cpu $l" "both"; done
echo "== Let macOS manage"
run "off" "off" "both"
$CTL status
pmset -g custom | grep -E "Power:|powermode"
echo "== Restart check (same path as a reboot): set GPU 30 %, restart the helper. Since 2.0 the limit stays off unless \"Resume limits after a normal restart\" is on"
$CTL set --unlink --cpu 100 --gpu 30 >/dev/null
$CTL restart
sleep 9
$CTL status | head -3
grep -E "starting|boot/start" /Library/Logs/PerfLimiter-helper.log | tail -2
$CTL off >/dev/null
$CTL status | head -3
[ $APP_WAS_RUNNING = 1 ] && open -a /Applications/PerfLimiter.app || true
