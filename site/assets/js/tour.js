/* The tour. The page's own scroll position decides everything; this file only reads it.
   timeline.js  progress -> camera, chapter, setting (pure functions)
   scene.js     draws one frame when asked
   this file    reads scroll, pointer and buttons, updates the words, and asks for a frame only when something changed
   Kept apart on purpose: place in the tour (scroll), a visitor's own settings (hold), the comparison (versus), the chapter collection (book) and a long jump (trip). */
import { $, $$, el, num } from './lib.js';
import { bench as results } from './demo.js';
import * as line from './timeline.js';

const root = document.documentElement, tour = $('#tour'), stage = $('#stage'), canvas = $('#scene'), rail = $('#rail'), view = window.perflimiterView;
const live = () => root.classList.contains('live');
const clamp = (x, a = 0, b = 1) => Math.min(b, Math.max(a, x));
const sections = line.CHAPTERS.map((c) => ({ ...c, node: document.getElementById(c.id) }));
const FEATURED = { gpu: 50, cpu: 50, fans: 'auto', llm: 30 }, KIND = { gpu: 'gpu', cpu: 'cpu', fans: 'fans', 'local-ai': 'llm' };
const boxes = Object.fromEntries(Object.entries(KIND).map(([id, kind]) => [kind, document.getElementById(id)]));
const hold = { gpu: null, cpu: null, fans: null, llm: null };          // a visitor's own choice, kept while its chapter is in view
const scales = $('#versus'), pin = $('[data-compare]', scales), divider = $('#divider'), sides = $$('.side', scales), panel = $('#gpu .panel');
let bench = null, world = null, loading = null, tall = false, W = 1, H = 1, tops = [], knots = [[0, 0], [1, 1]];

/* ---- words ---- */
const SEEN = {
  gpu: (r, b) => (r === b ? 'Inside the GPU dial. On the far wall, two silver bars fill their outlines. Limits are off.' : `Inside the GPU dial. On the far wall, two amber bars start at the same line. GPU power reaches ${pct(r.power_w, b.power_w)}% of its outline, throughput ${pct(r.gflops, b.gflops)}%.`),
  cpu: (r, b) => `A toothed timing wheel with a brass hub. ${r === b ? 'Its slits are fully open and light comes through all of them.' : 'A second wheel in front of it covers part of each slit, so less light comes through.'}`,
  llm: (r, b) => `Four sheets of smoked glass in front of two rows of marks. ${r === b ? 'Both rows are complete. Limits are off.' : 'The upper row, for reading the prompt, is shorter.'}`,
};
const pct = (a, b) => Math.round((a / b) * 100);
const cap = { 80: 56, 50: 35, 30: 21 };
const SAY = {
  gpu: (r, b) => (r === b ? ['Limits off. This is the starting point.', `A fresh test with limits off averaged ${num(b.power_w, 1)} W and ${num(b.gflops)} GFLOP/s. The CPU has no limit. Fans and GPU memory stay on Auto.`]
    : [r.level === 50 ? `Half the GPU power. ${pct(r.gflops, b.gflops)}% of the throughput.` : `${pct(r.power_w, b.power_w)}% of the GPU power. ${pct(r.gflops, b.gflops)}% of the throughput.`,
      `On one M4 Max, a ${cap[r.level]} W target brought average GPU power from ${num(b.power_w, 1)} W to ${num(r.power_w, 1)} W. The same test ran slower, from ${num(b.gflops)} to ${num(r.gflops)} GFLOP/s.`]),
  cpu: (r, b) => (r === b ? ['Limits off. This is the starting point.'] : ['CPU at 50%. Low Power Mode turns on too.']),
  llm: (r, b) => (r === b ? ['Limits off. This is the starting point.'] : ['Answers came out almost as fast. Long prompts took longer to read.']),
  fans: (v) => (v === 'auto' ? ['Auto. macOS runs the fans.'] : [`Custom. Both fans aim for ${num(v)} RPM.`]),
};
const DIGITS = { power_w: 1, gflops: 0, busy_pct: 1, cpu_w: 1, mops: 0, prefill_tok_s: 0, decode_tok_s: 1, chip_w: 1 };
const row = (kind, level) => bench[kind].rows.find((r) => r.level === level) ?? bench[kind].rows.at(-1);
const shown = {};
function tell(kind, value) {
  if (shown[kind] === value) return;
  shown[kind] = value;
  const box = boxes[kind], say = $('[data-say]', box);
  $$('[data-set]', box).forEach((b) => b.setAttribute('aria-pressed', String(b.dataset.set === String(value))));
  if (kind === 'fans') { say.textContent = SAY.fans(value)[0]; return; }
  if (!bench) return;                                                   // the printed 50% and 30% results stay
  const r = row(kind, value), b = bench[kind].rows.at(-1), [title, body] = SAY[kind](r, b); box.classList.toggle('free', r === b);
  say.textContent = title;
  if (body) $('[data-body]', box).textContent = body;
  $$('[data-v]', box).forEach((n) => { n.textContent = num(r[n.dataset.v], DIGITS[n.dataset.v]); });
  $$('[data-was]', box).forEach((n) => { const k = n.dataset.was, u = k === 'busy_pct' ? '%' : k.endsWith('_w') ? ' W' : ''; n.textContent = r === b ? 'Limits off' : `Off: ${num(b[k], DIGITS[k])}${u}`; });
  $$('[data-bar]', box).forEach((n) => n.setAttribute('stroke-dasharray', `${(100 * r[n.dataset.bar]) / b[n.dataset.bar]} 100`));
  if (kind === 'gpu') { for (const n of $$('[data-col]', box)) n.textContent = num(r[n.dataset.col], DIGITS[n.dataset.col]); sides[0].textContent = $('[data-col-name]', box).textContent = r === b ? 'Limits off' : `GPU ${value}%`; valued(); if (!live()) { if (r === b) table(false); pin.disabled = r === b; } }
  if (!live()) { swap($('[data-still] picture', box), { gpu: `gpu-${value}`, cpu: `cpu-${value}`, llm: value === 100 ? 'local-ai-100' : 'local-ai' }[kind]); $('[data-still] img', box).alt = SEEN[kind](r, b); }
}
function swap(picture, name) {
  for (const s of $$('source', picture)) { if (s.srcset.includes('-tab.')) s.dataset.tab = ''; s.srcset = s.srcset.replace(/shots\/(?:top|gpu|cpu|fans|local-ai|hand-back)(?:-(?:100|80|50|30))?/g, `shots/${name}`).replace(/-(?:tab|tall)(?=\.)/g, name === 'top' && 'tab' in s.dataset ? '-tab' : '-tall'); }
  $('img', picture).src = `./assets/shots/${name}.webp`;
}

/* ---- where we are ---- */
function measure(draw = true) {
  const y = tour.getBoundingClientRect().top + scrollY;
  tops = sections.map((s) => s.node.getBoundingClientRect().top + scrollY);
  tops.push(y + tour.offsetHeight - innerHeight);
  const h = stage.clientHeight, leg = $('.leg').offsetHeight;
  knots = sections.flatMap((s, i) => (i === 0 ? [[tops[0], 0]] : i === sections.length - 1 ? [[tops[i], s.from], [tops[i] + leg - h, s.hold], [tops[i] + leg, 0.957], [tops[i + 1], 1]] : [[tops[i], s.from], [tops[i + 1] - h, s.hold]]));
  W = stage.clientWidth; H = stage.clientHeight; tall = W / H < 0.9 || W <= 940;
  // Links, addresses, Back and Forward all use the browser's own landing place, so that place is each chapter's stop.
  const pad = parseFloat(getComputedStyle(root).scrollPaddingTop) || 0;
  sections.forEach((s, i) => { s.node.style.scrollMarginTop = live() && i ? `${Math.round(tops[i] - pad - line.pageAt(knots, s.stop))}px` : ''; });
  if (world && draw) fit();
}
/* A new size empties the canvas, so it is drawn again at once, before the browser shows it. */
let sized = ''; function fit() { const r = ratio(), size = `${W}x${H}@${r}`; if (size === sized || W < 2 || H < 2) return; sized = size; world.resize(W, H, r); tick.done = false; if (!live()) return; if (frame) cancelAnimationFrame(frame); frame = 0; if (awake) tick(document.timeline.currentTime ?? performance.now()); }
const place = (y) => line.progressAt(knots, y), depth = (p) => line.pageAt(knots, p);
/* The chapter whose text fills most of the window. */
const reading = () => { let i = sections.length - 1; while (i > 0 && scrollY + H * 0.5 < tops[i]) i--; return sections[i].id; };

/* ---- drawing ---- */
let slow = 0; const ratio = () => Math.min(devicePixelRatio, slow ? 1.25 : 2, Math.sqrt(4.2e6 / (W * H)));
const mouse = { x: 0, y: 0, tx: 0, ty: 0 }, glow = { gpu: 0, cpu: 0, fans: 0, ai: 0, restore: 0 }; let near = null;
const eased = {}, turn = { a: 0.3, now: null, y: null, skip: true, on: false }, flow = { r: 0, w: 0, v: 0, until: 0 };
let frame = 0, then = 0, last = -1, awake = !document.hidden, frames = [], gap = 0;
/* gap: when only the fans turn, the next picture may wait this many milliseconds. Anything else asks for the very next frame. */
const again = (wait) => { gap = wait; if (!frame && live() && (awake || book.on)) frame = requestAnimationFrame(tick); }, ask = () => again(0);
const toward = (k, goal, dt, tau) => { const v = eased[k] ?? goal, n = goal + (v - goal) * Math.exp(-dt / tau); eased[k] = Math.abs(n - goal) < 0.0006 ? goal : n; return eased[k] !== goal; };
/* Motion that nobody started: the fans and the marks. Off while the visitor has paused it, a film plays or a window covers the page. */
const pause = $('#pause'), calmed = { paused: false, film: false }, moving = () => !calmed.paused && !calmed.film && !document.querySelector('dialog[open]');
const still = () => { turn.skip = true; };                               // the page is about to be put somewhere: that is not a movement

/* The comparison in the GPU chapter: pinned or not, how far it is open, and where the divider stands. */
const versus = { on: false, k: 0, at: 0.62 };
/* The chapter collection. open: 0 tour, 1 collection. sel: the plate asked for, at: the plate in front. go: how far plate id has come to the lens. */
const book = { on: false, flat: false, open: 0, want: 0, sel: 0, at: 0, id: -1, go: 0, reach: 0, from: 0, away: false, over: -1, glow: [0, 0, 0, 0, 0] };
/* A long jump: the next chapter arrives on its own plate, which crosses the lens once. */
let trip = null;
const EXHIBITS = line.CHAPTERS.slice(1), GO = 0.66, OPEN = 0.72, JUMP = 0.52;

const setting = (kind, p) => hold[kind] ?? (bench || kind === 'fans' ? line.stepAt(kind, p) : FEATURED[kind]);
/* A place in the tour once everything has settled there. The picture behind a plate and the first frame after it both come from here. */
function settled(p, own = false) {
  const at = (kind) => (own ? setting(kind, p) : line.stepAt(kind, p)), gpu = at('gpu'), cpu = at('cpu'), llm = at('llm'), m = line.mechanics(p, tall);
  const g = bench && row('gpu', gpu), g0 = bench && bench.gpu.rows.at(-1), l = bench && row('llm', llm), l0 = bench && bench.llm.rows.at(-1);
  if (own && hold.gpu != null) m.dial = line.dialAngle(gpu); if (own && hold.cpu != null) m.shutter = cpu === 100 ? 0 : line.SHUT;
  const c = own ? versus.k : 0; let cam = line.cameraAt(p, tall, W / H); if (c) cam = line.blend(cam, line.faceOn(tall, W / H), line.smooth(0, 1, c));
  return { cam, ...m, power: g ? g.power_w / g0.power_w : 0.4978, work: g ? g.gflops / g0.gflops : 0.7905, level: bench ? gpu : 50, chosen: bench && gpu === 100 ? 0 : 1, fan: turn.a, read: l ? l.prefill_tok_s / l0.prefill_tok_s : 0.718, write: l ? l.decode_tok_s / l0.decode_tok_s : 0.958, aiOwn: bench && llm === 100 ? 0 : 1, readAt: flow.r, writeAt: flow.w, compare: c, divider: versus.at, px: 0, py: 0 };
}
const snap = (p) => { if (!versus.on) versus.k = eased.versus = 0; const v = settled(p, true); Object.assign(eased, { power: v.power, work: v.work, own: v.chosen, read: v.read, write: v.write, ai: v.aiOwn, mine: hold.gpu == null ? 0 : 1, budget: hold.cpu == null ? 0 : 1, dial: v.dial, shut: v.shutter }); last = p; };

function tick(now) {
  frame = 0; if (!live()) return;
  if (gap && then && now - then < gap - 2) { frame = requestAnimationFrame(tick); return; }
  const real = then ? Math.max(0, now - then) / 1000 : 0, dt = Math.min(0.05, real || 0.016), waited = Math.max(0, gap - 1000 / 60), only = gap > 0; gap = 0;
  if (!world) { waiting(); return; }
  // A slow computer gets fewer pixels. The pause between two pictures of resting fans is meant and doesn't count.
  if (then && now - then < 200) { frames.push(now - then - waited); if (frames.length > 40) { frames.sort((a, b) => a - b); if (slow < 2 && frames[20] > 26) { slow++; sized = `${W}x${H}@${ratio()}`; world.resize(W, H, ratio()); tick.done = false; } frames = []; } }
  // Nobody asked for this frame but the fans: move the blades on and leave the rest as it is.
  if (only && turn.on && !book.on && !trip && scrollY === turn.y && moving()) { fan(last, turn.at, dt, real); world.turn(turn.a); then = now; tick.count++; again(rest()); return; }
  if (book.on && !book.flat) { then = now; tick.count = (tick.count ?? 0) + 1; if (pages(dt)) ask(); else then = 0; if (book.on) return; }
  const p = place(scrollY), moved = last < 0 ? 0 : Math.abs(p - last); let busy = false;
  then = now; last = p;

  // Settings: words change at measured steps only, the parts move smoothly toward them.
  const gpu = setting('gpu', p), cpu = setting('cpu', p), fans = setting('fans', p), llm = setting('llm', p);
  const m = line.mechanics(p, tall), at = reading(), goal = settled(p, true);
  for (const [k, v, tau] of [['power', goal.power, 0.09], ['work', goal.work, 0.09], ['own', goal.chosen, 0.12], ['read', goal.read, 0.12], ['write', goal.write, 0.12], ['ai', goal.aiOwn, 0.12]]) busy = toward(k, v, dt, tau) || busy;
  busy = toward('mine', hold.gpu == null ? 0 : 1, dt, 0.1) || busy; if (hold.gpu != null) busy = toward('dial', line.dialAngle(hold.gpu), dt, 0.12) || busy; else if (!eased.mine) eased.dial = m.dial;
  m.dial += ((eased.dial ?? m.dial) - m.dial) * eased.mine;
  busy = toward('budget', hold.cpu == null ? 0 : 1, dt, 0.1) || busy; if (hold.cpu != null) busy = toward('shut', hold.cpu === 100 ? 0 : line.SHUT, dt, 0.12) || busy; else if (!eased.budget) eased.shut = m.shutter;
  m.shutter += ((eased.shut ?? m.shutter) - m.shutter) * eased.budget;

  // The marks run for a short while after a change, then rest. The fans turn wherever a blade can be seen.
  if (llm !== flow.was || (at === 'local-ai') !== flow.here) { flow.until = at === 'local-ai' ? now + 3200 : 0; flow.was = llm; flow.here = at === 'local-ai'; }
  fan(p, fans, dt, real);
  const run = now < flow.until && !calmed.paused ? 0.2 : 0; flow.v += (run - flow.v) * (1 - Math.exp(-dt / 0.4)); if (!run && flow.v < 0.002) flow.v = 0;
  if (!trip) {
    flow.r += (flow.v * dt + moved * 2) * eased.read; flow.w += (flow.v * dt + moved * 2) * eased.write;
  }
  busy = busy || flow.v > 0 || run > 0 || (turn.on && turn.now.boost > 0.004);

  // The comparison belongs to the measuring wall. Leaving it, or turning limits off, closes it.
  if (versus.on && (p < WALL[0] || p > WALL[1] || gpu === 100)) compare(false);
  busy = toward('versus', versus.on ? 1 : 0, dt, 0.13) || busy; versus.k = eased.versus;

  // Pointer: a small turn of the camera that settles again.
  const k = 1 - Math.exp(-dt / 0.12), calm = p > 0.93 || versus.on || hold[KIND[at]] != null; for (const a of ['x', 'y']) { const to = calm ? 0 : mouse[`t${a}`]; mouse[a] += (to - mouse[a]) * k; if (Math.abs(mouse[a] - to) < 0.002) mouse[a] = to; else busy = true; }
  for (const id of Object.keys(glow)) { const to = near === id && p < 0.06 ? 1 : 0; glow[id] += (to - glow[id]) * (1 - Math.exp(-dt / 0.05)); if (Math.abs(glow[id] - to) < 0.01) glow[id] = to; else busy = true; }

  let cam = line.cameraAt(p, tall, W / H); if (versus.k) cam = line.blend(cam, line.faceOn(tall, W / H), line.smooth(0, 1, versus.k));
  if (trip) {
    trip.t = Math.min(1, trip.t + dt / JUMP); if (!trip.ready) { trip.ready = true; snap(p); world.behind(settled(p, true)); }
    if (trip.t < 1) { world.draw({ ...trip.view, cards: { go: trip.t, id: trip.id, slide: trip.side } }); busy = true; } else { trip = null; root.classList.remove('jumping'); world.forget(); tick.done = false; }
  }
  // At the end the picture itself shrinks, so the last stretch needs no drawing.
  if (!trip && p < 0.994 && !(p >= 0.971 && tick.done)) world.draw({ cam, ...m, grain: slow > 1 ? 0 : m.grain, power: eased.power, work: eased.work, level: gpu, chosen: eased.own, fan: turn.a, read: eased.read, write: eased.write, aiOwn: eased.ai, readAt: flow.r, writeAt: flow.w, compare: versus.k, divider: versus.at, hover: glow, px: tall ? 0 : mouse.x, py: tall ? 0 : mouse.y });
  tick.done = p >= 0.971; tick.count = (tick.count ?? 0) + 1;
  words(p, at, { gpu, cpu, fans, llm }); labels(p, cam); landing(trip ? 0 : p);
  if (busy) ask(); else if (turn.on) again(rest()); else then = 0;
}

/* The fans between two pictures. They turn from the first one on, at the speed of the setting, and faster while the page moves. */
/* A slow blade looks the same at half the pictures. */
const rest = () => (turn.now.v > 1.5 ? 1000 / 60 : 1000 / 30);
function fan(p, setting, dt, real) {
  turn.at = setting; const y = scrollY, pace = turn.skip || turn.y == null || glide ? 0 : line.paceOf(y - turn.y, H, real, view.byHand()); turn.y = y; turn.skip = false;
  turn.on = moving() && !trip && line.bladesSeen(p); if (calmed.paused) { turn.now = { base: 0, pace: 0, boost: 0, v: 0, turn: 0 }; return; }
  turn.now = line.spin(turn.now, dt, setting, pace); if (turn.on) turn.a = (turn.a + turn.now.turn) % (200 * Math.PI);
}

/* Before the model is here, or without it: the page answers all the same. Words, chapter bar and settings follow, and the picture of the place in view stands in for the scene. */
function waiting() {
  const p = place(scrollY), at = reading(), s = Object.fromEntries(Object.keys(hold).map((k) => [k, setting(k, p)])); last = p; then = 0; tick.count = (tick.count ?? 0) + 1;
  words(p, at, s); landing(p); picture(p, s);
}
let pictured = 'top';
function picture(p, s) {
  const id = line.chapterAt(p).id, name = id === 'gpu' || id === 'cpu' ? `${id}-${s[id]}` : id === 'local-ai' && s.llm === 100 ? 'local-ai-100' : id; if (name === pictured) return; pictured = name;
  const poster = $('.poster picture', stage), img = $('img', poster); img.dataset.alt ??= img.alt; poster.parentNode.classList.toggle('late', id !== 'top'); swap(poster, name); img.alt = id === 'top' ? img.dataset.alt : $('.still img', document.getElementById(id))?.alt ?? '';
}

/* One frame of the collection. Everything runs both ways: a new choice, Escape or Back turns an unfinished move round from where it is. */
function pages(dt) {
  let busy = false; const step = (k, goal, time) => { if (book[k] === goal) return; book[k] = book[k] < goal ? Math.min(goal, book[k] + dt / time) : Math.max(goal, book[k] - dt / time); if (book[k] !== goal) busy = true; };
  step('open', book.want, OPEN); step('go', book.reach, GO);
  // The fans run down while the collection opens. A plate on its way to the lens shows one picture, so from then on they hold their angle.
  if (turn.now?.v > 0 && !book.reach) { const n = turn.now, f = Math.exp(-dt / 0.3); turn.now = { base: n.base * f, pace: 0, boost: n.boost * f, v: n.v * f < 0.03 ? 0 : n.v * f, turn: 0 }; turn.a += turn.now.v * dt; if (turn.now.v) busy = true; }
  const d = book.sel - book.at; book.at = Math.abs(d) < 0.002 ? book.sel : book.at + d * (1 - Math.exp(-dt / 0.13)); if (book.at !== book.sel) busy = true;
  for (let i = 0; i < 5; i++) { const to = book.over === i ? 1 : 0; book.glow[i] += (to - book.glow[i]) * (1 - Math.exp(-dt / 0.05)); if (Math.abs(book.glow[i] - to) < 0.01) book.glow[i] = to; else busy = true; }
  for (const a of ['x', 'y']) { const to = book.reach || !book.want ? 0 : mouse[`t${a}`]; mouse[a] += (to - mouse[a]) * (1 - Math.exp(-dt / 0.12)); if (Math.abs(mouse[a] - to) < 0.002) mouse[a] = to; else busy = true; }
  if (book.reach === 1 && book.go >= 1) { arrive(); return false; }
  if (!book.want && book.open <= 0) { shut(); return false; }
  if (book.go <= 0 && !book.reach && book.id >= 0) { book.id = -1; world.forget(); }
  const e = line.smooth(0, 1, book.open), v = settled(book.away ? 0 : book.from * (1 - e));
  world.draw({ ...v, power: 0.4978, work: 0.7905, level: 50, chosen: 1, cam: line.blend(v.cam, line.COLLECTION[tall ? 'tall' : 'wide'], e), px: tall ? 0 : mouse.x, py: tall ? 0 : mouse.y, cards: { open: book.open, at: book.at, id: book.id, go: book.go, over: book.glow } });
  return busy || !!d;
}

let chapter = '';
function words(p, at, now) {
  for (const [kind, v] of Object.entries(now)) tell(kind, v);
  for (const [id, kind] of Object.entries(KIND)) if (hold[kind] != null && id !== at) { hold[kind] = null; resume(kind); }
  const here = line.CHAPTERS.findIndex((c) => c.id === at), c = line.CHAPTERS[here];
  // The bar steps out of the way while the lid becomes the icon.
  pause.classList.toggle('off', p >= 0.968);
  rail.classList.toggle('on', at !== 'top' && (p < 0.968 || p >= 0.994)); rail.classList.toggle('day', p > 0.975);
  $('.gone', rail).setAttribute('d', `M0 9H${(p * 100).toFixed(1)}`); $('#hud').classList.toggle('day', p > 0.965); root.classList.toggle('deep', book.on ? false : tall ? scrollY > 24 : p > 0.968);
  if (chapter === at) return; chapter = at;
  $('#here-n').textContent = c.n || '00'; $('#here-t').textContent = c.title;
  const [back, next] = $$('.round', rail), a = line.CHAPTERS[here - 1], b = line.CHAPTERS[here + 1];
  back.href = `#${a?.id ?? 'top'}`; back.setAttribute('aria-label', `Previous: ${a?.title ?? 'All controls'}`);
  next.href = `#${b?.id ?? 'demo'}`; next.setAttribute('aria-label', `Next: ${b?.title ?? 'Results'}`);
}

/* Words that belong to a place on the instrument. */
const choices = $('.pick'), WALL = [0.128, 0.347];
const TAGS = [['.tag-power', [-4.1, 3.86, 1.965], ...WALL, -15], ['.tag-work', [-4.1, 3.86, 1.185], ...WALL, 5], ['.tag-read', [-0.83, -3.2, 2.12], 0.75, 0.84], ['.tag-write', [-0.83, -3.2, 0.9], 0.75, 0.84]].map(([s, at, a, b, tight = 0]) => ({ n: $(s), at, a, b, tight }));
const SPOTS = $$('[data-spot]').map((n) => ({ n, id: { 'local-ai': 'ai', 'hand-back': 'restore' }[n.dataset.spot] ?? n.dataset.spot }));
function labels(p, cam) {
  for (const t of TAGS) { const on = p > t.a && p < t.b && !trip; t.n.hidden = !on; if (on) { const q = world.project(t.at, cam); t.n.style.transform = `translate(${Math.max(12, q.x).toFixed(1)}px, ${(q.y - 11 + (tall ? t.tight : 0)).toFixed(1)}px)`; } }
  ruler(p, cam); const on = p < 0.035 && !tall && !trip; choices.classList.toggle('past', !on && !tall);
  for (const s of SPOTS) { s.n.classList.toggle('on', on); if (on) { const q = world.project(world.anchors[s.id], cam); s.n.style.transform = `translate(${q.x.toFixed(1)}px, ${(q.y + scrollY).toFixed(1)}px)`; } else if (!tall && s.n.style.transform === '') s.n.style.transform = 'none'; }
}

/* ---- compare with limits off ---- */
function compare(on) {
  if (versus.on === on) return; versus.on = on;
  if (on) { hold.gpu ??= setting('gpu', place(scrollY)); resume('gpu'); }
  scales.classList.toggle('on', on); pin.setAttribute('aria-expanded', String(on)); $('span', pin).textContent = on ? 'Close comparison' : 'Compare with limits off';
  $('.dividing', scales).hidden = !on; ask();
}
/* Lays the range, its two names and the button exactly over the wall. The range is a native one, so arrow keys, touch and screen readers work as usual. */
function ruler(p, cam) {
  const on = p > WALL[0] && p < WALL[1] && !trip, off = setting('gpu', p) === 100; scales.classList.toggle('there', on); pin.disabled = off; if (!on) return;
  const g = world.gauge, a = world.project([g.x0, g.y - 0.1, g.power + 0.1], cam), b = world.project([g.x0 + g.len, g.y - 0.1, g.work - 0.1], cam), box = panel.getBoundingClientRect(), x = a.x - box.left, w = b.x - a.x;
  scales.style.transform = `translate(${x.toFixed(1)}px, ${(a.y - Math.min(0, box.top)).toFixed(1)}px)`; scales.style.width = `${w.toFixed(1)}px`; scales.style.setProperty('--tall', `${(b.y - a.y).toFixed(1)}px`); scales.style.setProperty('--at', `${(versus.at * w).toFixed(1)}px`);
}
function slide() { versus.at = Number(divider.value) / 100; valued(); ask(); }
function valued() { divider.setAttribute('aria-valuetext', `${divider.value} of 100. Left of the divider: ${sides[0].textContent}. Right of it: limits off.`); }
function table(on) { $('.columns', scales).hidden = !on; pin.setAttribute('aria-expanded', String(on)); $('span', pin).textContent = on ? 'Close comparison' : 'Compare with limits off'; }
pin.addEventListener('click', () => { if (live() && world) compare(!versus.on); else table($('.columns', scales).hidden); });
divider.addEventListener('input', slide);
boxes.gpu.addEventListener('keydown', (e) => { if (e.key === 'Escape' && versus.on) { e.stopPropagation(); compare(false); pin.focus({ preventScroll: true }); } });

/* The closed lid shrinks into the real icon of the menu bar. */
const bar = $('.menubar'), popover = $('#popover'), gauge = $('#gauge');
function landing(p) {
  const open = line.smooth(0.971, 0.982, p), go = line.smooth(0.98, 0.994, p), landed = p >= 0.994;
  bar.classList.toggle('landed', landed); popover.classList.toggle('open', p >= 0.995);
  canvas.style.visibility = landed && !trip ? 'hidden' : '';
  stage.style.background = p >= 0.971 ? 'none' : ''; $('.poster', stage).style.visibility = p >= 0.971 ? 'hidden' : '';
  stage.style.pointerEvents = 'none';
  if (landed) tick.done = false;                                        // the hidden picture may be gone: draw it anew on the way back
  if (p < 0.971 || landed || !world) { canvas.style.transform = canvas.style.clipPath = ''; return; }
  const cam = line.cameraAt(1, tall), c = world.project([0, 0, 3.42], cam), e = world.project([8, 0, 3.42], cam), r = Math.abs(e.x - c.x);
  const box = gauge.getBoundingClientRect(), s = stage.getBoundingClientRect(), x = box.left + box.width / 2 - s.left, y = box.top + box.height / 2 - s.top;
  const far = Math.hypot(W, H), size = Math.exp(Math.log(11 / r) * go);
  canvas.style.transformOrigin = `${c.x}px ${c.y}px`;
  canvas.style.transform = `translate(${(x - c.x) * go}px, ${(y - c.y) * go}px) scale(${size})`;
  canvas.style.clipPath = `circle(${(far * (1 - open) + r * 1.002 * open).toFixed(1)}px at ${c.x}px ${c.y}px)`;
}

/* ---- moving on purpose: links, arrows, chapter list ---- */
let glide = 0;
/* Back and Forward return to the exact place in the tour, also after the window changed size. */
const remember = () => { if (live() && scrollY < tops.at(-1)) history.replaceState({ ...history.state, tour: place(scrollY), live: true }, ''); };
let own = false;   // the page's own step back, taken when the list closes; it must never move a visitor who has already gone on
const forget = () => { if (history.state?.chapters) { own = true; history.back(); } };
addEventListener('popstate', (e) => {
  if (own) { own = false; if (live()) return; }
  if (book.on) { if (!e.state?.chapters) leave(false); else if (index.classList.contains('going') && !book.to) { book.want = 1; book.reach = 0; index.classList.remove('going'); ask(); } return; }
  if (e.state?.chapters) { openIndex(null, false); return; }
  const p = e.state?.tour; if (p != null && !live() && e.state.live) { requestAnimationFrame(() => restore({ p })); return; }   // left in the tour, met again in the simple view
  if (p == null || !live()) return; stopGlide(); still(); const from = last < 0 ? p : last;
  requestAnimationFrame(() => { jump(from, p); scrollTo({ top: depth(p), behavior: 'instant' }); ask(); });
});
const stopGlide = () => { cancelAnimationFrame(glide); glide = 0; if (trip) trip.t = 1; };
/* Far away: the page is already there, and the lens sees the next chapter's plate cross once. Any input ends it early. */
function jump(from, to) {
  still(); if (!world || Math.abs(to - from) <= 0.24 || from >= 0.971) return; const i = line.CHAPTERS.indexOf(line.chapterAt(to));
  trip = { from, view: settled(from, true), id: Math.max(0, i - 1), side: to > from ? 1 : -1, t: 0, ready: false }; root.classList.add('jumping');
}
for (const e of ['wheel', 'touchstart', 'pointerdown']) addEventListener(e, stopGlide, { passive: true });
addEventListener('keydown', stopGlide);
function visit(id, { focus = true, push = true } = {}) {
  const c = line.CHAPTERS.find((x) => x.id === id), node = document.getElementById(id), title = $('h1, h2', node);
  if (push && location.hash !== `#${id}`) { remember(); history.pushState({ tour: c.stop }, '', `${location.pathname}${location.search}#${id}`); }
  if (!live()) { node.scrollIntoView({ behavior: view.reduced() ? 'auto' : 'smooth' }); if (focus) title.focus({ preventScroll: true }); return; }
  const y = Math.round(depth(c.stop)), from = scrollY, away = Math.abs(c.stop - place(from));
  stopGlide();
  const land = () => { if (focus) title.focus({ preventScroll: true }); };
  if (away > 0.24) { jump(place(from), c.stop); scrollTo({ top: y, behavior: 'instant' }); land(); ask(); return; }
  const start = performance.now(), time = 520 + 280 * Math.min(1, away / 0.24);
  const step = (now) => { const t = clamp((now - start) / time), e = t < 0.5 ? 4 * t ** 3 : 1 - (-2 * t + 2) ** 3 / 2; scrollTo({ top: from + (y - from) * e, behavior: 'instant' }); if (t < 1) glide = requestAnimationFrame(step); else { glide = 0; land(); } };
  glide = requestAnimationFrame(step);
}
document.addEventListener('click', (e) => {
  const a = e.target.closest?.('a[href^="#"]'); if (!a || e.defaultPrevented || e.metaKey || e.ctrlKey || e.shiftKey || a.hasAttribute('data-index')) return;
  const id = a.hash.slice(1); if (!line.CHAPTERS.some((c) => c.id === id)) return;
  e.preventDefault(); if (book.on) enter(id); else visit(id);
});

/* ---- example settings ---- */
function resume(kind) { const b = boxes[kind]; $('[data-resume]', b).hidden = hold[kind] == null; }
for (const box of $$('[data-try]')) {
  const kind = box.dataset.try, first = kind === 'fans' ? 'auto' : 100;
  const pick = (v) => { hold[kind] = v; resume(kind); tell(kind, v); if (live()) ask(); };   // the words answer at once, the picture follows
  box.hidden = kind !== 'fans';
  box.addEventListener('click', (e) => {
    const b = e.target.closest('button'); if (!b) return;
    if (b.dataset.set) pick(b.dataset.set === 'auto' ? 'auto' : Number(b.dataset.set));
    else if ('reset' in b.dataset) pick(first);
    else { hold[kind] = null; resume(kind); $('[data-set]', box).focus({ preventScroll: true }); if (live()) ask(); else tell(kind, FEATURED[kind]); }
  });
}

/* ---- pointer ---- */
if (matchMedia('(hover: hover) and (pointer: fine)').matches) {
  tour.addEventListener('pointermove', (e) => { mouse.tx = clamp((e.clientX / W) * 2 - 1, -1, 1); mouse.ty = clamp((e.clientY / H) * 2 - 1, -1, 1); if (scrollY < tops.at(-1)) ask(); }, { passive: true });
  tour.addEventListener('pointerleave', () => { mouse.tx = mouse.ty = 0; ask(); });
}
for (const s of SPOTS) { for (const e of ['pointerenter', 'focus']) s.n.addEventListener(e, () => { near = s.id; ask(); }); for (const e of ['pointerleave', 'blur']) s.n.addEventListener(e, () => { near = null; ask(); }); }

/* ---- chapters: one list, shown as a collection of plates on the instrument, or as pictures in the simple view ---- */
const index = $('#index'), openers = $$('[data-index]'), peek = $('#peek'), items = $$('[data-plate]', index), front = $('#plate-front');
const plates = items.map((a) => `./assets/shots/plate-${a.dataset.plate}.webp`);
/* Where the keyboard goes when the list closes: the button that opened it, or its nearest visible relative. */
const back = () => [opener.closest('.menu') ? $('.menu summary') : opener, $('.menu summary'), ...openers.filter((o) => !o.closest('.menu'))].find((o) => o.offsetParent);
let opener = openers[0], fetched = false; const fetchPlates = () => { if (!fetched && world) { fetched = true; world.pictures(plates).then(ask).catch(() => { fetched = false; }); } };
for (const o of openers) {
  o.setAttribute('role', 'button'); o.setAttribute('aria-haspopup', 'dialog');
  for (const e of ['pointerenter', 'focus']) o.addEventListener(e, fetchPlates);
  o.addEventListener('click', openIndex); o.addEventListener('keydown', (e) => { if (e.key === ' ') openIndex(e); });
}
const known = () => EXHIBITS.findIndex((c) => c.id === chapter);
function choose(i, focus = false) {
  i = (i + 5) % 5; const a = items[i], c = EXHIBITS[i]; book.sel = i;
  if (book.reach && book.id !== i) book.reach = 0;
  items.forEach((x, n) => x.classList.toggle('sel', n === i));
  $('.front-n', front).replaceChildren(el('b', {}, c.n), ` ${c.title}`); $('.front-h', front).textContent = a.dataset.title; $('.front-s', front).textContent = a.dataset.line;
  const go = $('.front-go', front); go.href = `#${c.id}`; $('span', go).textContent = `Open ${c.title}`;
  if (book.flat) peek.src = plates[i];
  if (focus) a.focus({ preventScroll: true }); ask();
}
function openIndex(e, push = true) {
  e?.preventDefault(); if (book.on) return; stopGlide(); trip = null; root.classList.remove('jumping');
  for (const v of $$('video')) v.pause();
  if (push) { remember(); history.pushState({ ...history.state, chapters: true }, ''); }
  opener = e?.currentTarget ?? openers.find((o) => o.offsetParent) ?? openers[0]; back()?.focus({ preventScroll: true });
  const spatial = live() && !!world, p = place(scrollY), here = known(), inside = spatial && here >= 0 && p < 0.955;
  Object.assign(book, { on: true, flat: !spatial, from: p, away: p >= 0.1, id: inside ? here : -1, go: inside ? 1 : 0, reach: 0, open: inside ? 1 : 0, want: 1, over: -1, at: Math.max(0, here), y: scrollY, size: `${innerWidth}x${innerHeight}` });
  items.forEach((a, i) => (i === here ? a.setAttribute('aria-current', 'location') : a.removeAttribute('aria-current')));
  index.classList.toggle('flat', !spatial); index.classList.remove('going'); root.classList.add('reading');
  if (spatial) { fetchPlates(); canvas.style.cssText = ''; if (inside) world.behind(settled(p, true)); index.prepend(canvas); tick.done = false; }
  compare(false); versus.k = eased.versus = 0;
  index.showModal(); choose(Math.max(0, here), true); then = 0; ask();
}
/* Back to where the visitor was. From inside a chapter its plate returns to the lens first. */
function leave(pop = true) {
  if (!book.on) return; if (pop) forget();
  if (book.flat) { shut(); return; }
  index.classList.add('going');
  if (book.away && line.chapterAt(book.from).id !== 'top' && book.from < 0.955) { const i = EXHIBITS.findIndex((c) => c.id === line.chapterAt(book.from).id); world.behind(settled(book.from, true)); book.id = book.sel = i; book.reach = 1; book.to = null; }
  else { book.want = book.reach = 0; book.to = null; if (book.away) { shut(); return; } }
  ask();
}
function enter(id) {
  const i = EXHIBITS.findIndex((c) => c.id === id);
  history.replaceState({ tour: line.CHAPTERS.find((c) => c.id === id)?.stop ?? 0 }, '', `${location.pathname}${location.search}#${id}`);
  if (book.flat || i < 0) { shut(true); visit(id, { push: false }); return; }
  if (book.id >= 0 && book.id !== i) book.go = 0;
  choose(i); book.to = EXHIBITS[i]; for (const k of Object.keys(hold)) { hold[k] = null; resume(k); }
  book.id = i; world.behind(settled(book.to.stop)); book.reach = 1; index.classList.add('going'); ask();
}
/* The plate fills the lens and shows the chapter. In this same frame the page takes over with the same picture. */
function arrive() {
  const to = book.to; if (to) scrollTo({ top: depth(to.stop), behavior: 'instant' }); shut(!!to); snap(place(scrollY));
  if (to) { const n = document.getElementById(to.id); $('h1, h2', n).focus({ preventScroll: true }); n.classList.add('fresh'); setTimeout(() => n.classList.remove('fresh'), 320); }
}
function shut(moved = false) {
  still();
  const { y, from, size } = book; Object.assign(book, { on: false, open: 0, go: 0, reach: 0, id: -1, to: null });
  if (!book.flat && canvas.parentNode === index) { $('.poster', stage).after(canvas); if (world) world.forget(); }
  root.classList.remove('reading'); if (index.open) index.close(); index.classList.remove('going');
  // The window may have changed size meanwhile. Then the chapter counts, not the old number of pixels.
  if (!moved) { const same = size === `${innerWidth}x${innerHeight}`; if (same || (live() && !book.flat && from > 0.02 && from < 0.9995)) scrollTo({ top: same ? y : depth(from), behavior: 'instant' }); if (!book.flat) last = from; back()?.focus({ preventScroll: true }); }
  tick.done = false; then = 0; chapter = moved ? '' : chapter; ask();
}
/* Escape turns an entry round, then closes the list. Once more while it closes: at once. */
function undo() {
  if (book.reach && book.to) { book.reach = 0; book.to = null; index.classList.remove('going'); history.replaceState({ tour: book.from, chapters: true }, '', location.pathname + location.search); ask(); }
  else if (index.classList.contains('going')) shut(); else leave();
}
index.addEventListener('cancel', (e) => { e.preventDefault(); undo(); });
index.addEventListener('close', () => { if (book.on && !index.open) { shut(); forget(); } });   // the browser may close a dialog without asking
$('.close-index').addEventListener('click', () => leave());
for (const [i, a] of items.entries()) { a.addEventListener('focus', () => { if (book.sel !== i) choose(i); }); a.addEventListener('pointerenter', (e) => { if (e.pointerType === 'mouse' && !book.reach) choose(i); }); }
for (const b of $$('[data-turn]', index)) b.addEventListener('click', () => choose(book.sel + Number(b.dataset.turn)));
index.addEventListener('keydown', (e) => {
  if (e.key === 'Escape') { e.preventDefault(); undo(); return; }
  const d = { ArrowRight: 1, ArrowDown: 1, ArrowLeft: -1, ArrowUp: -1 }[e.key]; if (d) { e.preventDefault(); choose(book.sel + d, items.includes(document.activeElement)); }
  else if (e.key === 'Home' || e.key === 'End') { e.preventDefault(); choose(e.key === 'Home' ? 0 : 4, true); }
});
for (const a of $$('.index-more a', index)) a.addEventListener('click', (e) => { const id = a.hash.slice(1); if (id === 'top') return; e.preventDefault(); e.stopPropagation(); history.replaceState(null, '', `${location.pathname}${location.search}#${id}`); shut(true); const node = document.getElementById(id), title = $('h2', node) ?? node; node.scrollIntoView({ behavior: 'instant' }); if (!title.hasAttribute('tabindex')) title.tabIndex = -1; title.focus({ preventScroll: true }); });
/* Plates: point, click, tap or swipe. Everything here also works from the list. */
let down = null;
canvas.addEventListener('pointermove', (e) => { if (!book.on || e.pointerType !== 'mouse') return; mouse.tx = clamp((e.clientX / W) * 2 - 1, -1, 1); mouse.ty = clamp((e.clientY / H) * 2 - 1, -1, 1); const i = book.open === 1 && !book.reach ? world.hit(e.clientX, e.clientY) : -1; if (i !== book.over) { book.over = i; canvas.style.cursor = i < 0 ? '' : 'pointer'; } ask(); });
canvas.addEventListener('pointerleave', () => { if (book.on) { book.over = -1; mouse.tx = mouse.ty = 0; ask(); } });
canvas.addEventListener('pointerdown', (e) => { down = book.on ? [e.clientX, e.clientY] : null; });
canvas.addEventListener('pointerup', (e) => {
  if (!down || !book.on) return; const dx = e.clientX - down[0], dy = e.clientY - down[1]; down = null;
  if (Math.abs(dx) > 40 && Math.abs(dx) > Math.abs(dy)) { choose(book.sel - Math.sign(dx)); return; }
  if (Math.hypot(dx, dy) < 10 && !book.reach) { const i = world.hit(e.clientX, e.clientY); if (i >= 0) enter(EXHIBITS[i].id); }
});

/* ---- simple view switch ---- */
const motion = $('#motion'), note = $('#motion-note');
function describe() {
  const simple = !live(); motion.hidden = false; motion.setAttribute('aria-pressed', String(simple));
  motion.textContent = simple ? 'Use the 3D tour' : 'Use simple view';
  const why = !simple ? '' : view.reduced() ? 'Your system asks for reduced motion, so the page stays still.' : !view.can3d() || root.classList.contains('no3d') ? 'This browser can’t draw the 3D tour. Everything is here as pictures and text.' : '';
  motion.hidden = !!why; note.textContent = why;
}
motion.addEventListener('click', () => { view.set(live() ? 'simple' : null); if (!live() && view.saved() !== 'simple') note.textContent = 'This window is too small for the 3D tour.'; });

/* ---- start, stop, failure ---- */
async function load() {
  loading ??= (async () => {
    try {
      const { createWorld } = await import('./scene.js');
      const w = await createWorld(canvas, { base: './assets/scene/', menu: { src: './assets/img/panel-overclock.webp', ...line.SHEET }, lost });
      if (!live()) { loading = null; w.dispose(); return; }
      measure(); await w.warm(settled(place(scrollY), true)).catch(() => { /* prepared with the first picture */ });
      if (!live()) { loading = null; w.dispose(); return; }
      world = w; sized = ''; $('.popover img').decode().catch(() => { /* drawn when needed */ }); show();
    } catch (e) { console.info(`3D tour unavailable: ${e.message}`); view.fail(); }
  })();
}
/* The first picture is drawn for the place the visitor is at now, whatever happened while the model was on its way. The scene takes the poster's place only once that picture is really there. */
function show(tries = 0) {
  if (!world || !live()) return; if (book.on && !book.flat) { setTimeout(show, 100); return; }
  measure(); const p = place(scrollY); if (last < 0 || Math.abs(p - last) > 0.0005) snap(p);
  world.draw({ ...settled(p, true), cam: line.cameraAt(p, tall, W / H) });
  if (!world.real()) { if (tries < 8) setTimeout(show, 120, tries + 1); else { console.info('3D tour unavailable: nothing was drawn'); view.fail(); } return; }
  tick.done = false; canvas.classList.remove('lost'); canvas.classList.add('ready'); root.dataset.scene = 'ready'; ask();
}
/* A lost graphics context: show the matching picture at once and keep the reading position. Browsers often give the context back after a moment; then the scene is built again. */
let losses = 0;
canvas.addEventListener('webglcontextrestored', () => { if (live() && !world && losses < 3) { loading = null; load(); } });
function lost() {
  if (!world) return; losses++; world.release(); if (book.on) { shut(); forget(); } trip = null; root.classList.remove('jumping'); if (frame) cancelAnimationFrame(frame); frame = 0; gap = 0; world = null; canvas.classList.add('lost'); canvas.classList.remove('ready'); root.dataset.scene = 'lost'; canvas.style.cssText = '';
  tick(document.timeline.currentTime ?? performance.now()); setTimeout(() => { if (!world && live()) view.fail(); }, 2500);
}
/* Where a visitor is, kept through a change of view: a place in the tour, or the section in view. Taken before the change; the last drawn place counts, because a new window size has already moved the page. */
function bookmark() {
  if (live()) { const p = book.on && !book.flat ? book.from : last < 0 ? place(scrollY) : last; if (p < 0.9995) return p > 0.02 ? { p } : null; }
  else { if (scrollY < 40) return null; const mid = innerHeight * 0.5; if (tour.getBoundingClientRect().bottom > mid) return { p: sections.findLast((s) => s.node.getBoundingClientRect().top < mid)?.stop ?? 0 }; }
  const node = $$('main > section, main > .paper > section').find((s) => s !== tour && s.getBoundingClientRect().bottom > 80); return node ? { node, top: node.getBoundingClientRect().top } : null;
}
function restore(b) {
  if (!b) return; still();
  if (b.node) { scrollBy({ top: b.node.getBoundingClientRect().top - b.top, behavior: 'instant' }); last = live() ? 1 : -1; return; }
  const c = sections.findLast((s) => b.p >= s.from) ?? sections[0]; scrollTo({ top: live() ? depth(b.p) : c.node.getBoundingClientRect().top + scrollY - 62, behavior: 'instant' }); last = live() ? b.p : -1;
}
const settle = () => { for (const k of Object.keys(shown)) delete shown[k]; if (live()) { if (!world) load(); ask(); } else { for (const kind of Object.keys(hold)) tell(kind, hold[kind] ?? FEATURED[kind]); rail.classList.remove('on'); for (const s of SPOTS) s.n.style.transform = ''; } describe(); };
let kept = null, held = null;
addEventListener('viewleave', () => { kept = bookmark(); held = document.activeElement; });
addEventListener('viewchange', () => {
  const listed = book.on && !book.flat; if (listed) { shut(); held = document.activeElement; } compare(false); table(false); versus.k = eased.versus = 0; scales.removeAttribute('style'); pin.disabled = false; trip = null; root.classList.remove('jumping'); stopGlide();
  measure(); settle(); restore(kept); if (listed) forget();
  if (held && held !== document.body && !held.offsetParent && !book.on) back()?.focus({ preventScroll: true });
});

const header = () => { if (!live() || scrollY > tops.at(-1)) root.classList.toggle('deep', scrollY > (live() ? 0 : 40)); };
addEventListener('scroll', () => { header(); if (scrollY < tops.at(-1) + innerHeight) ask(); else if (live()) last = 1; }, { passive: true });
new ResizeObserver(() => { const p = last < 0 ? null : last; measure(false); if (live()) { if (p != null && p > 0.02 && p < 0.999 && Math.abs(place(scrollY) - p) > 0.01 && !glide && !trip) scrollTo({ top: depth(p), behavior: 'instant' }); still(); if (world) fit(); tick.done = false; ask(); } }).observe(stage);
/* Coming back from another tab, from the browser's own store of pages, or from a film: draw the present place, and go on from the angle where the fans stood. */
const wake = () => { awake = !document.hidden; then = 0; gap = 0; frames = []; still(); tick.done = false; if (awake) ask(); };
document.addEventListener('visibilitychange', wake); addEventListener('pageshow', (e) => { if (e.persisted) { measure(); wake(); } }); addEventListener('resize', () => { if (live() && stage.clientWidth === W && stage.clientHeight === H) measure(); });   // the same size on a screen with other pixels
for (const v of $$('video')) { v.addEventListener('play', () => { calmed.film = true; }); for (const e of ['pause', 'ended']) v.addEventListener(e, () => { calmed.film = $$('video').some((o) => !o.paused && !o.ended); ask(); }); }
document.addEventListener('close', ask, true);                           // a closed window uncovers the page
document.fonts?.ready.then(measure);

/* ---- pause ---- */
function paused(on, keep = true) {
  calmed.paused = on; const name = on ? 'Play motion' : 'Pause motion'; pause.setAttribute('aria-label', name); pause.title = name; $('use', pause).setAttribute('href', on ? '#i-play' : '#i-pause');
  if (keep) try { if (on) localStorage.setItem('pl:motion', 'paused'); else localStorage.removeItem('pl:motion'); } catch { /* not remembered */ }
  ask();
}
pause.addEventListener('click', () => paused(!calmed.paused));
try { if (localStorage.getItem('pl:motion') === 'paused') paused(true, false); } catch { /* storage is blocked */ }

measure(); describe();
results().then((found) => {
  if (found) { bench = found.sets; for (const b of $$('[data-try]')) b.hidden = false; } else root.classList.add('nobench');   // printed results stay
  settle();
});
if (!bench) settle();
/* A shared address such as #fans opens at the chapter's own stop. The browser first goes to the section's edge, so this waits for that. */
const start = line.CHAPTERS.find((c) => c.id === location.hash.slice(1));
if (start && start.id !== 'top') { const arrive = () => { if (!live() || !view.untouched() || Math.abs(place(scrollY) - start.from) > 0.03) return; still(); scrollTo({ top: depth(start.stop), behavior: 'instant' }); }; arrive(); addEventListener('load', () => requestAnimationFrame(arrive)); }
header();
window.perflimiterTour = {
  /* For the tests: the end of a plate's move and the first frame of its chapter, drawn one after the other. */
  handoff(id, grab) { const c = line.CHAPTERS.find((x) => x.id === id), i = EXHIBITS.indexOf(c), v = settled(c.stop); world.behind(v); world.draw({ ...settled(0), cam: line.COLLECTION[tall ? 'tall' : 'wide'], cards: { open: 1, at: i, id: i, go: 1 } }); const a = grab(); world.draw(v); return [a, grab()]; },
  book: () => ({ ...book, plate: world?.plate(book.sel) }), versus: () => ({ ...versus }), place: () => place(scrollY), depth, setting: (k) => shown[k], drawn: () => tick.count ?? 0, fan: () => turn.a, turning: () => ({ on: turn.on, v: turn.on ? turn.now.v : 0, boost: turn.now?.boost ?? 0 }), picture: () => pictured };
