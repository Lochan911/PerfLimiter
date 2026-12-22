#!/usr/bin/env python3
"""Measures app budgets on throwaway test apps. Ordinary user, no helper installed or changed, no other app touched.
   python3 scripts/lab/apps.py accuracy|two|churn|kill|stall|xpc|memory|all   (needs `swift build -c release`)"""
import json, os, signal, subprocess, sys, time, shutil, statistics as st
ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '../..')); LAB = ROOT + '/build/lab'; HELPER = ROOT + '/build/lab/helper'
def build():
    os.makedirs(LAB, exist_ok=True); shutil.copy(ROOT + '/.build/release/com.perflimiter.helper', HELPER); exe = LAB + '/labapp'; src = ROOT + '/scripts/lab/LabApp.swift'
    if not os.path.exists(exe) or os.path.getmtime(exe) < os.path.getmtime(src): subprocess.run(['swiftc', '-O', src, '-o', exe], check=True, stderr=subprocess.DEVNULL)
    for n in 'ABC':
        b = f'{LAB}/Lab{n}.app/Contents'; shutil.rmtree(f'{LAB}/Lab{n}.app', ignore_errors=True); os.makedirs(b + '/MacOS'); os.makedirs(b + '/Helpers')
        shutil.copy(exe, f'{b}/MacOS/Lab{n}'); shutil.copy(exe, b + '/Helpers/worker')
        open(b + '/Info.plist', 'w').write(f'<?xml version="1.0"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>com.perflimiter.lab.{n.lower()}</string><key>CFBundleExecutable</key><string>Lab{n}</string></dict></plist>')
class App:
    def __init__(s, name, secs, *workers):
        s.dir = f'{LAB}/log-{name}'; shutil.rmtree(s.dir, ignore_errors=True); os.makedirs(s.dir)
        s.p = subprocess.Popen([f'{LAB}/Lab{name}.app/Contents/MacOS/Lab{name}', s.dir, str(secs), *workers], stdout=subprocess.PIPE, text=True); s.pid = int(s.p.stdout.readline().split()[1])
    def rows(s):
        out = []
        for f in sorted(os.listdir(s.dir)):
            r = [tuple(map(float, l.split())) for l in open(f'{s.dir}/{f}') if len(l.split()) == 4]
            if r: out.append(r)
        return out
    def at(s, r, t, i):                       # running total of a worker at uptime t, between two log lines
        if t <= r[0][0]: return r[0][i] if i == 2 else r[0][1]
        for x, y in zip(r, r[1:]):
            if x[0] <= t <= y[0]: return x[i] + (y[i] - x[i]) * (t - x[0]) / max(y[0] - x[0], 1)
        return r[-1][i]
    def cores(s, t0, t1): return sum(s.at(r, t1, 1) - s.at(r, t0, 1) for r in s.rows()) / (t1 - t0)
    def units(s, t0, t1): return sum(s.at(r, t1, 2) - s.at(r, t0, 2) for r in s.rows()) / ((t1 - t0) / 1e9)
    def gap(s, t0, t1): return max((x[3] for r in s.rows() for x in r if t0 < x[0] < t1), default=0)
    def pids(s): return [s.pid] + [int(x) for x in subprocess.run(['pgrep', '-P', str(s.pid)], capture_output=True, text=True).stdout.split()]
    def stop(s):
        for p in s.pids()[::-1]:
            for g in (signal.SIGCONT, signal.SIGTERM):
                try: os.kill(p, g)
                except ProcessLookupError: pass
        s.p.wait()
def up(): return time.clock_gettime_ns(time.CLOCK_UPTIME_RAW)
def stopped(pids): return [l.split()[0] for l in subprocess.run(['ps', '-o', 'pid=,stat=', '-p', ','.join(map(str, pids))], capture_output=True, text=True).stdout.splitlines() if l.split()[1].startswith('T')]
def lab(secs, *a): return subprocess.Popen([HELPER, '--lab-apps', str(secs), *a], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
def windows(app, t0, t1, w=1.0): return [app.cores(t, t + int(w * 1e9)) for t in range(int(t0), int(t1 - w * 1e9) + 1, int(w * 1e9))]
OK = True
def check(good, what):
    global OK; OK &= bool(good); print(('  ok   ' if good else '  FAIL ') + what, flush=True)
def near(x, want): return abs(x - want) <= max(0.10, 0.10 * want)      # agreed before the first run
def row(app, cap, t0, t1, free):
    c = app.cores(t0, t1); w = windows(app, t0, t1)
    check(near(c, cap), f'budget {cap}: {c:.3f} cores over {(t1 - t0) / 1e9:.0f} s; 1-s windows {min(w):.2f} to {max(w):.2f} (sd {st.pstdev(w):.2f}); longest pause {app.gap(t0, t1):.0f} ms; work {app.units(t0, t1) / free * 100:.0f}% of unlimited')
def accuracy():
    """Three budgets at the same time on three separate apps, 3 workers each; 3 trials of 5 s warm-up + 30 s."""
    apps = {c: App(n, 125, '1.0', '1.0', '1.0') for n, c in zip('ABC', (0.5, 1.0, 1.5))}; time.sleep(1.5); t = up(); time.sleep(4); free = {c: a.units(t, up()) for c, a in apps.items()}
    print('unlimited:', ', '.join(f'{a.cores(t, t + 4 * 10**9):.2f} cores' for a in apps.values()))
    for trial in (1, 2, 3):
        p = lab(35.5, *[f'{a.pid}={c}' for c, a in apps.items()]); time.sleep(5.3); t0 = up(); time.sleep(29.7); t1 = up(); out = p.communicate()[0].splitlines(); print(f'trial {trial}')
        for c, a in apps.items(): row(a, c, t0, t1, free[c])
        last = json.loads(out[-2]); check(all(abs(r['use'] - r['cap']) <= max(.1, .1 * r['cap']) for r in last['apps']), 'its own meter agrees: ' + ', '.join(f"{r['use']:.2f}" for r in last['apps']))
        check(json.loads(out[-1])['stuck'] == 0 and not stopped(sum((a.pids() for a in apps.values()), [])), 'nothing stays paused after release')
    [a.stop() for a in apps.values()]
def two():
    """Two budgets, each released first once; a third app without a budget is compared with itself."""
    for first in 'AB':
        A, B, C = App('A', 50, '1.0', '1.0', '1.0'), App('B', 50, '1.0', '1.0'), App('C', 50, '1.0', '0.5'); time.sleep(1.5); t = up(); time.sleep(3); base = C.cores(t, up() - 2 * 10**8); capA, capB = 1.5, 0.5
        p = lab(40, f'{A.pid}={capA}', f'{B.pid}={capB}', f'at=18:{(A if first == "A" else B).pid}=off', f'at=30:{(B if first == "A" else A).pid}=off'); s = up(); time.sleep(41.5); p.wait(); T = lambda x: s + int(x * 1e9)
        print(f'{first} released first'); check(near(A.cores(T(5), T(17)), capA) and near(B.cores(T(5), T(17)), capB), f'both held: {A.cores(T(5), T(17)):.2f} and {B.cores(T(5), T(17)):.2f} cores')
        x, y, cy, free = (A, B, capB, 3) if first == 'A' else (B, A, capA, 2)
        check(x.cores(T(18.5), T(29)) > free * .95 and near(y.cores(T(19), T(29)), cy), f'one released: it uses {x.cores(T(18.5), T(29)):.2f}, the other stays at {y.cores(T(19), T(29)):.2f}')
        check(y.cores(T(30.5), T(39)) > (5 - free) * .95, f'both released: {A.cores(T(30.5), T(39)):.2f} and {B.cores(T(30.5), T(39)):.2f}'); check(abs(C.cores(T(5), T(39)) - base) < .06 and C.gap(T(1), T(39)) < 60, f'untouched app: {base:.2f} before, {C.cores(T(5), T(39)):.2f} during, longest gap {C.gap(T(1), T(39)):.0f} ms')
        [a.stop() for a in (A, B, C)]
def churn():
    """Workers join and leave; ten small ones; an idle app."""
    A = App('A', 45, '1.0', '1.0', '1.0@14', '1.0@14-28', '1.0@14-28'); B = App('B', 45, *['0.2'] * 10); C = App('C', 45, '0.1'); time.sleep(1)
    p = lab(42, f'{A.pid}=1.0', f'{B.pid}=1.0', f'{C.pid}=1.0'); s = up(); T = lambda x: s + int(x * 1e9); time.sleep(43); out = [json.loads(l) for l in p.communicate()[0].splitlines()]
    for a, b, n in ((4, 12.5, '2 workers'), (15.5, 26.5, '5 workers'), (29, 41, '3 workers')): c = A.cores(T(a), T(b)); check(near(c, 1), f'{n}: {c:.2f} cores')
    c = B.cores(T(5), T(41)); check(near(c, 1), f'ten small workers wanting about 2 cores together: {c:.2f}'); r = [x['apps'] for x in out if 'apps' in x][-1]; idle = next(x for x in r if x['pid'] == C.pid)
    check(not idle['holding'] and idle['fraction'] == 1, f"idle app: {C.cores(T(5), T(41)):.2f} cores, not slowed down"); [a.stop() for a in (A, B, C)]
def xpc():
    """Client, connection, session, engine and scheduler together, as an ordinary user."""
    A, B = App('A', 115, '1.0', '1.0'), App('B', 115, '1.0', '1.0'); time.sleep(.7)
    r = subprocess.run([HELPER, '--lab-xpc', str(A.pid), str(B.pid)], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True, timeout=130); print(r.stdout, end='')
    check(r.returncode == 0, 'all of the above'); t = up(); time.sleep(1.2); check(not stopped(A.pids()) and A.cores(t, up() - 10**8) > 1.9, 'afterwards the test app runs freely'); A.stop(); B.stop()
def memory():
    """A memory alert at 200 MB, 5 s: two helpers write 150 MB each, leave, and come back. Only reads; nothing is stopped or freed."""
    A = App("A", 82, 'mem150@4-30', 'mem150@6-30', 'mem150@62-80', 'mem150@62-80'); time.sleep(.5); s = up()
    out = [l.split() for l in subprocess.run([HELPER, '--lab-memory', str(A.pid), '200', '5', '78'], stdout=subprocess.PIPE, text=True).stdout.splitlines()]
    warns = [float(l[0]) for l in out if l[-1] == 'WARN']; peak = max(int(l[1]) for l in out); first = next(float(l[0]) for l in out if int(l[1]) > 200)
    check(300 <= peak <= 330, f'two helpers with 150 MB each are added up: {peak} MB'); check(len(warns) == 2 and 5 <= warns[0] - first <= 7.5, f'one warning {warns[0] - first:.1f} s after 200 MB was passed, one more in the second round: {len(warns)} in all')
    held = [int(l[1]) for l in out if warns[0] < float(l[0]) < 27]; check(held and min(held) > 295, f'memory stays as it was after the warning: {min(held)} to {max(held)} MB'); check(A.p.poll() is None, 'and the app keeps running'); A.stop()
def recovery(kind):
    """The limiter dies (kill) or hangs (stall) while it holds apps. Time until everything runs again, from outside."""
    worst = 0
    for i in range(6 if kind == 'kill' else 3):
        A = App('A', 20, *['1.0'] * 4); time.sleep(.7); p = lab(18, f'{A.pid}=0.3'); time.sleep(3.2 + i * .037); q = A.pids()
        dog = json.loads(p.stdout.readline())['watchdog']; os.kill(p.pid, signal.SIGKILL if kind == 'kill' else signal.SIGSTOP); t = up(); quiet = None
        while (up() - t) / 1e9 < 3.5:
            if stopped(q): quiet = None
            elif quiet is None: quiet = up()
            time.sleep(.004)
        ms = (quiet - t) / 1e6 if quiet else None; worst = max(worst, ms or 1e9); check(quiet is not None, f'after {kind}: all running again after {ms:.0f} ms' if quiet else 'still paused')
        if kind == 'stall': os.kill(p.pid, signal.SIGCONT); time.sleep(2); check(A.cores(up() - 15 * 10**8, up() - 10**8) < 1.2, 'after the hang ended the budget is held again'); os.kill(p.pid, signal.SIGKILL); time.sleep(.3)
        p.wait(); time.sleep(.2); check(not stopped(A.pids()), 'nothing paused'); check(subprocess.run(['ps', '-p', str(dog)], capture_output=True).returncode != 0, 'the watchdog left too'); A.stop()
    print(f'worst case after {kind}: {worst:.0f} ms')
if __name__ == '__main__':
    build(); what = sys.argv[1:] or ['all']; what = ['accuracy', 'two', 'churn', 'kill', 'stall', 'xpc', 'memory'] if what == ['all'] else what
    for w in what: print(f'== {w}'); recovery(w) if w in ('kill', 'stall') else globals()[w]()
    print('PASS' if OK else 'FAIL'); sys.exit(0 if OK else 1)
