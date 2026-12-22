/* The measured example. Every position of the slider is a setting that was really measured. */
import { $, $$, el, num, getJSON, share } from './lib.js';

const TEST = 'synthetic test on one M4 Max with PerfLimiter';
const UNITS = { gflops: 'GFLOP/s', mops: 'Mops/s' };
const ok = (rows, keys) => (Array.isArray(rows) ? rows : [])
  .filter((r) => r && Number.isInteger(r.level) && keys.every((k) => Number.isFinite(r[k]) && r[k] >= 0))
  .sort((a, b) => a.level - b.level);
const pct = (v, base) => Math.round((v / base) * 100);
const setting = (level) => (level === 100 ? 'Off' : `${level}%`);

export function readBench(d) {
  if (!d || d.measured !== true) return null;
  const sets = {
    gpu: {
      name: 'GPU', start: 50, rows: ok(d.gpu, ['power_w', 'gflops']),
      bars: [['GPU power', 'power_w', 1, 'W', 'power'], ['Synthetic throughput', 'gflops', 0, UNITS.gflops, 'work']],
      verdict: (r, b) => `The GPU used ${num(r.power_w, 1)} W instead of ${num(b.power_w, 1)} W and kept ${pct(r.gflops, b.gflops)}% of its throughput.`,
      job: (r, b) => `A job that takes 60 seconds with limits off would take about ${Math.round((60 * b.gflops) / r.gflops)} seconds.`,
      share: (r, b) => `GPU limit at ${r.level}%: ${num(r.power_w, 1)} W instead of ${num(b.power_w, 1)} W, ${pct(r.gflops, b.gflops)}% of synthetic throughput kept. One M4 Max test.`,
      source: (d2) => `Average GPU power, ${TEST} ${d2.app_version}. Two runs per setting, on AC power.`,
    },
    cpu: {
      name: 'CPU', start: 50, rows: ok(d.cpu, ['cpu_w', 'mops']),
      bars: [['CPU power', 'cpu_w', 1, 'W', 'cpu'], ['Synthetic throughput', 'mops', 0, UNITS.mops, 'work']],
      verdict: (r, b) => `The CPU used ${num(r.cpu_w, 1)} W instead of ${num(b.cpu_w, 1)} W and kept ${pct(r.mops, b.mops)}% of its throughput.`,
      job: (r, b) => { const s = Math.round((60 * b.mops) / r.mops); return `A job that takes 60 seconds with limits off would take about ${s < 120 ? `${s} seconds` : `${Math.round(s / 60)} minutes`}.${r.level <= 50 ? ' Low Power Mode is on at this setting.' : ''}`; },
      share: (r, b) => `CPU limit at ${r.level}%: ${num(r.cpu_w, 1)} W instead of ${num(b.cpu_w, 1)} W, ${pct(r.mops, b.mops)}% of synthetic throughput kept. One M4 Max test.`,
      source: (d2) => `Average CPU power, ${TEST} ${d2.app_version}. Two runs per setting, on AC power.`,
    },
    llm: {
      name: 'GPU', start: 30, rows: ok(d.llm && d.llm.results, ['decode_tok_s', 'prefill_tok_s', 'chip_w', 'time_1500_tokens_s']),
      bars: [['Whole-chip power', 'chip_w', 1, 'W', 'power'], ['Writing the answer', 'decode_tok_s', 1, 'tokens/s', 'work'], ['Reading your prompt', 'prefill_tok_s', 0, 'tokens/s', 'work']],
      verdict: (r, b) => `The chip used ${num(r.chip_w, 1)} W instead of ${num(b.chip_w, 1)} W. The answer came at ${pct(r.decode_tok_s, b.decode_tok_s)}% of the speed.`,
      job: (r, b) => `A 1,500-token answer took ${num(r.time_1500_tokens_s, 1)} seconds instead of ${num(b.time_1500_tokens_s, 1)}. Reading a long prompt slowed more, which matters less in a chat with short messages than with long documents.`,
      share: (r, b) => `Local AI with the GPU at ${r.level}%: ${num(r.decode_tok_s, 1)} tokens/s instead of ${num(b.decode_tok_s, 1)}, chip power ${num(r.chip_w, 1)} W instead of ${num(b.chip_w, 1)} W. One 35B model on one M4 Max.`,
      source: (d2) => `Qwen4-35B-A3B, 4-bit MLX, M4 Max with PerfLimiter ${d2.app_version}. Chip power includes the CPU, GPU and memory. Other models differ.`,
    },
  };
  for (const s of Object.values(sets)) if (s.rows.length < 2 || s.rows.at(-1).level !== 100) return null;
  return sets;
}

/* One request and one check for the whole page: the tour and the example below it use the same answer. null: the printed results stay. */
let asked;
export const bench = () => (asked ??= getJSON('./data/benchmarks.json').then((data) => { const sets = readBench(data); return sets && { data, sets }; }).catch(() => null));

/* ?workload=gpu&level=50 : only known workloads and measured levels are accepted. */
export function readState(search, sets) {
  const q = new URLSearchParams(search);
  const workload = Object.hasOwn(sets, q.get('workload') ?? '') ? q.get('workload') : null;
  if (!workload) return null;
  const raw = q.get('level') ?? '';
  const level = /^\d{1,3}$/.test(raw) && sets[workload].rows.some((r) => r.level === Number(raw)) ? Number(raw) : sets[workload].start;
  return { workload, level };
}

export async function initDemo() {
  const lab = $('#lab');
  const found = await bench();
  if (!found) { document.documentElement.classList.add('nobench'); return; }        // the tables below stay
  const { data, sets } = found;

  const slider = $('#level'), out = $('#level-out'), presets = $('#presets'), bars = $('#bars');
  const first = readState(location.search, sets);
  let state = first ?? { workload: 'gpu', level: sets.gpu.start };
  let drawn = null;

  const link = () => {
    const u = new URL(location.href);
    u.search = `?workload=${state.workload}&level=${state.level}`;
    u.hash = 'demo';
    return u.href;
  };

  function draw() {
    const set = sets[state.workload], base = set.rows.at(-1), i = set.rows.findIndex((r) => r.level === state.level), row = set.rows[i];
    if (drawn !== state.workload) {
      drawn = state.workload;
      $(`[name="workload"][value="${state.workload}"]`).checked = true;
      $('#level-label').textContent = `${set.name} limit`;
      slider.max = String(set.rows.length - 1);
      presets.replaceChildren(...set.rows.map((r) => {
        const b = el('button', { type: 'button', text: setting(r.level) });
        b.addEventListener('click', () => pick(r.level));
        return b;
      }));
      bars.replaceChildren(...set.bars.map(([label, key, digits, unit, kind]) => el('div', { class: `metric ${kind}` },
        el('h3', { text: label }),
        el('div', { class: 'row off' }, el('span', { text: 'Off' }), el('i', {}, el('b')), el('strong', { text: `${num(base[key], digits)} ${unit}` })),
        el('div', { class: 'row now' }, el('span'), el('i', {}, el('b')), el('strong')))));
      $('#lab-source').textContent = set.source(data);
    }
    slider.value = String(i);
    slider.style.setProperty('--fill', `${(i / (set.rows.length - 1)) * 100}%`);
    slider.setAttribute('aria-valuetext', row.level === 100 ? 'Off, measured' : `${row.level} percent, measured`);
    out.textContent = setting(row.level);
    $$('button', presets).forEach((b, n) => b.setAttribute('aria-pressed', String(n === i)));
    set.bars.forEach(([, key, digits, unit], n) => {
      const now = $('.now', bars.children[n]);
      now.children[0].textContent = setting(row.level); now.classList.toggle('free', row === base);
      $('b', now).style.width = `${(row[key] / base[key]) * 100}%`;
      now.children[2].textContent = `${num(row[key], digits)} ${unit}`;
    });
    $('#verdict').textContent = row === base ? 'Limits off. This is the comparison for every other setting.' : set.verdict(row, base);
    $('#job').textContent = row === base ? 'Move the slider to try a lower limit.' : set.job(row, base);
    $('#share-status').textContent = '';
  }

  function pick(level, workload = state.workload) {
    const known = sets[workload].rows.some((r) => r.level === level);
    state = { workload, level: known ? level : sets[workload].start };
    draw();
    try { history.replaceState(null, '', link()); } catch { /* opened from a file */ }
  }

  slider.addEventListener('input', () => pick(sets[state.workload].rows[Number(slider.value)].level));
  $$('[name="workload"]').forEach((r) => r.addEventListener('change', () => pick(sets[r.value].start, r.value)));
  $('#reset').addEventListener('click', () => pick(sets[state.workload].start));
  $$('[data-example]').forEach((a) => a.addEventListener('click', (e) => {
    const [w, l] = a.dataset.example.split(':');
    e.preventDefault(); pick(Number(l), w);
    $('#demo').scrollIntoView(); $('#level').focus({ preventScroll: true });
  }));
  $('#share').addEventListener('click', async () => {
    const set = sets[state.workload], base = set.rows.at(-1), row = set.rows.find((r) => r.level === state.level);
    const text = row === base ? 'What a GPU or CPU limit costs and saves on one M4 Max.' : set.share(row, base);
    const res = await share({ title: 'PerfLimiter: a measured example', text, url: link() });
    $('#share-status').textContent = { shared: '', cancelled: '', copied: 'Link and result copied.', checked: 'Link and result copied.' }[res]
      ?? `Couldn’t copy. Here is the link: ${link()}`;
  });

  lab.hidden = false; lab.removeAttribute('aria-busy');
  draw();
  enter(lab, bars);
}

/* The bars grow once from their common line when they first come into view. Their lengths and figures are final from the start: without the movement the chart is simply there.
   Any use of the example ends it at once. */
function enter(lab, bars) {
  if (window.perflimiterView?.quiet() || !('IntersectionObserver' in window)) return;
  const seen = new IntersectionObserver((list) => { if (!list.some((e) => e.isIntersecting)) return; seen.disconnect(); if (document.hidden) return; bars.classList.add('enter'); bars.addEventListener('animationend', stop, { once: true }); });
  const stop = () => { seen.disconnect(); bars.classList.remove('enter'); };
  for (const e of ['pointerdown', 'keydown', 'input', 'change']) lab.addEventListener(e, stop, { once: true, capture: true });
  // Already in view when the figures arrive: start with this very frame, so the full bars don't show first.
  const r = bars.getBoundingClientRect(); if (r.top < innerHeight && r.bottom > 0) { seen.disconnect(); if (!document.hidden) { bars.classList.add('enter'); bars.addEventListener('animationend', stop, { once: true }); } } else seen.observe(bars);
}
