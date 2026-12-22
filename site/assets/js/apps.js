/* The "Manage one app" example. Invented apps and numbers, kept in this page only:
   nothing here reads a Mac, talks to PerfLimiter or is stored. Words, units and limits follow the app. */
import { $, $$, el, num } from './lib.js';

export const MAC = { cores: 16, memory: 51540 };          // the sample Mac: 16 cores, 48 GB
export const SPAN = 4;                                    // the tracks and the CPU chart show 0 to 4 cores
export const LEAST = 0.1;
const sample = () => ({
  chrome: { name: 'Chrome', demand: 2.62, memory: 3860, gpu: 38, start: { cores: 1.5, alert: 4000 }, parts: [['Main app', 0.08, 0.17], ['8 renderers', 0.78, 0.7], ['1 GPU helper', 0.11, 0.1], ['1 helper', 0.03, 0.03]] },
  video: { name: 'Video Export', demand: 2.1, memory: 1210, gpu: 212, start: { cores: 0.5, alert: 2000 }, parts: [['Main app', 0.12, 0.35], ['1 helper', 0.88, 0.65]] },
  music: { name: 'Music', demand: 0.05, memory: 310, gpu: null, start: { cores: 0.5, alert: 500 }, parts: [['Main app', 0.7, 0.8], ['1 helper', 0.3, 0.2]] },
  finder: { name: 'Finder', demand: 0.01, memory: 230, gpu: null, locked: true, parts: [] },
});

/* ---- numbers: the same rules as the app ---- */
const trim = (v, digits) => num(v, digits).replace(/(\.\d*?)0+$/, '$1').replace(/\.$/, '');
export const fromCores = (c, unit) => (unit === 'percent' ? c * 100 : unit === 'share' ? (c / MAC.cores) * 100 : c);
export const toCores = (v, unit) => (unit === 'percent' ? v / 100 : unit === 'share' ? (v / 100) * MAC.cores : v);
export function amount(cores, unit) {
  const v = fromCores(cores, unit);
  if (unit === 'cores') return trim(v, 2) === '1' ? '1 core' : `${trim(v, 2)} cores`;
  return unit === 'percent' ? `${num(v)}% CPU` : `${trim(v, v < 1 ? 2 : 1)}% of this Mac`;
}
export const allUnits = (c) => ['cores', 'percent', 'share'].map((u) => amount(c, u)).join(' = ');
export const budgetName = (c, unit) => (unit === 'cores' ? `${trim(c, 2)} core budget` : `Budget of ${amount(c, unit)}`);
export const parse = (text) => (/^\s*\d{1,3}(,\d{3})+(\.\d+)?\s*$|^\s*\d*\.?\d+\s*$/.test(text) ? Number(text.replace(/[,\s]/g, '')) : NaN);
export function readBudget(text, unit) {
  const v = parse(text), cores = toCores(v, unit);
  if (!Number.isFinite(v)) return { error: 'Enter a number, for example 1.5.' };
  if (cores < LEAST - 1e-9) return { error: `The smallest budget is ${amount(LEAST, unit)}. With less, an app looks frozen.` };
  if (cores > MAC.cores + 1e-9) return { error: `This sample Mac has ${MAC.cores} cores: the largest budget is ${amount(MAC.cores, unit)}.` };
  return { cores };
}
export function readAlert(text) {
  const v = parse(text);
  if (!Number.isFinite(v) || v <= 0) return { error: 'Enter a number, for example 4,000.' };
  return v < 50 || v > MAC.memory ? { error: `Choose between 50 MB and the ${num(MAC.memory)} MB in this sample Mac.` } : { mb: v };
}

/* ---- the illustrative minute: always the same, never perfectly flat ---- */
const wave = (k, seed) => Math.sin(k * 1.7 + seed) * 0.05 + Math.sin(k * 0.6 + seed * 2) * 0.045;
export function cpuSeries(app) {
  const level = (budget) => (budget == null ? app.demand : Math.min(app.demand, budget * 0.96));
  const seed = app.name.length, from = level(app.before), to = level(app.budget), changed = app.before !== app.budget;
  return Array.from({ length: 61 }, (_, k) => {
    const mix = !changed ? 1 : k < 24 ? 0 : k > 28 ? 1 : (k - 24) / 5;
    return Math.max(0, (from + (to - from) * mix) * (1 + wave(k, seed)));
  });
}
export function memorySeries(app) {
  const crossing = app.shown && app.alert != null && app.memory < app.alert;
  return Array.from({ length: 61 }, (_, k) => (crossing ? app.memory + (app.alert * 1.03 - app.memory) * Math.min(1, Math.max(0, (k - 12) / 34)) : app.memory * (0.985 + 0.015 * (k / 60))));
}
const lastTen = (s) => s.slice(-10).reduce((a, b) => a + b, 0) / 10;
export const usage = (app) => lastTen(cpuSeries(app));
export const memoryNow = (app) => Math.round(memorySeries(app).at(-1));

export function initApps() {
  const bench = $('#bench');
  if (!bench) return;
  const say = $('#ex-status'), pane = $('#ex-pane'), empty = $('#ex-empty'), form = $('#ex-form');
  const cpuOn = $('#ex-cpu-on'), cpu = $('#ex-cpu'), slide = $('#ex-slide'), memOn = $('#ex-mem-on'), mem = $('#ex-mem');
  const unitNow = () => $('[name=ex-unit]:checked', bench).value;
  let apps, chosen, unit;

  const poly = (values, top, height) => values.map((v, i) => `${i * 10},${(height - Math.min(1, v / top) * height).toFixed(1)}`).join(' ');
  const row = (id) => $(`[data-app=${id}]`, bench);
  const count = () => Object.values(apps).filter((a) => a.budget != null).length;

  /* One row and one track per app. Only the chosen app's marker is ever touched by the controls. */
  function drawRow(id) {
    const a = apps[id], r = row(id), used = usage(a), m = memoryNow(a);
    $('[data-cpu]', r).textContent = `${num(used * 100)}%`;
    $('[data-mem]', r).textContent = `${num(m)} MB`;
    $('[data-state]', r).textContent = [a.budget != null ? budgetName(a.budget, a.unit) : '', a.alert != null ? (m > a.alert ? 'above its memory alert' : `alert at ${num(a.alert)} MB`) : ''].filter(Boolean).join(', ') || (a.locked ? 'Protected' : 'No budget');
    r.classList.toggle('has-budget', a.budget != null);
    r.classList.toggle('above', a.alert != null && m > a.alert);
    $('button', r).setAttribute('aria-pressed', String(id === chosen));
    r.style.setProperty('--use', `${Math.min(100, (used / SPAN) * 100)}%`);
    r.style.setProperty('--mem', `${(m / 5000) * 100}%`);
    const stop = id === chosen && a.draft != null ? a.draft : a.budget;
    r.classList.toggle('parked', stop == null);
    r.style.setProperty('--stop', `${stop == null ? 100 : Math.min(100, (stop / SPAN) * 100)}%`);
    r.classList.toggle('flagged', a.alert != null);
    r.style.setProperty('--flag', `${Math.min(100, ((a.alert ?? 0) / 5000) * 100)}%`);
  }

  function charts(a) {
    const c = cpuSeries(a), m = memorySeries(a), top = Math.ceil((Math.max(a.alert ?? 0, ...m) * 1.2) / 500) * 500;
    $('#ex-cpu-line').setAttribute('points', poly(c, SPAN, 120));
    $('#ex-mem-line').setAttribute('points', poly(m, top, 90));
    const at = (node, v, max, h) => { node.toggleAttribute('hidden', v == null); if (v != null) { const y = h - Math.min(1, v / max) * h; node.setAttribute('d', `M0 ${y}H600`); } };
    at($('#ex-target'), a.budget, SPAN, 120); at($('#ex-limit'), a.alert, top, 90);
    $('#ex-changed').toggleAttribute('hidden', a.before === a.budget);
    $('#ex-target-text').textContent = a.budget == null ? 'No target' : `Target ${amount(a.budget, a.unit)}`;
    $('#ex-limit-text').textContent = a.alert == null ? 'No alert' : `Alert at ${num(a.alert)} MB`;
    $('#ex-cpu-chart').setAttribute('aria-label', `Illustrative CPU use of ${a.name} over one minute, now ${num(usage(a), 2)} cores. ${a.budget == null ? 'No target.' : `Target ${amount(a.budget, a.unit)}. Use moves around the target and can pass it for a moment.`}`);
    $('#ex-mem-chart').setAttribute('aria-label', `Illustrative memory of ${a.name} over one minute, now ${num(m.at(-1))} MB. ${a.alert == null ? 'No alert.' : `Alert at ${num(a.alert)} MB.`}`);
  }

  function drawPane() {
    empty.hidden = !!chosen; pane.hidden = !chosen;
    if (!chosen) return;
    const a = apps[chosen], used = usage(a), above = a.alert != null && memoryNow(a) > a.alert;
    $('#ex-name').textContent = a.name;
    $('#ex-state').textContent = a.locked ? 'Protected' : a.budget == null ? 'No CPU budget' : budgetName(a.budget, a.unit);
    $('#ex-now').textContent = `Using about ${num(used, 2)} cores and ${num(memoryNow(a))} MB`;
    $('#ex-gpu').textContent = a.gpu == null ? 'GPU activity isn’t reported for this app.' : `GPU activity: about ${a.gpu} ms per second, an estimate.`;
    $('#ex-locked').hidden = !a.locked; form.hidden = !!a.locked; $('#ex-charts').hidden = !!a.locked;
    $('#ex-parts').hidden = !a.parts.length;
    if (a.parts.length) {
      $('#ex-parts summary').textContent = `Counted together: ${a.parts.map(([n]) => n.replace(/^M/, 'm')).join(', ').replace(/, ([^,]*)$/, ' and $1')}`;
      $('#ex-parts ul').replaceChildren(...a.parts.map(([n, c, m]) => el('li', {}, el('span', { text: n }), el('span', { text: `${num(used * c * 100)}%` }), el('span', { text: `${num(memoryNow(a) * m)} MB` }))));
    }
    if (a.locked) return;
    charts(a);
    $('#ex-apply').textContent = `Apply to ${a.name}`;
    $('#ex-release').hidden = a.budget == null && a.alert == null;
    $('#ex-alert').hidden = a.alert == null;
    $('#ex-alert').textContent = a.shown ? 'Show it again' : 'Show memory alert';
    const note = $('#ex-note'); note.hidden = !above;
    $('#ex-note-text').textContent = `${a.name} is above ${num(a.alert ?? 0)} MB. macOS still manages its memory.`;
  }

  /* Reads the fields, shows what is wrong with them, and moves the chosen marker while you edit. */
  function check() {
    const a = apps[chosen], b = cpuOn.checked ? readBudget(cpu.value, unit) : {}, m = memOn.checked ? readAlert(mem.value) : {};
    for (const [field, box, r] of [[cpu, $('#ex-cpu-help'), b], [mem, $('#ex-mem-help'), m]]) { field.setAttribute('aria-invalid', String(!!r.error)); box.classList.toggle('bad', !!r.error); }
    $('#ex-cpu-help').textContent = b.error ?? (cpuOn.checked ? allUnits(b.cores) : 'No budget. macOS decides.');
    $('#ex-mem-help').textContent = m.error ?? (memOn.checked ? 'This warns you. It never lowers memory use.' : 'No alert.');
    for (const x of [cpu, slide, ...$$('[name=ex-unit]', bench)]) x.disabled = !cpuOn.checked;
    mem.disabled = !memOn.checked;
    a.draft = b.cores ?? null;
    if (b.cores) { slide.value = String(Math.min(SPAN, b.cores)); slide.style.setProperty('--fill', `${((Math.min(SPAN, b.cores) - 0.25) / (SPAN - 0.25)) * 100}%`); slide.setAttribute('aria-valuetext', amount(b.cores, unit)); }
    const same = (b.cores ?? null) === a.budget && (m.mb ?? null) === a.alert && (a.budget == null || a.unit === unit);
    $('#ex-apply').disabled = !!(b.error || m.error) || same;
    drawRow(chosen);
    return { ok: !(b.error || m.error), cores: b.cores ?? null, alert: m.mb ?? null };
  }
  function fill() {
    const a = apps[chosen], fresh = a.budget == null && a.alert == null;
    unit = a.unit;
    cpuOn.checked = fresh || a.budget != null; memOn.checked = fresh ? chosen === 'chrome' : a.alert != null;
    cpu.value = trim(fromCores(a.budget ?? a.start.cores, unit), 3); mem.value = num(a.alert ?? a.start.alert);
    $(`[name=ex-unit][value=${unit}]`, bench).checked = true;
    check();
  }
  const summary = () => { const n = count(); $('#ex-count').textContent = `Mac limits off · ${n === 0 ? 'no app budgets' : n === 1 ? '1 app budget' : `${n} app budgets`}`; };
  const draw = () => { for (const id of Object.keys(apps)) drawRow(id); drawPane(); summary(); };
  function choose(id) {
    const old = chosen; chosen = id;
    if (old && old !== id) apps[old].draft = null;
    if (!apps[id].locked) fill();
    draw();
  }
  function reset() {
    apps = sample(); chosen = null; unit = 'cores';
    for (const a of Object.values(apps)) Object.assign(a, { budget: null, before: null, alert: null, draft: null, unit: 'cores', shown: false });
    bench.classList.remove('replay'); $('#ex-parts').open = false;
    say.textContent = 'Choose an app to see its budget and alert.';
    draw();
  }

  for (const b of $$('[data-app] button', bench)) b.addEventListener('click', () => {
    choose(b.closest('[data-app]').dataset.app);
    say.textContent = apps[chosen].locked ? `${apps[chosen].name} is protected. You can look, not limit.` : `${apps[chosen].name} chosen. Nothing changes until you apply.`;
  });
  $('#ex-try').addEventListener('click', () => { choose('chrome'); say.textContent = 'Chrome chosen. Nothing changes until you apply.'; $('#ex-name').focus({ preventScroll: true }); });
  form.addEventListener('input', (e) => {
    if (e.target === slide) cpu.value = trim(fromCores(Number(slide.value), unit), 3);
    if (e.target.name === 'ex-unit') { const was = readBudget(cpu.value, unit); unit = unitNow(); if (was.cores) cpu.value = trim(fromCores(was.cores, unit), 3); }
    check();
  });
  form.addEventListener('submit', (e) => {
    e.preventDefault();
    const c = check(); if (!c.ok || $('#ex-apply').disabled) return;
    const a = apps[chosen], others = Object.entries(apps).filter(([id, x]) => id !== chosen && x.budget != null).map(([, x]) => x.name);
    if (c.alert !== a.alert) a.shown = false;
    a.before = a.budget; a.budget = c.cores; a.alert = c.alert; a.unit = unit;
    check(); draw(); if (document.activeElement === document.body) $('#ex-name').focus({ preventScroll: true });
    const what = [a.budget != null ? budgetName(a.budget, a.unit) : 'no CPU budget', a.alert != null ? `memory alert at ${num(a.alert)} MB` : null].filter(Boolean).join(' and ');
    say.textContent = `${a.name}: ${what}. ${others.length ? `${others.join(' and ')} didn’t change.` : chosen === 'chrome' ? 'Now try Video Export.' : 'The other apps didn’t change.'}`;
  });
  $('#ex-release').addEventListener('click', () => {
    const a = apps[chosen], kept = Object.entries(apps).filter(([id, x]) => id !== chosen && x.budget != null).map(([, x]) => `${x.name} keeps its ${budgetName(x.budget, x.unit)}`);
    a.before = a.budget; a.budget = null; a.alert = null; a.shown = false;
    cpuOn.checked = false; memOn.checked = false; check(); draw(); $('#ex-name').focus({ preventScroll: true });
    say.textContent = `${a.name} released.${kept.length ? ` ${kept.join('. ')}.` : ''}`;
  });
  $('#ex-alert').addEventListener('click', () => {
    const a = apps[chosen]; a.shown = true; draw();
    bench.classList.remove('replay'); void bench.offsetWidth; bench.classList.add('replay');
    say.textContent = `Memory alert: ${a.name} is above ${num(a.alert)} MB. Its memory didn’t go down.`;
  });
  $('#ex-reset').addEventListener('click', () => { reset(); say.textContent = 'Example reset.'; });

  reset();
  bench.hidden = false;
}
