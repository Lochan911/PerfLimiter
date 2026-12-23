#!/usr/bin/env python3
"""Finishes the films: glow, heat haze and words over the rendered pictures, then the MP4 with sound, the poster, the captions and the transcript.
edit.py --film mac --format 16x9 --frames DIR --out DIR [--still 1.0,3.4] [--from 0 --to 5] [--sound x.wav] [--small]       (macOS; numpy, opencv, pyobjc, ffmpeg)
Every word of both films stands in this file once: in FILMS."""
import sys, os, math, subprocess, numpy as np, cv2, AppKit as K, Foundation
A = sys.argv[1:]; opt = lambda k, d=None: A[A.index("--"+k)+1] if "--"+k in A else d
FILM, FMT, SRC, OUT = opt("film", "mac"), opt("format", "16x9"), opt("frames"), opt("out"); TALL = FMT == "9x16"; W, H = (1080, 1920) if TALL else (1920, 1080); FPS = 30; HERE = os.path.dirname(os.path.abspath(__file__)); os.makedirs(OUT, exist_ok=True); cv2.setNumThreads(4)
INK, SOFT, RED, CYAN, BLUE, VIOLET, AMBER = "#F7F4EE", "#C9C5BD", "#FF6A52", "#7FD6E6", "#7FB0FF", "#C99AFF", "#F2B65A"
R, M, S, B = K.NSFontWeightRegular, K.NSFontWeightMedium, K.NSFontWeightSemibold, K.NSFontWeightBold
READ = "As shown in the panel. PerfLimiter 2.4.2, MacBook Pro, M4 Max"
# from, to, x, y (of the baseline), align, [(words, size, weight, colour)]; one list for the wide picture, one for the tall one
FILMS = {
 "mac": dict(length=21.6, url="openiteration.github.io/PerfLimiter", wide=[
   (.7, 2.0, 110, 1000, "l", [("One switch.", 104, S, INK)]),
   (5.9, 8.6, 1810, 470, "r", [("Fans at max.", 132, S, INK)]), (6.3, 8.6, 1810, 560, "r", [("Held at 5,814 RPM", 58, M, CYAN)]),
   (8.9, 10.85, 110, 190, "l", [("CPU", 58, S, BLUE)]), (8.9, 10.85, 110, 318, "l", [("4.51 of 4.51 GHz", 128, S, INK)]),
   (10.95, 13.0, 110, 190, "l", [("GPU", 58, S, VIOLET)]), (10.95, 13.0, 110, 318, "l", [("97%  at 1.58 GHz", 128, S, INK)]),
   (6.3, 13.0, 110, 1020, "l", [(READ, 34, M, INK)]),
   (13.35, 16.25, 960, 142, "c", [("The fastest state macOS allows.", 108, S, INK)]), (13.8, 16.25, 960, 214, "c", [("Fans at max. High Power Mode on.", 48, M, SOFT)]),
   (16.4, 19.0, 960, 142, "c", [("60 °C", 112, S, CYAN), (" instead of 71 to 72.", 112, S, INK)]), (16.6, 19.0, 960, 214, "c", [("One M4 Max, one four-minute test, fans at full speed.", 42, M, SOFT)]), (13.9, 16.25, 960, 1022, "c", [("PerfLimiter asks first.", 46, M, INK)]), (16.6, 19.0, 960, 1022, "c", [("Apple sets the top clock.", 60, S, INK)])],
  tall=[
   (.7, 2.0, 80, 1620, "l", [("One switch.", 120, S, INK)]),
   (5.9, 8.6, 80, 330, "l", [("Fans", 168, S, INK)]), (5.9, 8.6, 80, 490, "l", [("at max.", 168, S, INK)]), (6.3, 8.6, 80, 590, "l", [("Held at 5,814 RPM", 66, M, CYAN)]),
   (8.9, 10.85, 80, 330, "l", [("CPU", 72, S, BLUE)]), (8.9, 10.85, 80, 490, "l", [("4.51", 170, S, INK)]), (8.9, 10.85, 80, 610, "l", [("of 4.51 GHz", 100, S, INK)]),
   (10.95, 13.0, 80, 330, "l", [("GPU", 72, S, VIOLET)]), (10.95, 13.0, 80, 490, "l", [("97%", 170, S, INK)]), (10.95, 13.0, 80, 610, "l", [("at 1.58 GHz", 100, S, INK)]),
   (6.3, 13.0, 80, 1760, "l", [("PerfLimiter 2.4.2, MacBook Pro, M4 Max", 40, M, SOFT)]), (6.3, 13.0, 80, 1700, "l", [("As shown in the panel.", 48, M, INK)]),
   (13.35, 16.25, 540, 290, "c", [("The fastest state", 112, S, INK)]), (13.35, 16.25, 540, 410, "c", [("macOS allows.", 112, S, INK)]), (13.8, 16.25, 540, 496, "c", [("Fans at max. High Power Mode on.", 54, M, SOFT)]),
   (16.4, 19.0, 540, 300, "c", [("60 °C", 190, S, CYAN)]), (16.4, 19.0, 540, 410, "c", [("instead of 71 to 72.", 92, S, INK)]), (16.6, 19.0, 540, 488, "c", [("One M4 Max, one four-minute test,", 46, M, SOFT)]), (16.6, 19.0, 540, 546, "c", [("fans at full speed.", 46, M, SOFT)]), (13.9, 16.25, 540, 1700, "c", [("PerfLimiter asks first.", 60, M, INK)]), (16.6, 19.0, 540, 1700, "c", [("Apple sets the top clock.", 74, S, INK)])],
  end=(19.15, ["Free and open source"], "The switch is called Sustained performance since version 2.5.0.")),
 "windows": dict(length=14.4, url="openiteration.github.io/PerfLimiter-Windows", wide=[
   (.7, 2.0, 110, 1000, "l", [("One profile.", 104, S, INK)]),
   (5.5, 8.6, 110, 190, "l", [("Gaming", 58, S, AMBER)]), (5.5, 8.6, 110, 318, "l", [("Quick to full speed.", 128, S, INK)]), (5.9, 8.6, 110, 1020, "l", [("While plugged in, asks the processor to raise its speed sooner and hold it longer.", 40, M, INK)]),
   (8.95, 11.5, 960, 142, "c", [("The maker’s limits stay in force.", 108, S, INK)]), (9.3, 11.5, 960, 214, "c", [("This isn’t overclocking.", 48, M, SOFT)])],
  tall=[
   (.7, 2.0, 80, 1620, "l", [("One profile.", 120, S, INK)]),
   (5.5, 8.6, 80, 330, "l", [("Gaming", 72, S, AMBER)]), (5.5, 8.6, 80, 480, "l", [("Quick to", 156, S, INK)]), (5.5, 8.6, 80, 630, "l", [("full speed.", 156, S, INK)]),
   (5.9, 8.6, 80, 1560, "l", [("While plugged in, asks the", 56, M, INK)]), (5.9, 8.6, 80, 1632, "l", [("processor to raise its speed", 56, M, INK)]), (5.9, 8.6, 80, 1704, "l", [("sooner and hold it longer.", 56, M, INK)]),
   (8.95, 11.5, 540, 290, "c", [("The maker’s limits", 112, S, INK)]), (8.95, 11.5, 540, 410, "c", [("stay in force.", 112, S, INK)]), (9.3, 11.5, 540, 496, "c", [("This isn’t overclocking.", 54, M, SOFT)])],
  end=(11.65, ["for Windows", "Free and open source"], "Unsigned preview, tested on virtual machines so far.")),
}
F = FILMS[FILM]; LINES = F["tall" if TALL else "wide"]; MAC = FILM == "mac"; LEN = F["length"]
clamp = lambda x: max(0., min(1., x)); step = lambda a, b, t: (lambda x: x*x*(3-2*x))(clamp((t-a)/(b-a))); hexa = lambda h: np.array([int(h[i:i+2], 16) for i in (5, 3, 1)], np.float32)/255
def font(size, weight, mono=False): return K.NSFont.monospacedSystemFontOfSize_weight_(size, weight) if mono else K.NSFont.systemFontOfSize_weight_(size, weight)
def words(parts, mono=False):
    """A line as picture: premultiplied blue-green-red and coverage, with the baseline's place in it."""
    s = K.NSMutableAttributedString.alloc().init()
    for w, size, weight, c in parts: b = hexa(c); s.appendAttributedString_(K.NSAttributedString.alloc().initWithString_attributes_(w, {K.NSFontAttributeName: font(size, weight, mono), K.NSKernAttributeName: 0 if mono else -.022*size if size > 80 else -.008*size, K.NSForegroundColorAttributeName: K.NSColor.colorWithDeviceRed_green_blue_alpha_(float(b[2]), float(b[1]), float(b[0]), 1)}))
    big = max(p[1] for p in parts); w, h = int(s.size().width)+24, int(big*1.6); r = K.NSBitmapImageRep.alloc().initWithBitmapDataPlanes_pixelsWide_pixelsHigh_bitsPerSample_samplesPerPixel_hasAlpha_isPlanar_colorSpaceName_bytesPerRow_bitsPerPixel_(None, w, h, 8, 4, True, False, K.NSDeviceRGBColorSpace, w*4, 32)
    c = K.NSGraphicsContext.graphicsContextWithBitmapImageRep_(r); K.NSGraphicsContext.saveGraphicsState(); K.NSGraphicsContext.setCurrentContext_(c); s.drawWithRect_options_(K.NSMakeRect(12, big*.42, 9999, 0), 0); c.flushGraphics(); K.NSGraphicsContext.restoreGraphicsState()
    a = np.frombuffer(r.bitmapData(), np.uint8).reshape(h, w, 4).astype(np.float32)/255; return a[:, :, 2::-1].copy(), a[:, :, 3:].copy(), h-big*.42
def picture(path, size):
    im = K.NSImage.alloc().initWithContentsOfFile_(path); r = K.NSBitmapImageRep.alloc().initWithBitmapDataPlanes_pixelsWide_pixelsHigh_bitsPerSample_samplesPerPixel_hasAlpha_isPlanar_colorSpaceName_bytesPerRow_bitsPerPixel_(None, size, size, 8, 4, True, False, K.NSDeviceRGBColorSpace, size*4, 32)
    c = K.NSGraphicsContext.graphicsContextWithBitmapImageRep_(r); K.NSGraphicsContext.saveGraphicsState(); K.NSGraphicsContext.setCurrentContext_(c); im.drawInRect_(K.NSMakeRect(0, 0, size, size)); c.flushGraphics(); K.NSGraphicsContext.restoreGraphicsState(); a = np.frombuffer(r.bitmapData(), np.uint8).reshape(size, size, 4).astype(np.float32)/255; return a[:, :, 2::-1].copy(), a[:, :, 3:].copy(), size
CACHE = {}
def lay(im, key, make, x, y, align, k, rise=0.):
    if k <= .003: return
    if key not in CACHE: CACHE[key] = make()
    c, a, base = CACHE[key]; h, w = a.shape[:2]; x0 = x-(12 if align == "l" else w/2 if align == "c" else w-12); y0 = y-base+rise; ix, iy = int(math.floor(x0)), int(math.floor(y0)); m = np.float32([[1, 0, x0-ix], [0, 1, y0-iy]])
    c, a = (cv2.warpAffine(v, m, (w+1, h+1), flags=cv2.INTER_LINEAR) for v in (c, a[:, :, 0])); l, t, r, b = max(0, -ix), max(0, -iy), min(w+1, W-ix), min(h+1, H-iy)
    if r <= l or b <= t: raise SystemExit(f"outside the picture: {key}")
    q = im[iy+t:iy+b, ix+l:ix+r]; q *= 1-a[t:b, l:r, None]*k; q += c[t:b, l:r]*k
def shade(im, y0, y1, k, side=None):
    """A soft darkening behind words, from edge y0 to nothing at y1."""
    if k <= 0: return
    g = np.clip((np.arange(H)-y1)/(y0-y1), 0, 1).astype(np.float32); im *= (1-k*(g*g*(3-2*g)))[:, None, None]
YY, XX = np.mgrid[0:H, 0:W].astype(np.float32); VIG = 1-.42*np.clip(np.hypot((XX-W/2)/(W*.62), (YY-H/2)/(H*.62))-.55, 0, 1)[..., None]**1.5; rs = np.random.RandomState(3); NOISE = [cv2.GaussianBlur(rs.randn(H//4+160, W//4+160).astype(np.float32), (0, 0), s)*s*2 for s in (4, 9)]; GRAIN = [rs.randn(H, W, 1).astype(np.float32) for _ in range(6)]
def haze(im, t, amount, mask):
    """Hot air: the picture swims by a pixel or three."""
    d = []
    for i in (0, 1):
        n = NOISE[i]; o = int(t*(46+20*i)*1.0) % 150; q = n[o:o+H//4, 20:20+W//4]+NOISE[1-i][o//2:o//2+H//4, 60:60+W//4]; d.append(cv2.resize(q, (W, H), interpolation=cv2.INTER_CUBIC)*amount*mask)
    return cv2.remap(im, XX+d[0], YY+d[1]*1.3, cv2.INTER_LINEAR, borderMode=cv2.BORDER_REPLICATE)
def finish(im, t):
    x = (im.astype(np.float32)/255)**2.2; lum = x.max(2, keepdims=True); hot = x*np.clip((lum-.32)/.5, 0, 1); q = cv2.resize(hot, (W//4, H//4), interpolation=cv2.INTER_AREA); e = cv2.resize(q, (W//16, H//16), interpolation=cv2.INTER_AREA)
    g = cv2.GaussianBlur(q, (0, 0), 3)*.22+cv2.GaussianBlur(q, (0, 0), 12)*.22+cv2.resize(cv2.GaussianBlur(e, (0, 0), 11), (W//4, H//4), interpolation=cv2.INTER_LINEAR)*.42; x = (x+cv2.resize(g, (W, H), interpolation=cv2.INTER_LINEAR))*VIG
    return np.clip(x, 0, 1.6)**(1/2.2)
def calm(im, t):
    """Takes the flicker out of two fast moments, so that the film stays far from the flash limit (WCAG 2.3.1): the bright fan blades that sweep past in the dive, and the run over the red lines."""
    k = step(1.0, 1.5, t)*(1-step(2.35, 2.8, t))
    if k > 0:                                                                        # wide bright areas go down, small ones (the switch, its name) stay
        x = np.clip((im.max(2)-.35)/.3, 0, 1); q = cv2.GaussianBlur(cv2.resize(x, (W//8, H//8), interpolation=cv2.INTER_AREA), (0, 0), 16); im = im*(1-.50*k*cv2.resize(np.clip((q-.05)/.10, 0, 1), (W, H), interpolation=cv2.INTER_LINEAR))[..., None]
    if 4 <= t < 5.5:                                                                 # the lines start dim and soft and grow brighter slowly
        q = step(4.0, 5.4, t); r = cv2.GaussianBlur(np.clip((im[..., 2]-np.maximum(im[..., 1], im[..., 0])*1.25)/.12, 0, 1), (0, 0), 6)[..., None]; b = cv2.GaussianBlur(im, (0, 0), (9 if TALL else 6)*(1-q)+(2.2 if TALL else 1.2)); lum = b.max(2, keepdims=True); b = (b+(lum-b)*.10)*((.50 if TALL else .60)+.32*q); im = im*(1-r)+b*r
    return im
def frame(f):
    t = f/FPS; im = cv2.imread(os.path.join(SRC, f"f{f:04d}.png"))
    if im is None: raise SystemExit(f"picture {f} is missing in {SRC}")
    if im.shape[:2] != (H, W): im = cv2.resize(im, (W, H), interpolation=cv2.INTER_CUBIC)
    im = finish(calm(im.astype(np.float32)/255, t)*255 if MAC else im, t)
    if MAC:
        if 5.5 <= t < 8.6: im = haze(im, t, .8*step(5.6, 7.4, t), np.clip((XX/W-.45)/.2, 0, 1) if not TALL else np.clip((.42-YY/H)/.1, 0, 1))      # only the air beside the fan swims; a trembling red wheel would flicker
        elif 8.6 <= t < 13: im = haze(im, t, 1.5, np.clip(1-np.abs(YY/H-.42)/.30, 0, 1))
    end = step(F["end"][0]-.25, F["end"][0]+.45, t)
    if end > 0: im = im*(1-end*.86)*(1-end)+cv2.GaussianBlur(cv2.resize(im, (W//4, H//4), interpolation=cv2.INTER_AREA), (0, 0), 5).repeat(4, 0).repeat(4, 1)*(1-end*.80)*end if W % 4 == 0 and H % 4 == 0 else im*(1-.84*end)
    if not MAC: k = step(8.8, 9.2, t)*(1-end); shade(im, 0, 330 if not TALL else 760, .7*k); shade(im, 0, 430 if not TALL else 840, .7*step(5.3, 5.6, t)*(t < 8.6)); shade(im, H, H*(.80 if not TALL else .70), .8*step(5.7, 6.1, t)*(t < 8.6)); shade(im, H, H*.66, .8*step(.5, .9, t)*(1-step(1.8, 2.1, t)))
    if MAC:
        shade(im, H, H*.66, .8*step(.5, .9, t)*(1-step(1.8, 2.1, t))); k = step(13.2, 13.6, t)*(1-end); shade(im, 0, 330 if not TALL else 760, .72*k); [shade(im, H, H*(.80 if not TALL else .74), .80*step(13.6, 14.0, t)*(1-end)) for _ in (0, 1)]; shade(im, 0, 420 if not TALL else 820, .60*step(8.75, 9.0, t)*(t < 13)); shade(im, H, H*.84, .75*step(6.1, 6.5, t)*(t < 13))
    for i, (a, b, x, y, al, parts) in enumerate(LINES):
        cut = b in (8.6, 13.0); k = step(a, a+.30, t)*(1 if cut and MAC and t < b else 1-step(b-.16, b, t)); lay(im, i, lambda: words(parts), x, y, al, k if t < b else 0, 16*(1-step(a, a+.45, t))**2)
    e0, free, small = F["end"]; k = step(e0+.05, e0+.5, t); cx = W/2; m = 1.0 if not TALL else .86
    if k > 0:
        y = 330 if not TALL else 640; lay(im, "icon", lambda: picture(os.path.join(HERE, "../../../site/assets/icon.svg"), 190), cx, y+0, "c", k); lay(im, "name", lambda: words([("PerfLimiter", 168, S, INK)]), cx, y+190, "c", k)
        for j, l in enumerate(free): lay(im, "free%d" % j, lambda: words([(l, 60, M, INK)]), cx, y+290+74*j, "c", step(e0+.2, e0+.6, t))
        y += 290+74*(len(free)-1); lay(im, "url", lambda: words([(F["url"], 50 if not TALL else 47, M, AMBER if not MAC else CYAN)]), cx, y+100, "c", step(e0+.35, e0+.75, t))
        if small:
            for j, l in enumerate([small] if not TALL else ["The switch is called Sustained", "performance since version 2.5.0."] if MAC else ["Unsigned preview, tested on", "virtual machines so far."]): lay(im, "small%d" % j, lambda: words([(l, 44 if not TALL else 54, M, INK)]), cx, (985 if not TALL else 1600)+70*j, "c", step(e0+.5, e0+.9, t))
    im = im+GRAIN[f % 6]*.0045; return (np.clip(im, 0, 1)*255+.5).astype(np.uint8)
if __name__ == "__main__":
    if opt("still"):
        for t in opt("still").split(","): f = round(float(t)*FPS); cv2.imwrite(f"{OUT}/{FILM}-{FMT}-{float(t):05.2f}.png", frame(f)); print("still", t)
        sys.exit()
    a, b = round(float(opt("from", 0))*FPS), round(float(opt("to", LEN))*FPS); name = f"{OUT}/{opt('name', FILM+'-'+FMT)}.mp4"; sound = ["-ss", str(a/FPS), "-t", str((b-a)/FPS), "-i", opt("sound")] if opt("sound") else []; size = ["-vf", ("scale=iw/2:ih/2," if "--small" in A else "")+"scale=out_color_matrix=bt709:out_range=tv,format=yuv420p,setparams=range=tv:colorspace=bt709:color_primaries=bt709:color_trc=bt709"]
    p = subprocess.Popen(["ffmpeg", "-y", "-loglevel", "error", "-f", "rawvideo", "-pix_fmt", "bgr24", "-s", f"{W}x{H}", "-r", str(FPS), "-i", "-", *sound, *size, "-c:v", "libx264", "-preset", "slow", "-crf", opt("crf", "21"), "-maxrate", opt("rate", "4M"), "-bufsize", "4M", "-profile:v", "high", "-level", "4.1", "-c:a", "aac", "-b:a", "128k", "-shortest", "-movflags", "+faststart", name], stdin=subprocess.PIPE)
    for f in range(a, b): p.stdin.write(frame(f).tobytes())
    p.stdin.close(); sys.exit(p.wait())
