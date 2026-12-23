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
  K(0.0, [-9.6, -28.4, 14.4], [0.2, 2.2, 5.4], 35, 0, [0.215, 0.045]),
  K(0.04, [-9.2, -18.5, 10.2], [-1.4, 1.4, 3.9], 35, 0, [0.16, 0]),
  K(0.068, [-6.6, -9.4, 6.0], [-2.1, 1.6, 3.7], 41, 0, [0.12, 0]),
  K(0.09, [-3.9, -4.4, 3.42], [-2.2, 2.6, 2.95], 50, 0, [0.09, 0]),
  K(0.106, [-3.0, -2.35, 2.75], [-2.2, 3.9, 2.0], 52, 0, [0.14, 0]),
  K(0.124, [-2.72, -2.12, 1.86], [-2.2, 3.9, 1.6], 46, 0, [0.2, 0]),
  K(0.137, [-2.7, -2.1, 1.74], [-2.2, 3.9, 1.56], 43, 0, [0.205, 0]),
  K(0.345, [-2.62, -2.02, 1.74], [-2.2, 3.9, 1.56], 42.5, 0, [0.205, 0]),
  K(0.355, [-1.9, -0.9, 1.74], [0.4, 1.6, 1.62], 46, -2),
  K(0.366, [0.2, 0.2, 1.72], [2.7, -0.3, 1.66], 52, 0),
  K(0.376, [1.36, -0.16, 1.8], [2.95, -1.75, 1.95], 56, 3),
  K(0.386, [1.56, -1.12, 2.3], [2.88, -2.15, 2.1], 56, 3),
  K(0.397, [1.12, -2.75, 3.6], [2.85, -2.1, 2.15], 48, 1),
  K(0.41, [0.35, -4.4, 4.5], [2.85, -2.05, 2.15], 40),
  K(0.428, [-0.2, -5.6, 5.0], [2.8, -2.05, 2.15], 36),
  K(0.5, [-0.1, -5.5, 4.9], [2.8, -2.05, 2.15], 35.5),
  K(0.507, [0.9, -3.9, 3.5], [2.55, -1.3, 1.85], 42, 0, [0.12, 0]),
  K(0.513, [1.95, -2.05, 1.98], [2.38, 0.3, 1.58], 54, 2, [0.04, 0]),
  K(0.518, [2.3, -0.62, 1.62], [2.56, 1.9, 1.46], 62, 0, [0, 0]),
  K(0.524, [2.5, 0.75, 1.62], [3.2, 3.0, 1.1], 62, -4, [0, 0]),
  K(0.531, [2.35, 1.35, 2.6], [3.9, 2.4, 0.95], 56, -3, [0.08, 0]),
  K(0.542, [1.25, 0.3, 5.0], [4.2, 1.55, 0.9], 48, 0),
  K(0.553, [1.7, -1.3, 6.5], [4.1, 1.45, 0.9], 42),
  K(0.66, [1.8, -1.2, 6.3], [4.1, 1.45, 0.9], 42),
  K(0.685, [2.6, 0.9, 3.3], [6.0, 1.0, 0.9], 48, 6),
  K(0.71, [6.6, -3.2, 4.2], [2.6, -5.0, 1.7], 46, 5),
  K(0.735, [5.2, -8.4, 5.2], [1.3, -4.5, 1.7], 40, 2),
  K(0.757, [3.3, -9.9, 5.4], [1.0, -4.2, 1.7], 32),
  K(0.842, [3.1, -9.8, 5.3], [1.0, -4.2, 1.7], 32),
  K(0.876, [-2.7, -10.2, 6.8], [-3.6, -3.7, 1.7], 31),
  K(0.915, [-2.8, -10.4, 7.0], [-3.6, -3.7, 1.7], 31),
  K(0.945, [-0.6, -19.0, 27.0], [0, -0.4, 1.4], 30),
  K(0.97, [0, -0.05, 44], [0, 0, 1.6], 28, 0, [0, 0]),
  K(1, [0, -0.05, 44], [0, 0, 1.6], 28, 0, [0, 0]),
];
/* On a tall screen the instrument sits in the upper part and the words below it. */
const TALL = WIDE.map((k) => ({ ...k, fov: Math.min(74, k.fov * 1.42), shift: [0, -0.2] }));
const tall = (p, change) => { const k = TALL.find((x) => x.p === p); if (!k) throw new Error(`no camera at ${p}`); Object.assign(k, change); };
tall(0, { pos: [-4.6, -19.5, 14.5], at: [-0.1, -0.9, 2.4], fov: 43, shift: [0, 0.27] }); tall(0.04, { pos: [-6.2, -21, 11.5], at: [-1.2, 1.0, 3.6], fov: 47, shift: [0, 0.06] });
tall(0.068, { fov: 56, shift: [0, -0.02] }); tall(0.09, { fov: 64, shift: [0, -0.05] }); tall(0.106, { fov: 66, shift: [0, -0.12] });
for (const p of [0.124, 0.137, 0.345]) tall(p, { pos: [-2.2, -3.7, 1.78], fov: 67, shift: [0, -0.3] });
tall(0.09, { pos: [-2.4, -5.6, 3.6] }); tall(0.106, { pos: [-1.9, -4.5, 2.8] }); tall(0.355, { pos: [-2.0, -1.5, 1.76], fov: 66 });
for (const p of [0.428, 0.5]) tall(p, { fov: 54, at: [2.75, -2.05, 1.9] });
for (const p of [0.513, 0.518, 0.524]) tall(p, { fov: 74, shift: [0, -0.05] });
for (const p of [0.553, 0.66]) tall(p, { fov: 62, pos: [1.6, -2.2, 8.2] });
for (const p of [0.757, 0.842]) tall(p, { fov: 52, at: [0.8, -3.9, 1.6] });
for (const p of [0.876, 0.915]) tall(p, { fov: 44 });
tall(0.97, { shift: [0, 0], fov: 52 }); tall(1, { shift: [0, 0], fov: 52 });

/* Straight in front of the measuring wall: here both recorded results lie in one plane. */
export const faceOn = (isTall, shape = isTall ? 0.46 : 1.6) => (isTall ? { pos: [-2.2, -3.7, 1.56], at: [-2.2, 3.9, 1.56], fov: tighter(65, shape, 1), roll: 0, shift: [0, -0.3] } : { pos: [-2.2, -2.0, 1.56], at: [-2.2, 3.9, 1.56], fov: wider(40, shape), roll: 0, shift: [0.205, 0] });
/* The chapter collection: the lens goes twelve degrees round the instrument and closer to its rim. */
export const COLLECTION = { wide: { pos: [1.75, -17.4, 7.5], at: [0.35, -4.2, 4.6], fov: 30, roll: 0, shift: [0.2, 0.02] }, tall: { pos: [1.75, -19.4, 7.6], at: [0.42, -4.2, 4.55], fov: 52, roll: 0, shift: [0, -0.2] } };
export const blend = (a, b, t) => { const v = (x, y) => x.map((n, i) => lerp(n, y[i], t)); return { pos: v(a.pos, b.pos), at: v(a.at, b.at), fov: lerp(a.fov, b.fov, t), roll: lerp(a.roll, b.roll, t), shift: v(a.shift, b.shift) }; };

function mix(keys, p) {
  const i = Math.max(1, keys.findIndex((k) => k.p >= p)), a = keys[i - 1], b = keys[i], z = keys[i - 2] ?? a, c = keys[i + 1] ?? b, h = b.p - a.p, t = clamp((p - a.p) / h);
  // Hermite curve through the keys; the slope at a key is that of its neighbours, so nothing kinks in either direction.
  const s = (f) => { const m0 = a === z ? 0 : ((f(b) - f(z)) / (b.p - z.p)) * h, m1 = b === c ? 0 : ((f(c) - f(a)) / (c.p - a.p)) * h, d = f(b) - f(a), k = (m) => (Math.abs(m) > 3 * Math.abs(d) ? 3 * d * Math.sign(m * d || 1) : m * d < 0 ? 0 : m), n0 = k(m0), n1 = k(m1), t2 = t * t, t3 = t2 * t;
    return (2 * t3 - 3 * t2 + 1) * f(a) + (t3 - 2 * t2 + t) * n0 + (3 * t2 - 2 * t3) * f(b) + (t3 - t2) * n1; };
  const v = (g) => [0, 1, 2].map((n) => s((k) => k[g][n]));
  return { pos: v('pos'), at: v('at'), fov: s((k) => k.fov), roll: s((k) => k.roll), shift: [s((k) => k.shift[0]), s((k) => k.shift[1])] };
}
/* shape: width divided by height. A tablet has more room beside the words than a phone, so the closed-up instrument starts higher there. */
/* A squarer window keeps the whole wall between the words and the right edge. */
const wider = (fov, shape) => (2 * Math.atan(Math.tan(rad(fov) / 2) * Math.max(1, 1.6 / shape)) * 180) / Math.PI;
const tighter = (fov, shape, k) => fov + (2 * Math.atan(Math.tan(rad(fov) / 2) * 0.7) * 180 / Math.PI - fov) * clamp((shape - 0.52) / 0.23) * k;
export const cameraAt = (p, isTall = false, shape = isTall ? 0.46 : 1.6) => {
  const cam = mix(isTall ? TALL : WIDE, clamp(p));
  // A phone whose browser bars are showing is shorter: there the words reach further down, so the instrument starts lower and the fans stay in view. tour.css moves the still picture by the same amount.
  if (isTall) cam.shift[1] += (shape >= 0.5 && shape < 0.6 ? 0.08 : -0.13 * clamp((shape - 0.52) / 0.2)) * (1 - smooth(0, 0.04, p));
  // A tablet sees more of the wall than a phone. A longer lens keeps the opening out of the picture.
  if (isTall) cam.fov = tighter(cam.fov, shape, smooth(0.112, 0.137, p) * (1 - smooth(0.345, 0.355, p)));
  else { const k = smooth(0.112, 0.137, p) * (1 - smooth(0.345, 0.355, p)); if (k) cam.fov += (wider(cam.fov, shape) - cam.fov) * k; }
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

/* The fans. speed: radians a second on screen for each setting, a slowed picture and not the real speed. They always turn, faster while the page moves, and always forwards.
   base: resting speed on its way to the setting. pace: how fast the page moved lately, in windows a second. boost: 0 to 1, up at once and down slowly. */
export const FAN = { speed: { auto: 0.7, 2400: 2.4, 3200: 3.5, 4200: 4.8 }, max: 7.2, rise: 0.16, fall: 0.9, change: 0.4, step: 0.2 };
/* Where a blade can be seen, found by drawing every place at two blade angles, for wide and tall windows. Elsewhere they need no drawing. */
const SEEN = [[0, 0.085], [0.355, 0.715], [0.92, 0.968]];
export const bladesSeen = (p) => SEEN.some(([a, b]) => p >= a && p <= b);
export function spin(was, dt, setting, pace = 0) {
  const goal = FAN.speed[setting], near = (v, to, tau) => { const n = to + (v - to) * Math.exp(-dt / tau); return Math.abs(n - to) < 0.002 ? to : n; };
  const base = was ? near(was.base, goal, FAN.change) : goal, kept = Math.max(pace, (was?.pace ?? 0) * Math.exp(-dt / 0.12)), push = smooth(0.06, 1.6, kept), boost = near(was?.boost ?? 0, push, push > (was?.boost ?? 0) ? FAN.rise : FAN.fall);
  const v = Math.min(FAN.max, base + 0.8 * boost * Math.max(base, 1.8));
  // A blade never moves half the way to the next one between two pictures, so the wheel can't seem to turn back.
  return { base, pace: kept < 0.01 ? 0 : kept, boost, v, turn: Math.min(v * dt, FAN.step) };
}
/* How fast the page moves, in windows a second. A jump by a link, a new size or Back is not a movement: byHand says that a wheel, finger or key was just used. */
export const paceOf = (pixels, height, dt, byHand) => { const d = Math.abs(pixels) / Math.max(1, height); return !(dt > 0) || d < 0.0008 || (d > 0.6 && !byHand) ? 0 : Math.min(4, d / dt); };

/* The owner's own panel, as a sheet of glass. Places are [x, y, z, width] on the lid in centimetres, z towards the visitor. On a wide first screen it stands in front of the lid and faces the visitor;
   with the first turn of the wheel it goes back to its rest in the lid. A tall window has the same picture under its words instead, so there it stays in the lid. */
export const SHEET = { size: [717, 769], rest: [0, -7.75, 0, 9.9], out: [0.45, -5.75, 3.6, 11.2], turn: [3, -17, -3.4] };

/* Everything the renderer needs apart from measured values, which the page adds. */
export function mechanics(p, isTall = false) {
  const close = smooth(0.95, 0.97, p);
  return {
    lid: rad(lerp(lerp(101, 108, smooth(0, 0.035, p)), 0, close)), menu: 1 - smooth(0.95, 0.962, p), sheet: isTall ? 0 : 1 - smooth(0, 0.036, p), dial: dialAngle(dialAt(p)), shutter: shutterAt(p) * SHUT,
    lever: rad(lerp(24, -24, smooth(0.887, 0.903, p))), room: smooth(0.05, 0.12, p) * (1 - smooth(0.37, 0.42, p)) * 0.85 + 0.15, path: 1,
    // The dial's three layers: parted while the lens goes through, shut before the first reading.
    section: smooth(0.004, 0.04, p) * (1 - smooth(0.082, 0.1, p)), stack: smooth(0.012, 0.058, p) * (1 - smooth(0.106, 0.133, p)), haze: smooth(0.078, 0.104, p) * (1 - smooth(0.112, 0.136, p)),
    // The shutter rolls off the mouth of the channel, then its fins part one after the other. Leaving, the order is reversed.
    roll: smooth(0.5, 0.5105, p) * (1 - smooth(0.678, 0.695, p)), fins: smooth(0.503, 0.517, p) * (1 - smooth(0.662, 0.678, p)),
    // The chapter plates come up a little and drop into their seats one by one before the lid shuts.
    seats: [0, 1, 2, 3, 4].map((i) => smooth(0.918, 0.932, p) * (1 - smooth(0.933 + i * 0.0024, 0.94 + i * 0.0024, p))),
    blade: 1 - smooth(0.03, 0.085, p),                                    // far away in the shade of the wheel, the blades need more light
    grain: clamp((p - 0.678) / 0.056), spot: p < 0.02 ? 0.01 : lerp(0.01, 1, clamp((p - 0.02) / 0.88)),
  };
}
