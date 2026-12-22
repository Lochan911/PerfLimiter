#!/usr/bin/env python3
"""Original sound of "The 35 W test": soft clicks, a carriage on its rails and one closing tone. Everything is computed here, nothing is recorded or sampled.
Usage: python3 sound.py out.wav     48 kHz stereo, 24 s, standard library only. Times match edit.html and scene.py."""
import array, math, random, sys, wave

RATE, SECONDS = 48000, 24
N = RATE * SECONDS; left, right = [0.0] * N, [0.0] * N; rnd = random.Random(35)

def put(i, v, pan=0.0):
    if 0 <= i < N: left[i] += v * (1 - max(0, pan)); right[i] += v * (1 + min(0, pan))
def click(t, partials, gain, pan=0.0, noise=.25, length=.35):
    """A struck part: a few decaying partials and a very short burst."""
    start, last = int(t * RATE), 0.0
    for i in range(int(length * RATE)):
        x = i / RATE; v = sum(a * math.exp(-x * d) * math.sin(2 * math.pi * f * x) for f, a, d in partials); last += .35 * (rnd.uniform(-1, 1) - last)
        put(start + i, gain * min(1, x / .0008) * (v + noise * last * math.exp(-x * 420)), pan)
METAL = [(212, .8, 26), (537, .5, 38), (1460, .3, 60), (2890, .16, 85), (4310, .07, 120)]      # a strip against the block
TICK = [(1850, .5, 210), (3300, .3, 300)]                                                     # one step of the slider
SWITCH = [(940, .5, 120), (1720, .3, 170), (420, .35, 80)]
def rail(a, b, gain, p0, p1):
    """Rolling: soft filtered noise that follows the carriage's speed, with the quiet beat of the ball bearings."""
    lo = hi = phase = 0.0
    for i in range(int(a * RATE), int((b + .06) * RATE)):
        x = min(1, max(0, (i / RATE - a) / (b - a))); speed = (1 - x) ** 2.2 * min(1, x / .06); cut = .02 + .09 * speed
        w = rnd.uniform(-1, 1); lo += cut * (w - lo); hi += .004 * (lo - hi); phase += 2 * math.pi * (26 + 80 * speed) / RATE
        put(i, gain * speed ** .7 * (lo - hi) * (1 + .35 * math.sin(phase)) * 3, p0 + (p1 - p0) * (1 - (1 - x) ** 3.2))
def tone(t, notes, gain):
    for f, a, d, pan in notes:
        for i in range(int(t * RATE), N):
            x = i / RATE - t; e = min(1, x / .05) ** 2 * math.exp(-x * d) * min(1, (N - i) / (.5 * RATE)); put(i, gain * a * e * (math.sin(2 * math.pi * f * x) + .18 * math.sin(4 * math.pi * f * x + .4)), pan)

rail(.05, .5, .10, .3, .1); click(.52, METAL, .20, .1); rail(.32, .85, .08, .3, .1); click(.84, METAL, .17, -.1)
click(3.65, SWITCH, .11)
ease = lambda x: x * x * (3 - 2 * x)
done = 0
for i in range(1000):                                            # one tick for each tenth the slider passes
    k = round(ease(i / 999) * 5)
    if k > done: done = k; click(4.35 + i / 999, TICK, .075, .25 - .1 * k, .1, .08)
click(7.0, SWITCH, .15)
rail(8.18, 9.35, .17, .5, .05); click(9.3, METAL, .12, .05)
rail(12.25, 13.25, .13, .5, .3); click(13.2, METAL, .10, .3)
click(17.1, [(780, .5, 110), (1400, .3, 160), (350, .35, 80)], .13)
tone(21.7, [(146.83, .55, .9, 0), (220.0, .42, 1.0, -.25), (293.66, .3, 1.2, .25), (440.0, .1, 1.8, 0)], .16)

peak = max(max(map(abs, left)), max(map(abs, right)))
assert peak < .5, f"too loud: {peak:.2f}"
out = array.array("h")
for a, b in zip(left, right): out.append(int(32767 * a)); out.append(int(32767 * b))
with wave.open(sys.argv[1], "wb") as w: w.setnchannels(2); w.setsampwidth(2); w.setframerate(RATE); w.writeframes(out.tobytes())
print(f"sound: {SECONDS} s, peak {20 * math.log10(peak):.1f} dBFS")
