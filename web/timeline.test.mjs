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

// The lens fits. It crosses above the wall of the dial and below the lifted glass, then flies through the air channel without touching a fin.
const GPU = [-2.2, 1.4], lift = (p) => 1.5 * tl.smooth(0.2, 1, tl.mechanics(p).stack);
let tight = 9, wall = '';
for (let p = 0.07; p < 0.14; p += 0.0005) { const [x, y, z] = tl.cameraAt(p).pos, r = Math.hypot(x - GPU[0], y - GPU[1]); if (r < 3.6) tight = Math.min(tight, 2.3 + lift(p) - z); const turn = (Math.atan2(y - GPU[1], x - GPU[0]) * 180) / Math.PI; if (r > 3.3 && r < 4.1 && z < 2.55 && !(turn > -111 && turn < -81)) wall += ` ${p.toFixed(3)}`; }
is(tight > 0.15, 'the lens passes under the lifted glass', tight.toFixed(2)); is(!wall, 'and through the opening in the wall of the dial', wall);
for (const tall of [false, true]) { let hit = ''; for (let p = 0.346; p < 0.41; p += 0.0004) { const [x, y, z] = tl.cameraAt(p, tall).pos, r = Math.hypot(x - GPU[0], y - GPU[1]), turn = (Math.atan2(y - GPU[1], x - GPU[0]) * 180) / Math.PI; if ((r > 3.28 && r < 4.1 && z < 2.5 && !(turn > -31 && turn < -5) && !(turn > -111 && turn < -81)) || (r < 4.42 && z > 2.2 && z < 3.2)) hit += ` ${p.toFixed(3)}`; } is(!hit, `and out through the other one ${tall ? 'tall' : 'wide'}`, hit); }
const curve = [[2.27, -0.8], [2.42, 0.15], [2.52, 1.02]], bez = (t) => curve[0].map((_, i) => (1 - t) ** 2 * curve[0][i] + 2 * t * (1 - t) * curve[1][i] + t * t * curve[2][i]);
let near = 9, early = 1;
for (let p = 0.505; p < 0.535; p += 0.0002) { const [x, y, z] = tl.cameraAt(p).pos; if (y < -0.8 || y > 1.02 || z > 2.1) continue; let d = 9; for (let t = 0; t <= 1; t += 0.02) { const [a, b] = bez(t); d = Math.min(d, Math.hypot(x - a, y - b)); } near = Math.min(near, z > 1.6 ? 0.5 - Math.hypot(d, z - 1.6) : 0.5 - d); early = Math.min(early, tl.mechanics(p).fins); }
is(near > 0.12, 'the lens stays clear of the channel', near.toFixed(2)); is(early > 0.97, 'the fins stand open before the lens arrives', early.toFixed(2));
// The parts close in the opposite order on the way back, and every plate is home before the lid shuts.
is([0.93, 0.96].every((p) => tl.mechanics(p).seats.every((s) => s >= 0 && s <= 1)) && tl.mechanics(0.95).seats.every((s) => s < 1e-6) && tl.mechanics(0.95).lid > 1.7, 'the plates are in their seats before the lid moves');
is([0.137, 0.26, 0.345].every((p) => { const m = tl.mechanics(p); return m.stack === 0 && m.haze === 0 && m.section === 0; }), 'the dial is closed and clear at every reading');
for (const tall of [false, true]) { const a = tl.cameraAt(0.26, tall), b = tl.faceOn(tall); is(Math.hypot(...a.pos.map((x, i) => x - b.pos[i])) < 1.2 && b.at[0] === b.pos[0] && b.at[2] === b.pos[2], 'the comparison looks straight at the wall'); is(flat(tl.blend(a, b, 0).pos) === flat(a.pos) && flat(tl.blend(a, b, 1).pos) === flat(b.pos), 'and blends both ways'); }

// Page position to tour position and back, with sections of any height.
const knots = [[0, 0], [900, 0.1], [2700, 0.352], [3600, 0.38], [4300, 0.5], [5200, 0.52], [9000, 1]];
let ok = true, before = -1;
for (let y = -50; y <= 9100; y += 7) { const p = tl.progressAt(knots, y); if (p < before || p < 0 || p > 1) ok = false; before = p; if (y >= 0 && y <= 9000 && Math.abs(tl.pageAt(knots, p) - y) > 1e-6) ok = false; }
is(ok, 'page and tour positions convert both ways');
is(tl.progressAt([[0, 0], [0, 0.1], [0, 1]], 0) >= 0, 'an unmeasured page gives a number');

// The fans: a resting speed for every setting, quicker while the page moves, never backwards, and no leap after a long pause.
const run = (state, seconds, setting, pace = 0, dt = 1 / 60) => { let s = state, a = 0, least = 9, most = 0; for (let t = 0; t < seconds - 1e-9; t += dt) { s = tl.spin(s, dt, setting, pace); a += s.turn; least = Math.min(least, s.turn); most = Math.max(most, s.v); } return { s, a, least, most }; };
const REST = { auto: 0.7, 2400: 2.4, 3200: 3.5, 4200: 4.8 };
for (const [setting, v] of Object.entries(REST)) {
  is(tl.spin(null, 1 / 60, setting).v === v, `${setting} turns from the first picture on`); const ten = run(null, 10, setting); is(ten.s.v === v && Math.abs(ten.a - 10 * v) < 0.01, `${setting} keeps its speed for ten seconds`, String(ten.a));
  const up = run(ten.s, 0.5, setting, 3), top = run(up.s, 2, setting, 3).s.v; is(up.s.v > v + 0.9 * (top - v) && top <= tl.FAN.max && top > v * 1.25, `${setting} answers a scroll within half a second`, `${up.s.v} ${top}`);
  const coast = run(up.s, 0.9, setting); is(coast.s.v > v + 0.15 * (up.s.v - v) && coast.s.v < up.s.v, `${setting} runs down over about a second`, String(coast.s.v)); is(Math.abs(run(up.s, 9, setting).s.v - v) < 1e-9, `${setting} comes back to rest speed`); is(up.least > 0 && coast.least > 0, `${setting} never turns back`);
}
for (const pace of [0, 0.5, 4]) { const v = Object.keys(REST).map((k) => run(null, 3, k, pace).s.v); is(['auto', '2400', '3200', '4200'].every((k, i, l) => !i || run(null, 3, k, pace).s.v > run(null, 3, l[i - 1], pace).s.v - 1e-9), `faster settings stay faster at pace ${pace}`, v.join()); }
{ const slow = run(null, 6, '2400', 2, 1 / 30), fast = run(null, 6, '2400', 2, 1 / 120); is(Math.abs(slow.a - fast.a) / fast.a < 0.02, 'the same turn at 30 and 120 pictures a second', `${slow.a} ${fast.a}`); }
is(tl.spin(null, 0.05, '4200', 4).turn <= tl.FAN.step && tl.FAN.step < Math.PI / 13, 'less than half a blade from picture to picture');
{ let s = tl.spin(null, 1 / 60, 'auto'), most = 0; for (let i = 0; i < 30; i++) { s = tl.spin(s, 1 / 60, '4200'); most = Math.max(most, s.turn - tl.FAN.speed.auto / 60); } is(s.v > 0.7 && s.v < 4.8, 'a new setting is reached smoothly', String(s.v)); }
is(tl.paceOf(900, 900, 0.5, false) === 0 && tl.paceOf(90, 900, 0.1, false) === 1 && tl.paceOf(-90, 900, 0.1, false) === 1 && tl.paceOf(0.2, 900, 0.016, true) === 0 && tl.paceOf(9000, 900, 0.016, true) === 4 && tl.paceOf(90, 900, 0, true) === 0, 'pace: jumps, noise and missing time count as rest, both directions the same');
is([0, 0.06, 0.4, 0.5, 0.553, 0.6, 0.69, 0.95].every(tl.bladesSeen) && ![0.1, 0.2, 0.3, 0.75, 0.8, 0.9, 0.98, 1].some(tl.bladesSeen), 'the fans turn only where a blade can be seen');

console.log(`timeline: ${passed} checks passed, ${failed} failed`);
process.exit(failed ? 1 : 0);
