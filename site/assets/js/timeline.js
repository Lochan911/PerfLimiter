/* The tour as plain numbers. Pure functions only: the same progress always gives the same picture, forwards and backwards.
   Units are centimetres on the instrument, Z up. */
const rad = (d) => (d * Math.PI) / 180, clamp = (x, a = 0, b = 1) => Math.min(b, Math.max(a, x));
export const smooth = (a, b, x) => { const t = clamp((x - a) / (b - a)); return t * t * (3 - 2 * t); };
const lerp = (a, b, t) => a + (b - a) * t;

/* from, to: share of the tour. hold: until here the text stays in place; from hold to to it makes room for the next. stop: where a link lands. */
export const CHAPTERS = [
  { id: 'top', n: '', title: 'All controls', from: 0, hold: 0, to: 0.1, stop: 0 },
  { id: 'gpu', n: '01', title: 'GPU', from: 0.1, hold: 0.352, to: 0.38, stop: 0.137 },
  { id: 'cpu', n: '02', title: 'CPU', from: 0.38, hold: 0.5, to: 0.52, stop: 0.428 },
  { id: 'fans', n: '03', title: 'Fans', from: 0.52, hold: 0.678, to: 0.7, stop: 0.553 },
  { id: 'local-ai', n: '04', title: 'Local AI', from: 0.7, hold: 0.842, to: 0.86, stop: 0.757 },
  { id: 'hand-back', n: '05', title: 'Restore', from: 0.86, hold: 0.93, to: 1, stop: 0.876 },
];
/* Both ways between page position and tour position. knots: rising pairs [page y, progress]. */
const between = (list, x, i, j) => { let n = 1; while (n < list.length - 1 && x > list[n][i]) n++; const a = list[n - 1], b = list[n], w = b[i] - a[i]; return a[j] + (b[j] - a[j]) * (w > 0 ? clamp((x - a[i]) / w) : 1); };
export const progressAt = (knots, y) => between(knots, y, 0, 1);
export const pageAt = (knots, p) => between(knots, p, 1, 0);
export const chapterAt = (p) => CHAPTERS.findLast((c) => p >= c.from) ?? CHAPTERS[0];

/* Measured or example settings by position. A value holds until the next one starts. */
const STEPS = {
  gpu: [[0, 100], [0.15, 80], [0.21, 50], [0.32, 30], [0.38, 100]],
  cpu: [[0, 100], [0.45, 50], [0.52, 100]],
  fans: [[0, 'auto'], [0.56, 2400], [0.59, 3200], [0.62, 4200], [0.66, 'auto']],
  llm: [[0, 100], [0.785, 30], [0.86, 100]],
};
export const stepAt = (kind, p) => STEPS[kind].findLast(([from]) => p >= from)[1];

/* Camera: progress, position, point looked at, vertical lens angle, bank, picture shift (share of width and height). */
const K = (p, pos, at, fov, roll = 0, shift = [0.17, 0]) => ({ p, pos, at, fov, roll: rad(roll), shift });
const WIDE = [
  K(0.0, [-4.6, -31.5, 15.5], [0, 2.6, 5.6], 32, 0, [0.185, 0.055]),
  K(0.045, [-4.0, -25.5, 12.8], [-0.4, 1.2, 3.6], 35, 0, [0.175, 0.01]),
  K(0.085, [-0.9, -12.0, 5.4], [-2.2, 0.8, 1.7], 38),
  K(0.115, [-1.75, -4.9, 2.05], [-2.4, 2.2, 1.5], 42),
  K(0.145, [-2.4, -2.35, 1.68], [-2.2, 4.4, 1.5], 47, 0, [0.205, 0]),
  K(0.3, [-2.35, -2.2, 1.68], [-2.2, 4.4, 1.5], 46, 0, [0.205, 0]),
  K(0.335, [-1.9, -0.3, 1.74], [0.4, 2.9, 1.6], 48, -2),
  K(0.36, [-0.3, 0.65, 1.78], [2.4, -0.5, 1.75], 50, 3),
  K(0.38, [1.5, 0.2, 1.95], [4.4, -0.7, 1.7], 52, 4),
  K(0.405, [0.7, -2.2, 4.0], [2.95, -1.9, 2.0], 50, 2),
  K(0.43, [-0.2, -5.6, 5.0], [2.8, -2.05, 2.15], 38),
  K(0.5, [-0.1, -5.5, 4.9], [2.8, -2.05, 2.15], 37),
  K(0.53, [-0.2, -2.4, 6.4], [3.9, 0.6, 1.2], 42, -3),
  K(0.56, [0.2, 1.2, 7.7], [4.2, 1.45, 0.9], 39),
  K(0.655, [0.4, 1.25, 7.4], [4.2, 1.45, 0.9], 39),
  K(0.685, [2.4, 1.4, 3.4], [6.0, 1.2, 0.9], 46, 7),
  K(0.71, [6.6, -3.2, 4.2], [2.6, -5.0, 1.7], 46, 5),
  K(0.735, [5.2, -8.4, 5.2], [1.3, -4.5, 1.7], 40, 2),
  K(0.76, [3.3, -9.9, 5.4], [1.2, -4.2, 1.7], 33),
  K(0.835, [3.1, -9.8, 5.3], [1.2, -4.2, 1.7], 33),
  K(0.875, [-2.7, -10.2, 6.8], [-3.6, -3.7, 1.7], 31),
  K(0.915, [-2.8, -10.4, 7.0], [-3.6, -3.7, 1.7], 31),
  K(0.945, [-0.6, -19.0, 27.0], [0, -0.4, 1.4], 30),
  K(0.97, [0, -0.05, 44], [0, 0, 1.6], 28, 0, [0, 0]),
  K(1, [0, -0.05, 44], [0, 0, 1.6], 28, 0, [0, 0]),
];
/* On a tall screen the instrument sits in the upper part and the words below it. */
const TALL = WIDE.map((k) => ({ ...k, fov: Math.min(72, k.fov * 1.42), shift: [0, -0.2] }));
const tall = (p, change) => Object.assign(TALL.find((k) => k.p === p), change);
tall(0, { pos: [-1.6, -31, 14], at: [0, 1.4, 4.2], fov: 45, shift: [0, 0.645] }); tall(0.045, { pos: [-2.8, -25, 13], at: [-0.5, 0.8, 2.6], fov: 46, shift: [0, 0] });
tall(0.115, { pos: [-2.3, -6.2, 2.3], fov: 62 }); tall(0.145, { pos: [-2.48, -4.35, 1.74], fov: 66, shift: [0, -0.255] }); tall(0.3, { pos: [-2.46, -4.2, 1.74], fov: 65, shift: [0, -0.255] }); tall(0.335, { pos: [-2.2, -1.2, 1.74], fov: 68 });
for (const p of [0.43, 0.5]) tall(p, { fov: 58, at: [2.75, -2.05, 1.9] });
for (const p of [0.56, 0.655]) tall(p, { fov: 72, pos: [-0.6, 1.2, 8.2] });
for (const p of [0.76, 0.835]) tall(p, { fov: 52, at: [1.0, -3.9, 1.6] });
for (const p of [0.875, 0.915]) tall(p, { fov: 44 });
tall(0.97, { shift: [0, 0], fov: 52 }); tall(1, { shift: [0, 0], fov: 52 });

function mix(keys, p) {
  const i = Math.max(1, keys.findIndex((k) => k.p >= p)), a = keys[i - 1], b = keys[i], z = keys[i - 2] ?? a, c = keys[i + 1] ?? b, h = b.p - a.p, t = clamp((p - a.p) / h);
  // Hermite curve through the keys; the slope at a key is that of its neighbours, so nothing kinks in either direction.
  const s = (f) => { const m0 = a === z ? 0 : ((f(b) - f(z)) / (b.p - z.p)) * h, m1 = b === c ? 0 : ((f(c) - f(a)) / (c.p - a.p)) * h, d = f(b) - f(a), k = (m) => (Math.abs(m) > 3 * Math.abs(d) ? 3 * d * Math.sign(m * d || 1) : m * d < 0 ? 0 : m), n0 = k(m0), n1 = k(m1), t2 = t * t, t3 = t2 * t;
    return (2 * t3 - 3 * t2 + 1) * f(a) + (t3 - 2 * t2 + t) * n0 + (3 * t2 - 2 * t3) * f(b) + (t3 - t2) * n1; };
  const v = (g) => [0, 1, 2].map((n) => s((k) => k[g][n]));
  return { pos: v('pos'), at: v('at'), fov: s((k) => k.fov), roll: s((k) => k.roll), shift: [s((k) => k.shift[0]), s((k) => k.shift[1])] };
}
/* shape: width divided by height. A tablet has more room beside the words than a phone, so the closed-up instrument starts higher there. */
export const cameraAt = (p, isTall = false, shape = 0.46) => {
  const cam = mix(isTall ? TALL : WIDE, clamp(p));
  if (isTall) cam.shift[1] -= 0.13 * clamp((shape - 0.52) / 0.2) * (1 - smooth(0, 0.045, p));
  return cam;
};

/* Dial angle for a setting: 0 at the lower left, limits off at the lower right, as on the app's slider. */
export const dialAngle = (level) => rad(228 - 276 * (level / 100));
/* The dial moves continuously between stops and settles on each one. */
export function dialAt(p) {
  const s = STEPS.gpu; let a = 100;
  for (let i = 1; i < s.length - 1; i++) a = lerp(a, s[i][1], smooth(s[i][0] - 0.018, s[i][0] + 0.004, p));
  return lerp(a, 100, smooth(0.372, 0.4, p));
}
export const SHUT = ((2 * Math.PI) / 12) * 0.52 * (1 - 48.1 / 93.1);                 // the opening shrinks like the measured busy time
export const shutterAt = (p) => smooth(0.436, 0.454, p) - smooth(0.515, 0.535, p);

/* Everything the renderer needs apart from measured values, which the page adds. */
export function mechanics(p) {
  const close = smooth(0.938, 0.968, p);
  return {
    lid: rad(lerp(lerp(99, 106, smooth(0, 0.035, p)), 0, close)), menu: 1 - smooth(0.94, 0.955, p), dial: dialAngle(dialAt(p)), shutter: shutterAt(p) * SHUT,
    lever: rad(lerp(24, -24, smooth(0.887, 0.903, p))), room: smooth(0.05, 0.12, p) * (1 - smooth(0.37, 0.42, p)) * 0.85 + 0.15, path: 1,
    grain: clamp((p - 0.678) / 0.056), spot: p < 0.02 ? 0.01 : lerp(0.01, 1, clamp((p - 0.02) / 0.88)),
  };
}
