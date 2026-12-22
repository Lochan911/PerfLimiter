#!/usr/bin/env python3
"""Runs PerfLimiter's own app-budget self-test (AppsCheck.swift) with the INSTALLED app and helper on throwaway apps,
   and measures from outside what those apps got. PerfLimiter must not be running. Never touches another app.
   python3 scripts/lab/installed.py steps|kill|quit|plctl"""
import os, subprocess, sys, time; sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))); os.environ['LAB_VISIBLE'] = '1'
import apps as L
MODE = sys.argv[1]; LOG = L.LAB + f'/installed-{MODE}.log'; APP = '/Applications/PerfLimiter.app'; EXE = APP + '/Contents/MacOS/PerfLimiter'
def running(): return [int(l.split()[0]) for l in subprocess.run(['ps', '-axo', 'pid=,comm='], capture_output=True, text=True).stdout.splitlines() if l.split(None, 1)[1] == EXE]
if running(): sys.exit('Quit PerfLimiter first.')
L.build(); os.path.exists(LOG) and os.remove(LOG)
long = MODE == 'steps'; secs = 200 if long else 60
A, B = L.App('A', secs, '1.0', '1.0', '1.0'), L.App('B', secs, '1.0', '1.0', *(['mem300@75'] if long else [])); C = L.App('C', secs, '0.5'); time.sleep(1.5)
subprocess.run(['open', '--env', 'PERFLIMITER_APPSCHECK=' + LOG, *([] if long else ['--env', 'PERFLIMITER_APPSCHECK_END=hold']), APP], check=True)
seen = 0; use = []; end = time.time() + secs - 5; acted = None
def lines():
    global seen
    t = open(LOG).read().splitlines() if os.path.exists(LOG) else []; new = t[seen:]; seen = len(t); return new
def cores(t0, t1): return [round(x.cores(t0, t1), 2) for x in (A, B, C)]
while time.time() < end:
    time.sleep(1); t = L.up() - 2 * 10**8; use.append(cores(t - 10**9, t)); new = lines()
    print(time.strftime('%H:%M:%S'), 'really used A %.2f  B %.2f  C %.2f' % tuple(use[-1]), flush=True)
    for l in new: print('         app:', l, flush=True)
    if any(l.endswith('DONE') for l in new): break
    if any(l.endswith('HOLDING') for l in new):
        h = use[-5:]; L.check(all(abs(sum(u[i] for u in h) / 5 - .5) < .1 for i in (0, 1)), f'both held at 0.5 before: {h}'); t0 = L.up()
        if MODE == 'kill': [os.kill(p, 9) for p in running()]
        if MODE == 'quit': subprocess.run(['osascript', '-e', 'tell application id "com.perflimiter.app" to quit'])
        if MODE == 'plctl': subprocess.run(['/usr/local/bin/plctl', 'off'], stdout=subprocess.DEVNULL)
        took = (L.up() - t0) / 1e9; time.sleep(3.5); t = L.up() - 2 * 10**8; u = cores(t - 2 * 10**9, t)
        L.check(u[0] > 2.8 and u[1] > 1.85 and not L.stopped(A.pids() + B.pids()), f'after {MODE} (took {took:.1f} s) both run freely: {u}'); break
L.check(not L.stopped(A.pids() + B.pids() + C.pids()), 'no test app is left paused'); [x.stop() for x in (A, B, C)]
print('PASS' if L.OK else 'FAIL'); sys.exit(not L.OK)
