#!/bin/bash
# Measures what PerfLimiter itself costs. Read-only: it changes no setting and installs nothing.
#
#   scripts/measure-overhead.sh <seconds> <label> <pid> [<pid> ...]
#
# For each process: CPU time used over the window as a percentage of ONE logical core, plus the
# memory footprint, idle wake-ups and energy impact that `top` reports for the same window.
# Give the app's pid and, to see the whole cost, the helper's and powermetrics' pids as well
# (the helper runs powermetrics for CPU power while the app is open).
#
# To measure a build without touching the installed app, start a passive copy first:
#   PERFLIMITER_MEASURE=1 build/PerfLimiter.app/Contents/MacOS/PerfLimiter &
#   PERFLIMITER_MEASURE=1 PERFLIMITER_OPEN=panel build/PerfLimiter.app/Contents/MacOS/PerfLimiter &
#   PERFLIMITER_MEASURE=1 PERFLIMITER_OPEN=apps build/PerfLimiter.app/Contents/MacOS/PerfLimiter &
#   PERFLIMITER_MEASURE=1 PERFLIMITER_OPEN=settings:history build/PerfLimiter.app/Contents/MacOS/PerfLimiter &
# (settings tabs: general limits optimize battery history hardware monitor helper about support)
# A passive copy reads like the real app but sends no commands to the helper, writes no history
# file and posts no notifications.
set -u
SECS=${1:?seconds}; LABEL=${2:?label}; shift 2
[ $# -ge 1 ] || { echo "give at least one pid"; exit 1; }
secs() { ps -o cputime= -p "$1" 2>/dev/null | awk -F'[:.]' '{ if (NF==4) print $1*3600+$2*60+$3+$4/100; else if (NF==3) print $1*60+$2+$3/100 }'; }
declare -a P0
for p in "$@"; do P0+=("$(secs "$p")"); done
T0=$(date +%s)
ARGS=(); for p in "$@"; do ARGS+=(-pid "$p"); done
TOP=$(top -l 2 -s "$SECS" -stats pid,command,cpu,mem,idlew,power "${ARGS[@]}" 2>/dev/null | awk '/^PID/{n++} n==2')
T1=$(date +%s); D=$((T1 - T0))
echo "## $LABEL — $(date -u +%FT%TZ), window ${D} s, $(sysctl -n hw.model), macOS $(sw_vers -productVersion), $(pmset -g batt | head -1 | sed "s/Now drawing from //;s/'//g")"
i=0; SUM=0
for p in "$@"; do
  a=${P0[$i]}; b=$(secs "$p"); i=$((i + 1))
  [ -n "$a" ] && [ -n "$b" ] || { echo "pid $p: gone"; continue; }
  pct=$(awk -v a="$a" -v b="$b" -v d="$D" 'BEGIN { printf "%.2f", (b - a) / d * 100 }')
  SUM=$(awk -v s="$SUM" -v p="$pct" 'BEGIN { printf "%.2f", s + p }')
  line=$(echo "$TOP" | awk -v p="$p" '$1 == p { print "mem " $(NF-2) "  idle wake-ups " $(NF-1) "  energy impact " $NF }')
  printf "%-7s %-22s %6s %% of one core   %s\n" "$p" "$(ps -o comm= -p "$p" | awk -F/ '{print $NF}' | cut -c1-22)" "$pct" "$line"
done
echo "combined: $SUM % of one core"
