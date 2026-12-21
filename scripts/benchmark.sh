#!/bin/bash
# benchmark.sh — repeatable measurements for the README and website.
#
# For each setting it runs a synthetic load (plbench), waits for it to settle, then averages
# PerfLimiter's own telemetry (helper mode: powermetrics CPU power, SMC chip and Mac power,
# temperature) and plbench throughput over the same window. Every setting is run RUNS times,
# with a cool-down between runs. Limits are always switched off at the end, even on Ctrl-C.
#
# Usage: scripts/benchmark.sh [gpu|cpu|all]      (needs the helper installed)
# Output: build/bench/results.jsonl (one JSON object per run) and a summary on stdout.
set -u
cd "$(dirname "$0")/.."
CTL=${CTL:-/usr/local/bin/plctl}
BENCH=${BENCH:-.build/release/plbench}
OUT=${OUT:-build/bench}
RUNS=${RUNS:-2}
LOAD=${LOAD:-22}      # seconds of load per run
SETTLE=${SETTLE:-8}   # seconds before measuring
WINDOW=${WINDOW:-10}  # seconds measured
COOL=${COOL:-15}      # seconds of rest between runs
WHAT=${1:-all}
mkdir -p "$OUT"
: > "$OUT/results.jsonl"

APP_WAS_RUNNING=0
restore() {
  $CTL off >/dev/null 2>&1
  [ $APP_WAS_RUNNING = 1 ] && open -a /Applications/PerfLimiter.app
}
trap 'restore; exit 130' INT TERM
trap restore EXIT
if pgrep -x PerfLimiter >/dev/null; then APP_WAS_RUNNING=1; osascript -e 'quit app "PerfLimiter"' >/dev/null 2>&1; sleep 2; fi

[ -x "$BENCH" ] || swift build -c release --product plbench >/dev/null
$CTL chip | head -4

# watch columns: time CPU% cores CPUW GPU% GPUW capW ANEW P-MHz GPU-MHz SoC°C chipW sysW
measure() { # kind level label plctl-args bench-mode run
  local kind=$1 level=$2 label=$3 args=$4 mode=$5 run=$6
  if [ "$args" = off ]; then $CTL off >/dev/null; else $CTL $args >/dev/null; fi
  $BENCH $mode $LOAD > "$OUT/$label-$run.bench" &
  local b=$!
  sleep "$SETTLE"
  $CTL watch "$WINDOW" --helper > "$OUT/$label-$run.watch"
  wait $b
  local w; w=$(awk 'NR>1 && $1 ~ /s$/ { n++; c+=$2; cw+=$4; g+=$5; gw+=$6; t+=$11; ch+=$12; sy+=$13; if ($7!="none") cap=$7 }
       END { if (!n) exit; printf "\"cpu_pct\":%.1f,\"cpu_w\":%.2f,\"gpu_pct\":%.1f,\"gpu_w\":%.2f,\"cap_w\":%s,\"soc_c\":%.1f,\"chip_w\":%.2f,\"mac_w\":%.2f",
                       c/n, cw/n, g/n, gw/n, (cap==""?"null":cap), t/n, ch/n, sy/n }' "$OUT/$label-$run.watch")
  # throughput: average over the measured window (skip the settle period)
  local tp; tp=$(sed -E 's/.*cpu= *([0-9.]+).*gpu= *([0-9.]+).*/\1 \2/' "$OUT/$label-$run.bench" |
    awk -v s="$SETTLE" -v e="$((SETTLE + WINDOW))" 'NR>s && NR<=e { c+=$1; g+=$2; n++ } END { printf "\"cpu_mops\":%.0f,\"gpu_gflops\":%.0f", c/n, g/n }')
  echo "{\"kind\":\"$kind\",\"level\":\"$level\",\"run\":$run,$w,$tp}" | tee -a "$OUT/results.jsonl"
  $CTL off >/dev/null
  sleep "$COOL"
}

if [ "$WHAT" = gpu ] || [ "$WHAT" = all ]; then
  echo "== GPU: Metal matrix multiply, CPU unlimited"
  for r in $(seq 1 "$RUNS"); do
    measure gpu default gpu-default off gpu "$r"
    for l in 80 50 30; do measure gpu "$l" "gpu-$l" "set --unlink --cpu 100 --gpu $l" gpu "$r"; done
  done
fi
if [ "$WHAT" = cpu ] || [ "$WHAT" = all ]; then
  echo "== CPU: 16-thread integer loop, GPU unlimited"
  for r in $(seq 1 "$RUNS"); do
    measure cpu default cpu-default off "cpu 16" "$r"
    for l in 80 50 30; do measure cpu "$l" "cpu-$l" "set --unlink --cpu $l --gpu 100" "cpu 16" "$r"; done
  done
fi

echo "== Summary (mean of $RUNS runs)"
python3 - "$OUT/results.jsonl" <<'PY'
import json, sys, collections
rows = [json.loads(l) for l in open(sys.argv[1]) if l.strip()]
g = collections.defaultdict(list)
for r in rows: g[(r["kind"], r["level"])].append(r)
for (kind, level), rs in g.items():
    m = lambda k: sum(r[k] for r in rs) / len(rs)
    spread = lambda k: max(r[k] for r in rs) - min(r[k] for r in rs)
    if kind == "gpu":
        print(f"gpu {level:>7}: {m('gpu_w'):5.1f} W (±{spread('gpu_w')/2:.1f})  {m('gpu_gflops'):6.0f} GFLOP/s  "
              f"{m('gpu_gflops')/max(m('gpu_w'),0.1):5.1f} GFLOP/J  SoC {m('soc_c'):4.1f} °C  Mac {m('mac_w'):5.1f} W")
    else:
        print(f"cpu {level:>7}: {m('cpu_pct'):5.1f} % busy  {m('cpu_w'):5.1f} W  {m('cpu_mops'):6.0f} Mops/s  "
              f"{m('cpu_mops')/max(m('cpu_w'),0.1):6.0f} Mops/J  SoC {m('soc_c'):4.1f} °C  Mac {m('mac_w'):5.1f} W")
PY
