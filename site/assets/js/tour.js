/* The tour. The page's own scroll position decides everything; this file only reads it.
   timeline.js  progress -> camera, chapter, setting (pure functions)
   scene.js     draws one frame when asked
   this file    reads scroll, pointer and buttons, updates the words, and asks for a frame only when something changed */
import { $, $$, el, getJSON, num } from './lib.js';
import { readBench } from './demo.js';
import * as line from './timeline.js';

const root = document.documentElement, tour = $('#tour'), stage = $('#stage'), canvas = $('#scene'), rail = $('#rail'), view = window.perflimiterView;
const live = () => root.classList.contains('live');
const clamp = (x, a = 0, b = 1) => Math.min(b, Math.max(a, x));
const sections = line.CHAPTERS.map((c) => ({ ...c, node: document.getElementById(c.id) }));
const FEATURED = { gpu: 50, cpu: 50, fans: 'auto', llm: 30 }, KIND = { gpu: 'gpu', cpu: 'cpu', fans: 'fans', 'local-ai': 'llm' };
const boxes = Object.fromEntries(Object.entries(KIND).map(([id, kind]) => [kind, document.getElementById(id)]));
const hold = { gpu: null, cpu: null, fans: null, llm: null };          // a visitor's own choice, kept while its chapter is in view
let bench = null, world = null, loading = null, tall = false, W = 1, H = 1, tops = [], knots = [[0, 0], [1, 1]];

/* ---- words ---- */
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
  const r = row(kind, value), b = bench[kind].rows.at(-1), [title, body] = SAY[kind](r, b);
  say.textContent = title;
  if (body) $('[data-body]', box).textContent = body;
  $$('[data-v]', box).forEach((n) => { n.textContent = num(r[n.dataset.v], DIGITS[n.dataset.v]); });
  $$('[data-was]', box).forEach((n) => { const k = n.dataset.was, u = k === 'busy_pct' ? '%' : k.endsWith('_w') ? ' W' : ''; n.textContent = r === b ? 'Limits off' : `Off: ${num(b[k], DIGITS[k])}${u}`; });
  $$('[data-bar]', box).forEach((n) => n.setAttribute('stroke-dasharray', `${(100 * r[n.dataset.bar]) / b[n.dataset.bar]} 100`));
  const pictures = { gpu: `gpu-${value}`, cpu: `cpu-${value}` }[kind], figure = $('[data-still]', box);
  if (pictures && !live()) swap($('picture', figure), pictures);
}
function swap(picture, name) {
  for (const s of $$('source', picture)) s.srcset = s.srcset.replace(/shots\/[a-z]+(?:-[a-z]+)?(?:-(?:100|80|50|30))?(?=(-tall|-1400)?\.(?:avif|webp))/g, `shots/${name}`);
  $('img', picture).src = `./assets/shots/${name}.webp`;
}

/* ---- where we are ---- */
function measure() {
  const y = tour.getBoundingClientRect().top + scrollY;
  tops = sections.map((s) => s.node.getBoundingClientRect().top + scrollY);
  tops.push(y + tour.offsetHeight - innerHeight);
  const h = stage.clientHeight, leg = $('.leg').offsetHeight;
  knots = sections.flatMap((s, i) => (i === 0 ? [[tops[0], 0]] : i === sections.length - 1 ? [[tops[i], s.from], [tops[i] + leg - h, s.hold], [tops[i] + leg, 0.957], [tops[i + 1], 1]] : [[tops[i], s.from], [tops[i + 1] - h, s.hold]]));
  W = stage.clientWidth; H = stage.clientHeight; tall = W / H < 0.9 || W <= 940;
  // Links, addresses, Back and Forward all use the browser's own landing place, so that place is each chapter's stop.
  const pad = parseFloat(getComputedStyle(root).scrollPaddingTop) || 0;
  sections.forEach((s, i) => { s.node.style.scrollMarginTop = live() && i ? `${Math.round(tops[i] - pad - line.pageAt(knots, s.stop))}px` : ''; });
  if (world) world.resize(W, H, ratio());
}
const place = (y) => line.progressAt(knots, y), depth = (p) => line.pageAt(knots, p);
/* The chapter whose text fills most of the window. */
const reading = () => { let i = sections.length - 1; while (i > 0 && scrollY + H * 0.5 < tops[i]) i--; return sections[i].id; };

/* ---- drawing ---- */
let slow = 0; const ratio = () => Math.min(devicePixelRatio, slow ? 1.25 : 2, Math.sqrt(4.2e6 / (W * H)));
const mouse = { x: 0, y: 0, tx: 0, ty: 0 }, glow = { gpu: 0, cpu: 0, fans: 0, ai: 0, restore: 0 }; let near = null;
const eased = {}, spin = { v: 0, a: 0, until: 0 }, flow = { r: 0, w: 0, v: 0, until: 0 };
let frame = 0, then = 0, last = -1, cut = null, awake = true, frames = [];
const ask = () => { if (!frame && live() && world && awake) frame = requestAnimationFrame(tick); };
const toward = (k, goal, dt, tau) => { const v = eased[k] ?? goal, n = goal + (v - goal) * Math.exp(-dt / tau); eased[k] = Math.abs(n - goal) < 0.0006 ? goal : n; return eased[k] !== goal; };
const SPIN = { auto: 0.7, 2400: 2.4, 3200: 3.5, 4200: 4.8 };             // radians a second on screen: a slowed picture, not the real speed

/* A close-up of the engraved line, shown for a moment when the next stop is far away. */
const LINE = (t, isTall) => ({ pos: [-1.4 + t * 0.8, -5.9 + t * 0.5, 1.75], at: [-1.15 + t * 0.7, -4.6 + t * 0.6, 1], fov: isTall ? 60 : 40, roll: 0.06, shift: [0, 0] });

const setting = (kind, p) => hold[kind] ?? (bench || kind === 'fans' ? line.stepAt(kind, p) : FEATURED[kind]);
function tick(now) {
  frame = 0; if (!world) return;
  const dt = Math.min(0.05, then ? (now - then) / 1000 : 0.016), p = place(scrollY), moved = last < 0 ? 0 : Math.abs(p - last); let busy = false;
  if (then && now - then < 200) { frames.push(now - then); if (frames.length > 40) { frames.sort((a, b) => a - b); if (!slow && frames[20] > 26) { slow = 1; world.resize(W, H, ratio()); } frames = []; } }
  then = now; last = p;

  // Settings: words change at measured steps only, the parts move smoothly toward them.
  const gpu = setting('gpu', p), cpu = setting('cpu', p), fans = setting('fans', p), llm = setting('llm', p);
  const m = line.mechanics(p), at = reading(), g = bench && row('gpu', gpu), g0 = bench && bench.gpu.rows.at(-1), l = bench && row('llm', llm), l0 = bench && bench.llm.rows.at(-1);
  busy = toward('power', g ? g.power_w / g0.power_w : 0.4978, dt, 0.09) || busy; busy = toward('work', g ? g.gflops / g0.gflops : 0.7905, dt, 0.09) || busy;
  busy = toward('read', l ? l.prefill_tok_s / l0.prefill_tok_s : 0.718, dt, 0.12) || busy; busy = toward('write', l ? l.decode_tok_s / l0.decode_tok_s : 0.958, dt, 0.12) || busy;
  busy = toward('mine', hold.gpu == null ? 0 : 1, dt, 0.1) || busy; if (hold.gpu != null) busy = toward('dial', line.dialAngle(hold.gpu), dt, 0.12) || busy; else if (!eased.mine) eased.dial = m.dial;
  m.dial += ((eased.dial ?? m.dial) - m.dial) * eased.mine;
  busy = toward('budget', hold.cpu == null ? 0 : 1, dt, 0.1) || busy; if (hold.cpu != null) busy = toward('shut', hold.cpu === 100 ? 0 : line.SHUT, dt, 0.12) || busy; else if (!eased.budget) eased.shut = m.shutter;
  m.shutter += ((eased.shut ?? m.shutter) - m.shutter) * eased.budget;

  // Fans and marks run for a short while after a change, then rest, so an idle page draws nothing.
  if (fans !== spin.was) { spin.until = now + (spin.was == null ? 0 : 3200); spin.was = fans; }
  if (llm !== flow.was || (at === 'local-ai') !== flow.here) { flow.until = at === 'local-ai' ? now + 3200 : 0; flow.was = llm; flow.here = at === 'local-ai'; }
  const want = at === 'fans' && now < spin.until ? SPIN[fans] : 0; spin.v += (want - spin.v) * (1 - Math.exp(-dt / 0.55)); if (!want && spin.v < 0.02) spin.v = 0;
  spin.a += spin.v * dt + (p > 0.5 && p < 0.75 ? moved * 26 : 0);                          // always forwards, also when the page goes back
  const run = now < flow.until ? 0.2 : 0; flow.v += (run - flow.v) * (1 - Math.exp(-dt / 0.4)); if (!run && flow.v < 0.002) flow.v = 0;
  flow.r += (flow.v * dt + moved * 2) * eased.read; flow.w += (flow.v * dt + moved * 2) * eased.write;
  busy = busy || spin.v > 0 || want > 0 || flow.v > 0 || run > 0;

  // Pointer: a small turn of the camera that settles again.
  const k = 1 - Math.exp(-dt / 0.12), calm = p > 0.93 || hold[KIND[at]] != null; for (const a of ['x', 'y']) { const goal = calm ? 0 : mouse[`t${a}`]; mouse[a] += (goal - mouse[a]) * k; if (Math.abs(mouse[a] - goal) < 0.002) mouse[a] = goal; else busy = true; }
  for (const id of Object.keys(glow)) { const goal = near === id && p < 0.06 ? 1 : 0; glow[id] += (goal - glow[id]) * (1 - Math.exp(-dt / 0.05)); if (Math.abs(glow[id] - goal) < 0.01) glow[id] = goal; else busy = true; }

  let cam = line.cameraAt(p, tall, W / H);
  if (cut) { const t = (now - cut.at) / 360; if (t < 1) { cam = LINE(t, tall); m.lid = 1.8; busy = true; } else cut = null; }
  canvas.classList.toggle('cutting', !!cut);
  // At the end the picture itself shrinks, so the last stretch needs no drawing.
  if (!(p >= 0.971 && tick.done)) world.draw({ cam, ...m, power: eased.power, work: eased.work, fan: spin.a, read: eased.read, write: eased.write, readAt: flow.r, writeAt: flow.w, hover: glow, px: tall ? 0 : mouse.x, py: tall ? 0 : mouse.y });
  tick.done = p >= 0.971; tick.count = (tick.count ?? 0) + 1;
  words(p, at, { gpu, cpu, fans, llm }); labels(p, cam); landing(p);
  if (busy) ask(); else then = 0;
}

let chapter = '';
function words(p, at, now) {
  for (const [kind, v] of Object.entries(now)) tell(kind, v);
  for (const [id, kind] of Object.entries(KIND)) if (hold[kind] != null && id !== at) { hold[kind] = null; resume(kind); }
  const here = line.CHAPTERS.findIndex((c) => c.id === at), c = line.CHAPTERS[here];
  // The bar steps out of the way while the lid becomes the icon.
  rail.classList.toggle('on', at !== 'top' && (p < 0.968 || p >= 0.994)); rail.classList.toggle('day', p > 0.975);
  $('.gone', rail).setAttribute('d', `M0 9H${(p * 100).toFixed(1)}`); $('#hud').classList.toggle('day', p > 0.965); root.classList.toggle('deep', tall ? scrollY > 24 : p > 0.968);
  if (chapter === at) return; chapter = at;
  $('#here-n').textContent = c.n || '00'; $('#here-t').textContent = c.title;
  const [back, next] = $$('.round', rail), a = line.CHAPTERS[here - 1], b = line.CHAPTERS[here + 1];
  back.href = `#${a?.id ?? 'top'}`; back.setAttribute('aria-label', `Previous: ${a?.title ?? 'All controls'}`);
  next.href = `#${b?.id ?? 'demo'}`; next.setAttribute('aria-label', `Next: ${b?.title ?? 'Results'}`);
}

/* Words that belong to a place on the instrument. */
const TAGS = [['.tag-power', [-4.45, 3.73, 1.95], 0.135, 0.32], ['.tag-work', [-4.45, 3.73, 1.13], 0.135, 0.32], ['.tag-read', [-0.83, -3.2, 2.12], 0.75, 0.84], ['.tag-write', [-0.83, -3.2, 0.9], 0.75, 0.84]].map(([s, at, a, b]) => ({ n: $(s), at, a, b }));
const SPOTS = $$('[data-spot]').map((n) => ({ n, id: { 'local-ai': 'ai', 'hand-back': 'restore' }[n.dataset.spot] ?? n.dataset.spot }));
function labels(p, cam) {
  for (const t of TAGS) { const on = p > t.a && p < t.b && !cut; t.n.hidden = !on; if (on) { const q = world.project(t.at, cam); t.n.style.transform = `translate(${Math.max(12, q.x).toFixed(1)}px, ${(q.y - 11).toFixed(1)}px)`; } }
  const on = p < 0.05 && !tall && !cut;
  for (const s of SPOTS) { s.n.classList.toggle('on', on); if (on) { const q = world.project(world.anchors[s.id], cam); s.n.style.transform = `translate(${q.x.toFixed(1)}px, ${(q.y + scrollY).toFixed(1)}px)`; } else if (!tall && s.n.style.transform === '') s.n.style.transform = 'none'; }
}

/* The closed lid shrinks into the real icon of the menu bar. */
const bar = $('.menubar'), popover = $('#popover'), gauge = $('#gauge');
function landing(p) {
  const open = line.smooth(0.971, 0.982, p), go = line.smooth(0.98, 0.994, p), landed = p >= 0.994;
  bar.classList.toggle('landed', landed); popover.classList.toggle('open', p >= 0.995);
  canvas.style.visibility = landed ? 'hidden' : '';
  stage.style.background = p >= 0.971 ? 'none' : ''; $('.poster', stage).style.visibility = p >= 0.971 ? 'hidden' : '';
  stage.style.pointerEvents = 'none';
  if (p < 0.971 || landed) { canvas.style.transform = canvas.style.clipPath = ''; return; }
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
const remember = () => { if (live() && world && scrollY < tops.at(-1)) history.replaceState({ ...history.state, tour: place(scrollY) }, ''); };
addEventListener('popstate', (e) => { const p = e.state?.tour; if (p == null || !live() || !world) return; stopGlide(); const far = Math.abs(p - (last < 0 ? p : last)) > 0.24; requestAnimationFrame(() => { if (far) cut = { at: performance.now() }; scrollTo({ top: depth(p), behavior: 'instant' }); ask(); }); });
const stopGlide = () => { cancelAnimationFrame(glide); glide = 0; };
for (const e of ['wheel', 'touchstart', 'pointerdown']) addEventListener(e, stopGlide, { passive: true });
addEventListener('keydown', stopGlide);
function visit(id, { focus = true, push = true } = {}) {
  const c = line.CHAPTERS.find((x) => x.id === id), node = document.getElementById(id), title = $('h1, h2', node);
  if (push && location.hash !== `#${id}`) { remember(); history.pushState({ tour: c.stop }, '', `${location.pathname}${location.search}#${id}`); }
  if (!live() || !world) { node.scrollIntoView({ behavior: view.reduced() ? 'auto' : 'smooth' }); if (focus) title.focus({ preventScroll: true }); return; }
  const y = Math.round(depth(c.stop)), from = scrollY, away = Math.abs(c.stop - place(from));
  stopGlide();
  const land = () => { if (focus) title.focus({ preventScroll: true }); };
  if (away > 0.24) { cut = { at: performance.now() }; scrollTo({ top: y, behavior: 'instant' }); land(); ask(); return; }
  const start = performance.now(), time = 520 + 280 * Math.min(1, away / 0.24);
  const step = (now) => { const t = clamp((now - start) / time), e = t < 0.5 ? 4 * t ** 3 : 1 - (-2 * t + 2) ** 3 / 2; scrollTo({ top: from + (y - from) * e, behavior: 'instant' }); if (t < 1) glide = requestAnimationFrame(step); else { glide = 0; land(); } };
  glide = requestAnimationFrame(step);
}
document.addEventListener('click', (e) => {
  const a = e.target.closest?.('a[href^="#"]'); if (!a || e.defaultPrevented || e.metaKey || e.ctrlKey || e.shiftKey || a.hasAttribute('data-index')) return;
  const id = a.hash.slice(1); if (!line.CHAPTERS.some((c) => c.id === id)) return;
  e.preventDefault(); if (index.open) { index.returnValue = 'go'; index.close(); } visit(id);
});

/* ---- example settings ---- */
function resume(kind) { const b = boxes[kind]; $('[data-resume]', b).hidden = hold[kind] == null; }
for (const box of $$('[data-try]')) {
  const kind = box.dataset.try, first = kind === 'fans' ? 'auto' : 100;
  const pick = (v) => { hold[kind] = v; resume(kind); if (live() && world) ask(); else tell(kind, v); };
  box.hidden = kind !== 'fans';
  box.addEventListener('click', (e) => {
    const b = e.target.closest('button'); if (!b) return;
    if (b.dataset.set) pick(b.dataset.set === 'auto' ? 'auto' : Number(b.dataset.set));
    else if ('reset' in b.dataset) pick(first);
    else { hold[kind] = null; resume(kind); $('[data-set]', box).focus({ preventScroll: true }); if (live() && world) ask(); else tell(kind, FEATURED[kind]); }
  });
}

/* ---- pointer ---- */
if (matchMedia('(hover: hover) and (pointer: fine)').matches) {
  tour.addEventListener('pointermove', (e) => { mouse.tx = clamp((e.clientX / W) * 2 - 1, -1, 1); mouse.ty = clamp((e.clientY / H) * 2 - 1, -1, 1); if (scrollY < tops.at(-1)) ask(); }, { passive: true });
  tour.addEventListener('pointerleave', () => { mouse.tx = mouse.ty = 0; ask(); });
}
for (const s of SPOTS) { for (const e of ['pointerenter', 'focus']) s.n.addEventListener(e, () => { near = s.id; ask(); }); for (const e of ['pointerleave', 'blur']) s.n.addEventListener(e, () => { near = null; ask(); }); }

/* ---- chapter list ---- */
const index = $('#index'), opener = $('[data-index]'), peek = $('#peek');
const show = (name) => { const src = `./assets/shots/${name}-1400.avif`; if (!peek.src.endsWith(src.slice(1))) peek.src = src; };
opener.setAttribute('role', 'button'); opener.setAttribute('aria-haspopup', 'dialog');
const openIndex = (e) => {
  e.preventDefault(); index.returnValue = ''; opener.focus({ preventScroll: true });
  $$('[data-peek]', index).forEach((a) => (a.hash.slice(1) === chapter ? a.setAttribute('aria-current', 'location') : a.removeAttribute('aria-current')));
  index.showModal(); const now = $('[aria-current]', index) ?? $('[data-peek]', index); now.focus({ preventScroll: true }); if (innerWidth > 940) show(now.dataset.peek);
};
opener.addEventListener('click', openIndex);
opener.addEventListener('keydown', (e) => { if (e.key === ' ') openIndex(e); });
$('.close-index').addEventListener('click', () => index.close());
for (const a of $$('[data-peek]', index)) for (const e of ['pointerenter', 'focus']) a.addEventListener(e, () => { if (innerWidth > 940) show(a.dataset.peek); });
$$('.index-more a', index).forEach((a) => a.addEventListener('click', () => { if (index.open) index.close(); }));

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
      const w = await createWorld(canvas, { base: './assets/scene/', menu: './assets/img/menu.webp', lost });
      if (!live()) { loading = null; w.dispose(); return; }
      world = w; measure(); ask(); $('.popover img').decode().catch(() => { /* drawn when needed */ }); requestAnimationFrame(() => requestAnimationFrame(() => { canvas.classList.add('ready'); root.dataset.scene = 'ready'; }));
    } catch (e) { const was = place(scrollY); console.info(`3D tour unavailable: ${e.message}`); keep(was, () => view.fail()); }
  })();
}
/* A lost graphics context: show the matching picture at once and keep the reading position. */
function lost() {
  if (!world) return; const id = line.chapterAt(place(scrollY)).id; world = null; canvas.classList.add('lost'); canvas.classList.remove('ready'); root.dataset.scene = 'lost'; canvas.style.cssText = '';
  swap($('.poster picture', stage), { top: 'top', gpu: 'gpu-50', cpu: 'cpu-50' }[id] ?? id); setTimeout(() => keep(place(scrollY), () => view.fail()), 400);
}
/* Switch the layout without losing the chapter a visitor is reading. */
function keep(p, change) {
  const inside = scrollY < tops.at(-1) + innerHeight && scrollY > 40, c = sections.findLast((s) => p >= s.from) ?? sections[0], mark = inside ? null : $$('main > section, main > .paper > section').find((s) => s.getBoundingClientRect().bottom > 80), top = mark?.getBoundingClientRect().top;
  change(); measure();
  if (inside) scrollTo({ top: live() ? depth(p) : c.node.getBoundingClientRect().top + scrollY - 62, behavior: 'instant' });
  else if (mark) scrollBy({ top: mark.getBoundingClientRect().top - top, behavior: 'instant' });
}
const settle = () => { for (const k of Object.keys(shown)) delete shown[k]; if (live()) { if (!world) load(); ask(); } else { for (const kind of Object.keys(hold)) tell(kind, hold[kind] ?? FEATURED[kind]); rail.classList.remove('on'); for (const s of SPOTS) s.n.style.transform = ''; } describe(); };
addEventListener('viewchange', () => { measure(); settle(); });

const header = () => { if (!live() || scrollY > tops.at(-1)) root.classList.toggle('deep', scrollY > (live() ? 0 : 40)); };
addEventListener('scroll', () => { header(); if (scrollY < tops.at(-1) + innerHeight) ask(); }, { passive: true });
new ResizeObserver(() => { const p = last < 0 ? null : last; measure(); if (live() && world) { if (p != null && p > 0.02 && p < 0.999 && Math.abs(place(scrollY) - p) > 0.01 && !glide) scrollTo({ top: depth(p), behavior: 'instant' }); tick.done = false; ask(); } }).observe(stage);
document.addEventListener('visibilitychange', () => { awake = !document.hidden; then = 0; ask(); });
for (const v of $$('video')) { v.addEventListener('play', () => { awake = false; }); for (const e of ['pause', 'ended']) v.addEventListener(e, () => { awake = true; ask(); }); }
document.fonts?.ready.then(measure);

measure(); describe();
getJSON('./data/benchmarks.json').then((d) => {
  const sets = readBench(d); if (!sets) return;
  bench = sets; for (const b of $$('[data-try]')) b.hidden = false;
}).catch(() => { /* printed results stay */ }).finally(() => { if (!bench) root.classList.add('nobench'); settle(); });
if (!bench) settle();
/* A shared address such as #fans opens at the chapter's own stop. The browser first goes to the section's edge, so this waits for that. */
const start = line.CHAPTERS.find((c) => c.id === location.hash.slice(1));
if (start && start.id !== 'top') { const arrive = () => { if (!live() || Math.abs(place(scrollY) - start.from) > 0.03) return; scrollTo({ top: depth(start.stop), behavior: 'instant' }); }; arrive(); addEventListener('load', () => requestAnimationFrame(arrive)); }
header();
window.perflimiterTour = { place: () => place(scrollY), depth, setting: (k) => shown[k], drawn: () => tick.count ?? 0, fan: () => spin.a };
