#!/usr/bin/env python3
"""Makes the panel's picture for the close-ups: the real screenshot, enlarged 4 times, with its own words set again sharply on the same spot.
No word, number, curve or slider is changed: every text is found in the screenshot first and must match it, otherwise the script stops.
Usage: textures.py panel.png out-folder      (macOS; needs numpy, opencv, pyobjc)"""
import sys, os, numpy as np, cv2, AppKit as K
src, out = sys.argv[1:3]; os.makedirs(out, exist_ok=True); Z = 4
im = cv2.imread(src)[:, :, :3]; H, W = im.shape[:2]; big = cv2.resize(im, None, fx=Z, fy=Z, interpolation=cv2.INTER_CUBIC).astype(np.float32); real = big.copy()
R, M, S = K.NSFontWeightRegular, K.NSFontWeightMedium, K.NSFontWeightSemibold
# words, size in points, weight, rounded, left edge or right edge (negative), baseline; pixels of the screenshot, two for a point
TEXT = [("Overclock", 12.5, S, 0, 94, 884), ("High Power Mode on · fans held at 5,814 RPM ·", 10.5, R, 0, 94, 912), ("GPU may use 40 GB · CPU at 4.51 of 4.51 GHz", 10.5, R, 0, 94, 938),
        ("Extra brightness", 12.5, S, 0, 94, 1006), ("Brighter than macOS normally allows.", 10.5, R, 0, 94, 1034),
        ("CPU", 11, S, 0, 87, 1126), ("27 W", 11, M, 0, -669, 1126), ("59%", 22, S, 1, 46, 1202), ("P 4.51 GHz · E 1.99 GHz · 16 cores", 10, R, 0, 46, 1244),
        ("GPU", 11, S, 0, 87, 1330), ("33 W", 11, M, 0, -669, 1330), ("97%", 22, S, 1, 46, 1406), ("1.58 GHz", 10, R, 0, 46, 1449)]
def draw(words, pt, weight, rounded):
    """The words in white on black, at 2 x Z pixels a point; returns coverage 0..1 and the baseline."""
    f = K.NSFont.monospacedDigitSystemFontOfSize_weight_(pt, weight) if words[-1] in "W%" else K.NSFont.systemFontOfSize_weight_(pt, weight)
    if rounded: f = K.NSFont.fontWithDescriptor_size_(f.fontDescriptor().fontDescriptorWithDesign_(K.NSFontDescriptorSystemDesignRounded), pt)
    s = K.NSAttributedString.alloc().initWithString_attributes_(words, {K.NSFontAttributeName: f, K.NSForegroundColorAttributeName: K.NSColor.whiteColor()}); k = 2*Z; w, h = int((s.size().width+4)*k), int((pt*1.8)*k)
    r = K.NSBitmapImageRep.alloc().initWithBitmapDataPlanes_pixelsWide_pixelsHigh_bitsPerSample_samplesPerPixel_hasAlpha_isPlanar_colorSpaceName_bytesPerRow_bitsPerPixel_(None, w, h, 8, 4, True, False, K.NSDeviceRGBColorSpace, w*4, 32)
    c = K.NSGraphicsContext.graphicsContextWithBitmapImageRep_(r); K.NSGraphicsContext.saveGraphicsState(); K.NSGraphicsContext.setCurrentContext_(c); t = K.NSAffineTransform.transform(); t.scaleBy_(k); t.concat()
    s.drawWithRect_options_(K.NSMakeRect(2, pt*.5, 9999, 0), 0); c.flushGraphics(); K.NSGraphicsContext.restoreGraphicsState()
    return np.frombuffer(r.bitmapData(), np.uint8).reshape(h, w, 4)[:, :, 3].astype(np.float32)/255, h-pt*.5*k
light = np.zeros((H*Z, W*Z), np.float32)
for words, pt, weight, rounded, x, y in TEXT:
    a, base = draw(words, pt, weight, rounded); cols = np.where(a.max(0) > .2)[0]; rows = np.where(a.max(1) > .2)[0]; a = a[rows[0]-6:rows[-1]+7, cols[0]-6:cols[-1]+7]; base -= rows[0]-6; w = a.shape[1]
    gx = (x*Z if x > 0 else -x*Z-w); gy = int(y*Z-base); p = 26; area = real[gy-p:gy+a.shape[0]+p, gx-p:gx+w+p].mean(2)
    soft = cv2.GaussianBlur(cv2.resize(cv2.resize(a, None, fx=1/Z, fy=1/Z, interpolation=cv2.INTER_AREA), (w, a.shape[0]), interpolation=cv2.INTER_CUBIC), (0, 0), 1.2); m = cv2.matchTemplate(area.astype(np.float32), soft, cv2.TM_CCOEFF_NORMED); _, score, _, (dx, dy) = cv2.minMaxLoc(m)
    gx += dx-p; gy += dy-p; print(f"{score:.3f}  moved {dx-p:+d} {dy-p:+d}  {words}")
    if score < .9: sys.exit(f"does not match the screenshot: {words}")
    pad = 14; Y, X = slice(gy-pad, gy+a.shape[0]+pad), slice(gx-pad, gx+w+pad); full = cv2.copyMakeBorder(a, pad, pad, pad, pad, cv2.BORDER_CONSTANT); core = real[Y, X][full > .97]; colour = np.percentile(core, 70, axis=0)
    hole = (cv2.dilate(full, np.ones((21, 21))) > .02).astype(np.uint8); edge = 1-hole; b = big[Y, X]; num = cv2.GaussianBlur(b*edge[..., None], (0, 0), 16); den = cv2.GaussianBlur(edge.astype(np.float32), (0, 0), 16)[..., None]; fill = num/np.maximum(den, 1e-4)
    k = cv2.GaussianBlur(hole.astype(np.float32), (0, 0), 3)[..., None]; k = np.maximum(k, hole[..., None]); b = b*(1-k)+fill*k; big[Y, X] = b*(1-full[..., None])+colour*full[..., None]
    if words == "Overclock": light[Y, X] = cv2.GaussianBlur(hole.astype(np.float32), (0, 0), 6)
cv2.imwrite(f"{out}/panel.png", np.clip(big, 0, 255).astype(np.uint8)); cv2.imwrite(f"{out}/panel-title.png", (np.clip(light, 0, 1)*255).astype(np.uint8))      # the second one only says where light falls before the click
