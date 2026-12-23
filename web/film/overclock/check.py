#!/usr/bin/env python3
"""Looks for flashes (WCAG 2.3.1) and measures a finished film. check.py film.mp4 ...
A flash is a pair of opposite changes of relative luminance of at least 10 % (darker side below .8), or of saturated red, on at least a quarter of any window of a third of the picture's width and height. More than three in a second fail."""
import sys, subprocess, json, numpy as np
bad = 0
for f in sys.argv[1:]:
    i = json.loads(subprocess.check_output(["ffprobe", "-v", "error", "-count_frames", "-show_entries", "stream=codec_name,width,height,nb_read_frames,pix_fmt,r_frame_rate:format=duration,size", "-of", "json", f])); v = next(s for s in i["streams"] if "width" in s); tall = v["height"] > v["width"]; w, h = (54, 96) if tall else (96, 54)
    raw = np.frombuffer(subprocess.check_output(["ffmpeg", "-v", "error", "-i", f, "-vf", f"scale={w}:{h}:flags=area", "-pix_fmt", "rgb24", "-f", "rawvideo", "-"]), np.uint8).reshape(-1, h, w, 3)/255.; l = np.where(raw <= .04045, raw/12.92, ((raw+.055)/1.055)**2.4); Y = l@[.2126, .7152, .0722]; red = np.maximum(0, (l[..., 0]-l[..., 1]-l[..., 2])*320)*(l[..., 0]/np.maximum(l.sum(-1), 1e-6) >= .8)
    def flashes(x, need, dark):
        """Most flashes (up and down again) within one second, in the worst window: a change counts when a quarter of the window goes the same way within a tenth of a second."""
        lo, hi, way = x[0].copy(), x[0].copy(), np.zeros(x.shape[1:], int); U, D = np.zeros(x.shape, bool), np.zeros(x.shape, bool)
        for k in range(1, len(x)):
            c = x[k]; up = (c-lo >= need) & (way != 1) & ((lo < .8) | (not dark)); dn = (hi-c >= need) & (way != -1) & ((c < .8) | (not dark)); U[k], D[k] = up, dn
            way = np.where(up, 1, np.where(dn, -1, way)); ch = up | dn; hi = np.where(ch, c, np.maximum(hi, c)); lo = np.where(ch, c, np.minimum(lo, c))
        p, q = h//3, w//3
        def share(E):
            E = E | np.roll(E, 1, 0) | np.roll(E, 2, 0); c = np.pad(E.astype(np.float32).cumsum(1).cumsum(2), ((0, 0), (1, 0), (1, 0))); return (c[:, p:, q:]-c[:, :-p, q:]-c[:, p:, :-q]+c[:, :-p, :-q])/(p*q)
        su, sd = share(U), share(D); worst, at = 0, 0
        for i in range(0, su.shape[1], 3):
            for j in range(0, su.shape[2], 4):
                last, t = 0, []
                for k in np.where((su[:, i, j] >= .25) | (sd[:, i, j] >= .25))[0]:
                    s = 1 if su[k, i, j] >= sd[k, i, j] else -1
                    if s != last: t.append(k); last = s
                for n, k in enumerate(t):
                    m = sum(1 for z in t[n:] if z-k < 30)//2
                    if m > worst: worst, at = m, k/30
        return worst, at
    (a, ta), (b, tb) = flashes(Y, .1, True), flashes(red, 20, False); ok = a <= 3 and b <= 3; bad += not ok; mean = Y.mean((1, 2))
    print(f"{'ok  ' if ok else 'FAIL'} {f.split('/')[-1]}: {[s['codec_name'] for s in i['streams']]} {v['width']}x{v['height']} {v['pix_fmt']} {v['r_frame_rate']} {v['nb_read_frames']} frames {float(i['format']['duration']):.2f} s {int(i['format']['size'])/1e6:.2f} MB; most flashes in one second {a} (light, at {ta:.1f} s) and {b} (red, at {tb:.1f} s), 3 are allowed; biggest step of the mean light {np.abs(np.diff(mean)).max():.3f}")
sys.exit(bad > 0)
