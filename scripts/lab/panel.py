#!/usr/bin/env python3
"""Opens and closes the real menu-bar panel and checks that its content always reaches the top of its window.
   python3 scripts/lab/panel.py   (needs `swift build -c release`, and Accessibility for the program that runs it)

The plain build has a short panel that changes size; a packaged one (scripts/build-app.sh, then pass
build/PerfLimiter.app/Contents/MacOS/PerfLimiter) also shows the helper's readings and may have to scroll.

A second, read-only copy of the app runs for about a minute with its own icon in the menu bar. It
sends nothing to the helper. Only that copy's icon is pressed."""
import os, re, subprocess, sys, time
ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '../..'))
APP = sys.argv[1] if len(sys.argv) > 1 else ROOT + '/.build/release/PerfLimiter'
p = subprocess.Popen([APP], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True, env={**os.environ, 'PERFLIMITER_MEASURE': '1', 'PERFLIMITER_PANELCHECK': '1'})
bad = 0
def say(line, wait=0.0): p.stdin.write(line + '\n'); p.stdin.flush(); time.sleep(wait)
def press(wait=0.9):
    r = subprocess.run(['osascript', '-e', 'with timeout of 5 seconds', '-e', f'tell application "System Events" to tell (first process whose unix id is {p.pid}) to click menu bar item 1 of menu bar (count of menu bars)', '-e', 'end timeout'], capture_output=True, text=True)
    if r.returncode: sys.exit('The icon could not be pressed: ' + r.stderr.strip())
    time.sleep(wait)
def look(label, not_like=None, again=None):
    global bad
    say('note ' + label); line = p.stdout.readline().strip(); n = {k: float(v) for k, v in re.findall(r'(\w+) (-?\d+)', line.split(':', 1)[1])} if ':' in line else {}
    if again and n.get('needs') == not_like: say(again, .6); return look(label, not_like)     # the app itself may have cleared it meanwhile
    ok = n.get('shown') == 1 and abs(n['gap']) <= 1 and 0 <= n['of'] - n['top'] <= 6 and n['window'] <= n['room'] + 1 and n['needs'] != not_like
    bad += not ok; print(('  ok   ' if ok else '  FAIL ') + line + (' (nothing changed)' if n.get('needs') == not_like else ''), flush=True); return n.get('needs')
def flash(label, corrections=None):
    global bad
    say('flash'); line = p.stdout.readline().strip(); ms, times = (int(x) for x in re.findall(r'(\d+)(?: ms| corr)', line))
    ok = ms <= 50 and (corrections is None or times <= corrections); bad += not ok; print(('  ok   ' if ok else '  FAIL ') + label + ', ' + line, flush=True)
try:
    time.sleep(4); say('card 0', .3); press(); usual = look('opened')
    say('watch', 5); flash('left alone', corrections=0)
    for what in ('card', 'reminder', 'details', 'warning'):
        say('watch'); say(what + ' 1', 1); look(what + ' comes, open', not_like=usual, again=what + ' 1'); say(what + ' 0', 1); look(what + ' goes, open'); flash(what + ' while open')
        say(what + ' 1', .9); press(.4); say(what + ' 0', .3); say('watch'); press(); look(what + ' went while closed'); flash(what + ' on opening')
    say('watch')
    for _ in range(4):
        for what in ('warning', 'details'): say(what + ' 1', .12); say(what + ' 0', .12)
    time.sleep(.8); look('many changes in one second'); flash('many changes')
    press(.5); say('card 1', .4); press(); look('card came while closed', not_like=usual); say('card 0', .1); press(.4); press(); look('closed in the middle of the change')
finally:
    p.kill()
print('PASS' if not bad else f'{bad} FAILED'); sys.exit(1 if bad else 0)
