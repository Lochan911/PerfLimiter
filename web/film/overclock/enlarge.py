#!/usr/bin/env python3
"""Enlarges the Windows app's own picture for the close-up. Edges are drawn together (a shock filter); nothing is added, moved or written.
Usage: enlarge.py performance.png out-folder"""
import sys, os, numpy as np, cv2
src, out = sys.argv[1:3]; os.makedirs(out, exist_ok=True); im = cv2.imread(src)[:, :, :3][3:-1, 3:-1]        # 3 pixels of the desktop behind the window are left out
def enlarge(a, z, rounds):
    x = cv2.resize(a, None, fx=z, fy=z, interpolation=cv2.INTER_CUBIC).astype(np.float32); x = cv2.GaussianBlur(x, (0, 0), z*.30); k = np.ones((3, 3), np.uint8)
    for _ in range(rounds):
        g = cv2.GaussianBlur(x, (0, 0), z*.42); lap = cv2.Laplacian(g.mean(2), cv2.CV_32F, ksize=5)[..., None]; w = np.clip(np.abs(lap)/2.0, 0, 1)*.6; x = x*(1-w)+np.where(lap < 0, cv2.dilate(x, k), cv2.erode(x, k))*w
    return cv2.GaussianBlur(x, (0, 0), z*.12)
cv2.imwrite(out+"/performance.png", np.clip(enlarge(im, 6, 7), 0, 255).astype(np.uint8)); cv2.imwrite(out+"/gaming.png", np.clip(enlarge(im[93:200, 396:533], 14, 14), 0, 255).astype(np.uint8))
