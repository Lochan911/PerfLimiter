#!/usr/bin/env python3
"""The sound of both films, worked out here from numbers: no recording, no sample, nobody else's music.
sound.py --film mac|windows out.wav      48 kHz stereo (numpy). Times match scene.py and edit.py."""
import sys, wave, numpy as np
from scipy.signal import butter, sosfilt, fftconvolve
A = sys.argv[1:]; MAC = A[A.index("--film")+1] == "mac"; R = 48000; LEN = 21.6 if MAC else 14.4; N = int(LEN*R); T = np.arange(N)/R; rs = np.random.RandomState(7); mix = np.zeros((N, 2)); wet = np.zeros((N, 2))
CLICK, RUN, HERO, END = (2.9, 3.35, 13.0, 19.15) if MAC else (2.9, 3.35, 8.6, 11.65); CUTS = (4.0, 5.5, 8.6, 13.0) if MAC else (3.9, 5.2, 8.6)
clamp = lambda x: np.clip(x, 0, 1); step = lambda a, b, t=T: (lambda x: x*x*(3-2*x))(clamp((t-a)/(b-a))); after = lambda t0: np.maximum(0, T-t0)
band = lambda x, lo, hi, n=2: sosfilt(butter(n, [lo, hi], "band", fs=R, output="sos"), x); low = lambda x, f, n=2: sosfilt(butter(n, f, "low", fs=R, output="sos"), x)
noise = lambda: rs.randn(N)
def add(x, pan=0., send=.0):
    s = np.stack([x*np.cos((pan+1)*np.pi/4), x*np.sin((pan+1)*np.pi/4)], 1)*1.2; mix[:] += s; wet[:] += s*send
def hit(t0, f0, f1, fall, long, gain, send=.2):
    """A deep blow: a tone that falls from f0 to f1."""
    x = after(t0); on = T >= t0; ph = 2*np.pi*(f1*x+(f0-f1)*fall*(1-np.exp(-x/fall))); add(on*gain*np.minimum(1, x/.004)*np.exp(-x/long)*(np.sin(ph)+.18*np.sin(2*ph)), 0, send)
def tick(t0, parts, gain, pan=0., send=.35):
    x = after(t0); on = T >= t0; add(on*gain*np.minimum(1, x/.0006)*sum(a*np.exp(-x*d)*np.sin(2*np.pi*f*x) for f, a, d in parts), pan, send)
def tone(t0, t1, f, gain, pan=0., rise=.8, fade=1.2, send=.4):
    e = step(t0, t0+rise)*(1-step(t1-fade, t1)); add(gain*e*(np.sin(2*np.pi*f*T)+.35*np.sin(2*np.pi*f*1.003*T+1)+.16*np.sin(4*np.pi*f*T)+.06*np.sin(6*np.pi*f*T)), pan, send)
def rush(a, b, gain, f=(300, 3800), pan=(-.6, .6)):
    """Air that passes: noise that swells towards b and stops short after it."""
    e = clamp((T-a)/(b-a))**2.2*np.exp(-after(b)*9); x = band(noise(), *f)*e*gain; k = clamp((T-a)/(b-a+.2)); p = pan[0]+(pan[1]-pan[0])*k; mix[:, 0] += x*np.cos((p+1)*np.pi/4); mix[:, 1] += x*np.sin((p+1)*np.pi/4); wet[:, 0] += x*.2; wet[:, 1] += x*.2
# the dark room, and the dive
tone(0, CLICK+.05, 55, .050, 0, .6, .12); tone(.3, CLICK+.05, 82.5, .022, -.3, 1.2, .1); add(low(noise(), 160)*.05*step(0, .8)*(1-step(LEN-1.2, LEN))); rush(.9, 2.35, .11)
# the click
tick(CLICK-.02, [(2350, .5, 190), (4100, .35, 260), (980, .5, 90), (310, .6, 60)], .34, .15); tick(CLICK+.045, [(1500, .4, 170), (520, .5, 80)], .22, .15); hit(CLICK+.03, 120, 41, .05, .42, .50)
# the light runs
x = after(RUN); e = step(RUN, RUN+.2)*(1-step(RUN+1.5, RUN+2.4)); add(.035*e*np.sin(2*np.pi*(220*x+150*x**2)), .2, .5); add(.02*e*np.sin(2*np.pi*(331*x+226*x**2)), -.2, .5); rush(3.3, CUTS[0], .13, pan=(0, .5)); rush(CUTS[0]+.5, CUTS[1], .15, pan=(-.4, .6))
# pulse: 100 beats a minute, from the click to the end card
beat = .6
for i in range(60):
    t0 = CLICK+.03+beat*(i+1)
    if t0 > END-.05: break
    g = .26+.10*step(CUTS[1], CUTS[1]+1.5, np.array([t0]))[0]; hit(t0, 92, 43.65, .035, .20, g, .06)
    if t0 > CUTS[1]: tick(t0+beat/2, [(6200, .5, 210), (8300, .3, 260)], .035, .3*(-1)**i, .15)
root = [(CUTS[1]-.05, CUTS[2] if MAC else HERO, 43.65), (CUTS[2], HERO, 51.91), (HERO, END+.1, 65.41)] if MAC else [(CUTS[1]-.05, HERO, 43.65), (HERO, END+.1, 58.27)]
for a, b, f in root:
    e = step(a, a+.15)*(1-step(b-.12, b+.05)); saw = sum(np.sin(2*np.pi*f*k*T+k)/k for k in range(1, 9)); duck = .45+.55*np.abs(np.sin(np.pi*(T-CLICK-.03)/beat))**.7; add(low(saw, 420)*.075*e*duck, 0, .1)
    for m, p, g in ((2, -.5, .030), (3, .5, .024), (4, -.2, .016), (4.7568 if f < 60 else 5.04, .3, .012)): tone(a, b+.25, f*m, g, p, .35, .35)
if MAC:                                                                        # two rotors: a hum that climbs and the air they move; the same curve as in scene.py
    a, b = 4.9, 7.3; q = clamp((T-a)/(b-a)); v = q*q*(3-2*q); f = 34+235*v; ph = 2*np.pi*np.cumsum(f)/R; near = 1-.55*step(8.5, 8.8)*(1-step(12.9, 13.1)); gone = 1-step(END-.4, END+1.6); e = v**.8*near*gone
    for s, p in ((1, -.5), (1.011, .5)): add(e*.050*(np.sin(ph*s)+.5*np.sin(2*ph*s+.6)+.30*np.sin(3*ph*s)+.12*np.sin(5*ph*s)), p, .15)
    n = noise(); air = band(n, 260, 1500)*.55+band(n, 1500, 6500)*.32*v; add(air*e*.17, -.35); n = noise(); air = band(n, 260, 1500)*.55+band(n, 1500, 6500)*.32*v; add(air*e*.17, .35)
    for t0, base in ((8.9, 880.), (10.9, 698.46)):                             # cells light up one after the other
        for i in range(7): tick(t0+.075*i, [(base*2**([0, 3, 7, 10, 12, 15, 19][i]/12), .5, 14), (2*base*2**([0, 3, 7, 10, 12, 15, 19][i]/12), .2, 26)], .055, -.6+.2*i, .7)
else:
    for i in range(12): tick(5.3+.055*i, [(698.46*2**([0, 3, 7, 12][i % 4]/12+i//4), .5, 13), (1396.9*2**([0, 3, 7, 12][i % 4]/12+i//4), .15, 24)], .050, -.7+.12*i, .7)
    for i in range(5): rush(CUTS[1]+.2+.95*i*.9, CUTS[1]+.75+.95*i*.9, .07, (400, 5000), (-.8*(-1)**i, .8*(-1)**i))
rush(HERO-.9, HERO, .20, (250, 5200)); hit(HERO, 130, 32.7, .07, .9, .62, .35); hit(END, 100, 32.7, .06, 1.1, .42, .4)
for f, p, g in ((130.81, -.4, .055), (196.0, .4, .045), (261.63, -.1, .038), (392.0, .2, .022), (587.33, 0, .010)): tone(END, LEN, f, g, p, .5, 1.6, .5)
# a room, worked out as noise that dies away
n = int(1.9*R); room = np.stack([rs.randn(n), rs.randn(n)], 1)*np.exp(-np.arange(n)/R*3.4)[:, None]; room[:int(.012*R)] = 0
for c in (0, 1): mix[:, c] += low(fftconvolve(wet[:, c], room[:, c])[:N], 5200)*.018
mix -= mix.mean(0); mix = np.tanh(mix*1.25)/1.25; mix *= (step(0, .05)*(1-step(LEN-.45, LEN)))[:, None]; peak = np.abs(mix).max(); mix *= .80/peak
with wave.open(A[-1], "wb") as w: w.setnchannels(2); w.setsampwidth(2); w.setframerate(R); w.writeframes((mix*32767).astype("<i2").tobytes())
print("sound %.1f s, peak %.1f dBFS, mean %.1f dBFS" % (LEN, 20*np.log10(np.abs(mix).max()), 20*np.log10(np.sqrt((mix**2).mean()))))
