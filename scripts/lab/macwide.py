#!/usr/bin/env python3
"""SLOWS THE WHOLE MAC for about a minute. Switches the Mac-wide limit on with the saved levels and the installed helper,
   while the installed app holds budgets of 0.5 cores on LabA and LabB; LabC (4 workers) has none. Ask the Mac's owner first.
   PerfLimiter must be closed and Mac limits off. The limit ends by `plctl off`, or by the helper's own 2-minute timer.
   python3 scripts/lab/macwide.py"""
import os, subprocess, sys, time; sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))); os.environ['LAB_VISIBLE'] = '1'
import apps as L
CTL = '/usr/local/bin/plctl'; LOG = L.LAB + '/macwide.log'
def ctl(*a): return subprocess.run([CTL, *a], capture_output=True, text=True).stdout
def show(t): print(''.join('    ' + l + '\n' for l in ctl('status').splitlines()[:9]) if t is None else t, flush=True)
if not ctl('status').splitlines()[0].split()[1] == 'OFF': sys.exit('Mac limits are on: not run.')
if subprocess.run(['pgrep', '-x', 'PerfLimiter'], capture_output=True).returncode == 0: sys.exit('Quit PerfLimiter first.')
L.build(); os.path.exists(LOG) and os.remove(LOG); T = 125
A, B, C = L.App('A', T, '1.0', '1.0', '1.0'), L.App('B', T, '1.0', '1.0'), L.App('C', T, *['1.0'] * 4); time.sleep(1.5); marks = {}
def cores(t0, t1): return [round(x.cores(t0, t1), 2) for x in (A, B, C)]
try:
    subprocess.run(['open', '--env', 'PERFLIMITER_APPSCHECK=' + LOG, '--env', 'PERFLIMITER_APPSCHECK_END=hold', '/Applications/PerfLimiter.app'], check=True)
    for _ in range(40):
        time.sleep(1)
        if os.path.exists(LOG) and 'HOLDING' in open(LOG).read(): break
    else: sys.exit('the app did not set the two budgets')
    time.sleep(2); t = L.up(); before = cores(t - 5 * 10**9, t - 2 * 10**8); show(f'budgets only: A, B, C {before}')
    on = L.up(); ctl('set', '--minutes', '2'); print(f'switched on after {(L.up() - on) / 1e9:.1f} s'); time.sleep(20); show(None)
    print(subprocess.run("pmset -g | grep powermode; sysctl -n iogpu.wired_limit_mb", shell=True, capture_output=True, text=True).stdout, end=''); time.sleep(max(0, 55 - (L.up() - on) / 1e9))
finally:
    off = L.up(); ctl('off'); print(f'switched off after {(off - on) / 1e9:.0f} s on; the command took {(L.up() - off) / 1e9:.1f} s') if 'on' in dir() else None
time.sleep(6); t = L.up() - 2 * 10**8; a, b = on + 8 * 10**9, off - 10**9; during = cores(a, b); after = cores(t - 4 * 10**9, t); n = int((b - a) / 5e9)
print('during, 5-second windows (A, B, C):', [cores(a + i * 5 * 10**9, a + (i + 1) * 5 * 10**9) for i in range(n)]); print('during, average:', during, 'sum', round(sum(during), 2), 'longest pause ms', [round(x.gap(a, b)) for x in (A, B, C)])
free = os.cpu_count() * .10
L.check(abs(before[0] - .5) < .1 and abs(before[1] - .5) < .1 and before[2] > 3.8, 'before: both budgets held, C runs freely')
L.check(during[0] < .6 and during[1] < .6, 'during: no app gets more than its own budget'); L.check(sum(during) < free * 1.1 + .1, f'during: all three together stay within the Mac-wide {free:.1f} cores')
L.check(min(during) > .03, 'during: every app still moves'); L.check(after[0] > 2.8 and after[1] > 1.85 and after[2] > 3.8, f'after off: all run freely {after}')
L.check(not L.stopped(A.pids() + B.pids() + C.pids()), 'no test app is left paused'); [x.stop() for x in (A, B, C)]; print('PASS' if L.OK else 'FAIL'); sys.exit(not L.OK)
