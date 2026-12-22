// Tests of the tour's timeline, without a browser: chapter edges, measured steps, reversals and page positions.
// Usage: node web/timeline.test.mjs
import * as tl from '../site/assets/js/timeline.js';
let passed = 0, failed = 0;
const is = (ok, name, extra = '') => { if (ok) passed++; else { failed++; console.log(`  FAIL ${name} ${extra}`); } };
const E = 1e-9, flat = (o) => JSON.stringify(o);

for (const [i, c] of tl.CHAPTERS.entries()) {
  is(tl.chapterAt(c.from).id === c.id && tl.chapterAt(c.stop).id === c.id, `chapter ${c.id} starts at ${c.from}`);
  if (i) is(tl.chapterAt(c.from - E).id === tl.CHAPTERS[i - 1].id && tl.CHAPTERS[i - 1].to === c.from, `no gap before ${c.id}`);
  is(c.from <= c.stop && c.stop <= Math.max(c.hold, c.stop) && c.hold <= c.to, `order inside ${c.id}`);
}
is(tl.CHAPTERS[0].from === 0 && tl.CHAPTERS.at(-1).to === 1, 'the tour runs from 0 to 1');

// Every label changes exactly at its place, and is the same on the way back.
const STEPS = { gpu: [[0.1, 100], [0.15, 80], [0.21, 50], [0.32, 30]], cpu: [[0.38, 100], [0.45, 50]], fans: [[0.52, 'auto'], [0.56, 2400], [0.59, 3200], [0.62, 4200], [0.66, 'auto']], llm: [[0.7, 100], [0.785, 30]] };
for (const [kind, list] of Object.entries(STEPS)) for (const [i, [at, value]] of list.entries()) {
  is(tl.stepAt(kind, at) === value, `${kind} is ${value} from ${at}`, String(tl.stepAt(kind, at)));
  if (i) is(tl.stepAt(kind, at - E) === list[i - 1][1], `${kind} is ${list[i - 1][1]} just before ${at}`);
}
const N = 4000, there = [], back = [];
const all = (p) => flat([tl.cameraAt(p, false), tl.cameraAt(p, true), tl.mechanics(p), tl.chapterAt(p).id, ...Object.keys(STEPS).map((k) => tl.stepAt(k, p))]);
for (let i = 0; i <= N; i++) there.push(all(i / N));
for (let i = N; i >= 0; i--) back[i] = all(i / N);
is(there.every((v, i) => v === back[i]), 'forwards and backwards give the same picture');
is(!there.some((v) => /null|NaN/.test(v)), 'no missing numbers');

// No jumps: the camera never moves far between neighbouring positions.
for (const tall of [false, true]) {
  let most = 0, where = 0;
  for (let i = 1; i <= N; i++) { const a = tl.cameraAt((i - 1) / N, tall), b = tl.cameraAt(i / N, tall), d = Math.hypot(...a.pos.map((x, n) => x - b.pos[n])) + Math.abs(a.fov - b.fov) * 0.1; if (d > most) { most = d; where = i / N; } }
  is(most < 0.5, `smooth camera ${tall ? 'tall' : 'wide'}`, `${most.toFixed(2)} cm at ${where}`);
}
// The camera stays above the table and the picture never turns upside down.
for (let i = 0; i <= 400; i++) for (const tall of [false, true]) { const c = tl.cameraAt(i / 400, tall); if (c.pos[2] < 0.4 || c.fov < 20 || c.fov > 80 || Math.abs(c.roll) > 0.2) { is(false, 'camera within bounds', `${i / 400} ${tall}`); break; } }
is(tl.mechanics(1).lid < 1e-6 && tl.mechanics(0).lid > 1.6, 'the lid is open at the start and shut at the end');
is(flat(tl.cameraAt(-1)) === flat(tl.cameraAt(0)) && flat(tl.cameraAt(2)) === flat(tl.cameraAt(1)), 'positions outside the tour are held');

// Page position to tour position and back, with sections of any height.
const knots = [[0, 0], [900, 0.1], [2700, 0.352], [3600, 0.38], [4300, 0.5], [5200, 0.52], [9000, 1]];
let ok = true, before = -1;
for (let y = -50; y <= 9100; y += 7) { const p = tl.progressAt(knots, y); if (p < before || p < 0 || p > 1) ok = false; before = p; if (y >= 0 && y <= 9000 && Math.abs(tl.pageAt(knots, p) - y) > 1e-6) ok = false; }
is(ok, 'page and tour positions convert both ways');
is(tl.progressAt([[0, 0], [0, 0.1], [0, 1]], 0) >= 0, 'an unmeasured page gives a number');

console.log(`timeline: ${passed} checks passed, ${failed} failed`);
process.exit(failed ? 1 : 0);
