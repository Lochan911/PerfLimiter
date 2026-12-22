/* PerfLimiter site. Vanilla JS, progressive enhancement only: every section
   works (with static links) if a fetch here fails. No cookies, no analytics. */
(() => {
  'use strict';

  const REPO = 'OpenIteration/PerfLimiter';
  const API = 'https://api.github.com/repos/' + REPO;
  const DOWNLOAD_PREFIX = 'https://github.com/' + REPO + '/releases/download/';
  const $ = (sel, root = document) => root.querySelector(sel);
  const $$ = (sel, root = document) => Array.from(root.querySelectorAll(sel));

  function h(tag, attrs, ...kids) {
    const n = document.createElement(tag);
    if (attrs) for (const [k, v] of Object.entries(attrs)) {
      if (v == null || v === false) continue;
      if (k === 'class') n.className = v;
      else if (k === 'text') n.textContent = v;
      else n.setAttribute(k, v === true ? '' : v);
    }
    for (const k of kids) if (k != null) n.append(k);
    return n;
  }

  /* fetch JSON with a timeout; optional short sessionStorage cache to stay
     well inside GitHub's unauthenticated rate limit. */
  async function getJSON(url, { cacheMins = 0, timeout = 8000 } = {}) {
    const key = 'pl-cache:' + url;
    if (cacheMins) {
      try {
        const c = JSON.parse(sessionStorage.getItem(key) || 'null');
        if (c && Date.now() - c.t < cacheMins * 60000) return c.d;
      } catch (_) { /* storage unavailable */ }
    }
    const ctl = 'AbortController' in window ? new AbortController() : null;
    const timer = ctl ? setTimeout(() => ctl.abort(), timeout) : 0;
    try {
      const r = await fetch(url, { signal: ctl ? ctl.signal : undefined, credentials: 'omit' });
      if (!r.ok) throw new Error('HTTP ' + r.status);
      const d = await r.json();
      if (cacheMins) { try { sessionStorage.setItem(key, JSON.stringify({ t: Date.now(), d })); } catch (_) {} }
      return d;
    } finally { clearTimeout(timer); }
  }

  const nf = (v, d = 0) => Number(v).toLocaleString('en-US', { minimumFractionDigits: d, maximumFractionDigits: d });
  const fmtDate = (iso) => {
    const d = new Date(iso);
    return isNaN(d) ? '' : d.toLocaleDateString('en-US', { year: 'numeric', month: 'short', day: 'numeric', timeZone: 'UTC' });
  };
  const fmtMB = (bytes) => (bytes / 1000000).toFixed(1) + ' MB';
  function fmtDuration(sec) {
    if (sec < 90) return nf(sec) + ' s';
    const m = Math.floor(sec / 60), s = Math.round(sec % 60);
    if (m < 60) return m + ' min' + (s ? ' ' + s + ' s' : '');
    const hh = Math.floor(m / 60), mm = m % 60;
    return hh + ' h' + (mm ? ' ' + mm + ' min' : '');
  }

  /* ===================== Releases ===================== */

  const isAsset = (a) => a && typeof a.browser_download_url === 'string' && a.browser_download_url.startsWith(DOWNLOAD_PREFIX);

  async function initReleases() {
    let latest = null;
    try { latest = await getJSON(API + '/releases/latest', { cacheMins: 10 }); } catch (_) { /* keep static link */ }

    if (latest && typeof latest.tag_name === 'string') {
      const dmg = (latest.assets || []).find((a) => isAsset(a) && /\.dmg$/i.test(a.name));
      if (dmg) $$('a[data-download]').forEach((a) => { a.href = dmg.browser_download_url; });
      const meta = $('#release-meta');
      if (meta) {
        const ver = latest.tag_name.replace(/^v/, '');
        const parts = ['Version ' + ver];
        const date = fmtDate(latest.published_at);
        if (date) parts.push('released ' + date);
        if (dmg && dmg.size) parts.push('DMG ' + fmtMB(dmg.size));
        meta.textContent = parts.join(' · ') + ' · Apple hasn’t notarized this app. See ';
        meta.append(h('a', { href: '#install', text: 'install steps' }), '.');
      }
    }

    let list = null;
    try { list = await getJSON(API + '/releases?per_page=10', { cacheMins: 10 }); } catch (_) { /* static fallback stays */ }
    if (!Array.isArray(list)) return;
    const releases = list.filter((r) => r && !r.draft && typeof r.tag_name === 'string');

    // Honest download count: files (DMG + ZIP) downloaded from GitHub Releases, not people.
    let total = 0;
    for (const r of releases) for (const a of r.assets || []) {
      if (/\.(dmg|zip)$/i.test(a.name) && Number.isFinite(a.download_count)) total += a.download_count;
    }
    const dc = $('#download-count');
    if (dc && releases.length) {
      dc.textContent = nf(total) + ' release file downloads (DMG and ZIP, all versions, as counted by GitHub). This counts files, not people.';
      dc.hidden = false;
    }

    const box = $('#release-list');
    if (!box || !releases.length) return;
    const fallback = $('#release-fallback');
    box.textContent = '';
    for (const r of releases.slice(0, 6)) box.append(renderRelease(r, latest && r.id === latest.id));
    if (fallback) box.append(fallback);
  }

  function renderRelease(r, isLatest) {
    const url = typeof r.html_url === 'string' && r.html_url.startsWith('https://github.com/') ? r.html_url : 'https://github.com/' + REPO + '/releases';
    const title = h('h3', null,
      h('a', { href: url, text: r.name || r.tag_name }),
      h('time', { datetime: r.published_at || '', text: fmtDate(r.published_at) }),
      isLatest ? h('span', { class: 'tag tag-measured', text: 'Latest' }) : null,
      r.prerelease ? h('span', { class: 'tag tag-approx', text: 'Pre-release' }) : null);
    // Drop the install boilerplate appended to every release (it is on this page already).
    const body = typeof r.body === 'string' ? r.body.split(/^##\s+Install\b/m)[0] : '';
    const notes = h('div', { class: 'notes' });
    notes.append(renderMarkdown(body));
    const assets = h('div', { class: 'assets' });
    for (const a of r.assets || []) {
      if (!isAsset(a) || !/\.(dmg|zip)$/i.test(a.name)) continue;
      assets.append(h('a', { class: 'btn btn-secondary btn-sm', href: a.browser_download_url, text: a.name + (a.size ? ' (' + fmtMB(a.size) + ')' : '') }));
    }
    return h('article', { class: 'card release' }, title, notes, assets.childNodes.length ? assets : null);
  }

  /* Tiny, safe Markdown subset: headings, one level of nested bullets,
     paragraphs, fenced code, **bold**, `code`, [link](https://…). DOM only. */
  function renderMarkdown(src) {
    const frag = document.createDocumentFragment();
    const lines = src.replace(/\r/g, '').split('\n');
    let para = [], list = null, sub = null, lastLi = null, code = null;
    const flushPara = () => { if (para.length) { frag.append(inline(h('p'), para.join(' '))); para = []; } };
    const endList = () => { list = sub = lastLi = null; };
    for (const line of lines) {
      if (code) {
        if (/^\s*```/.test(line)) { frag.append(h('pre', null, h('code', { text: code.join('\n') }))); code = null; }
        else code.push(line);
        continue;
      }
      if (/^\s*```/.test(line)) { flushPara(); endList(); code = []; continue; }
      if (/^\s*([-*_])\1{2,}\s*$/.test(line)) { flushPara(); endList(); continue; } // horizontal rule: skip
      const hd = line.match(/^#{1,6}\s+(.*)$/);
      const li = line.match(/^(\s*)[-*]\s+(.*)$/);
      if (hd) { flushPara(); endList(); frag.append(inline(h('h4'), hd[1])); }
      else if (li) {
        flushPara();
        if (li[1].length >= 2 && lastLi) {
          if (!sub) { sub = h('ul'); lastLi.append(sub); }
          sub.append(inline(h('li'), li[2]));
        } else {
          if (!list) { list = h('ul'); frag.append(list); }
          sub = null; lastLi = inline(h('li'), li[2]); list.append(lastLi);
        }
      } else if (!line.trim()) { flushPara(); endList(); }
      else if (list && /^\s{2,}\S/.test(line) && lastLi) { lastLi.append(' '); inline(lastLi, line.trim()); }
      else { endList(); para.push(line.trim()); }
    }
    if (code) frag.append(h('pre', null, h('code', { text: code.join('\n') })));
    flushPara();
    return frag;
  }

  function inline(node, text) {
    const re = /\*\*([^*]+)\*\*|`([^`]+)`|\[([^\]]+)\]\((https:\/\/[^)\s]+)\)/g;
    let i = 0, m;
    while ((m = re.exec(text))) {
      if (m.index > i) node.append(text.slice(i, m.index));
      if (m[1] != null) node.append(h('strong', { text: m[1] }));
      else if (m[2] != null) node.append(h('code', { text: m[2] }));
      else node.append(h('a', { href: m[4], rel: 'noopener', text: m[3] }));
      i = re.lastIndex;
    }
    if (i < text.length) node.append(text.slice(i));
    return node;
  }

  /* ===================== Benchmarks + demo ===================== */

  const okPoint = (p, keys) => p && Number.isFinite(p.level) && keys.every((k) => Number.isFinite(p[k]));

  async function initBench() {
    let bench;
    try { bench = await getJSON('./data/benchmarks.json'); } catch (_) {
      $$('[data-badge]').forEach((b) => { b.textContent = 'Data unavailable'; b.className = 'tag tag-none'; });
      const cap = $('#bench-caption'); if (cap) cap.textContent = 'Measurements could not be loaded. See the README.';
      return;
    }
    const gpu = (bench.gpu || []).filter((p) => okPoint(p, ['power_w', 'gflops'])).sort((a, b) => a.level - b.level);
    const cpu = (bench.cpu || []).filter((p) => okPoint(p, ['busy_pct', 'mops'])).sort((a, b) => a.level - b.level);
    const measured = bench.measured === true;
    renderBenchTable(bench, gpu, cpu);
    renderLLM(bench.llm);

    const gpuBase = gpu.find((p) => p.level === 100);
    const cpuBase = cpu.find((p) => p.level === 100);
    if (gpuBase) setupPanel($('[data-kind="gpu"]'), {
      points: gpu, measured, keys: ['power_w', 'gflops'],
      series: [(v) => (v.power_w / gpuBase.power_w) * 100, (v) => (v.gflops / gpuBase.gflops) * 100],
      metrics: (v, exact, pt) => gpuMetrics(v, exact, pt, gpuBase),
      outside: (lvl) => lvl === 0 ? 'Not measured. 0 % sets a 1 W floor; no measurement or estimate is shown below 30 %.' : 'Not measured at this level.',
      name: 'GPU',
      labels: ['GPU power reduction', 'Throughput retained', 'Performance per watt', 'Time for the fixed workload'],
    });
    if (cpuBase) setupPanel($('[data-kind="cpu"]'), {
      points: cpu, measured, keys: cpu.every((p) => Number.isFinite(p.cpu_w)) ? ['busy_pct', 'mops', 'cpu_w'] : ['busy_pct', 'mops'],
      series: [(v) => v.busy_pct, (v) => (v.mops / cpuBase.mops) * 100],
      metrics: (v, exact) => cpuMetrics(v, exact, cpuBase),
      outside: () => 'Not measured. No measurement or estimate is shown below 30 %.',
      name: 'CPU',
      labels: ['CPU busy', 'Throughput retained', 'Time for the fixed workload', 'CPU power'],
    });
  }

  function renderLLM(l) {
    const tbody = $('#llm-table tbody');
    if (!tbody || !l || !Array.isArray(l.results)) { const m = $('#llm-model'); if (m) m.textContent = 'Not measured yet.'; return; }
    const m = $('#llm-model'); if (m) m.textContent = (l.model || '') + '. ' + (l.method || '');
    const rows = l.results.filter((r) => Number.isFinite(r.level) && Number.isFinite(r.decode_tok_s)).sort((a, b) => b.level - a.level);
    const base = rows.find((r) => r.level === 100);
    const delta = (v, b) => (b && v !== b) ? ' (' + (v > b ? '+' : '−') + nf(Math.abs((v / b - 1) * 100)) + ' %)' : '';
    tbody.textContent = '';
    for (const r of rows) {
      tbody.append(h('tr', null,
        h('th', { scope: 'row', text: r.setting || ('GPU ' + r.level + ' %') }),
        h('td', { class: 'num', text: nf(r.decode_tok_s, 1) + ' tok/s' + delta(r.decode_tok_s, base && base.decode_tok_s) }),
        h('td', { class: 'num', text: nf(r.prefill_tok_s) + ' tok/s' + delta(r.prefill_tok_s, base && base.prefill_tok_s) }),
        h('td', { class: 'num', text: nf(r.gpu_w, 1) + ' W' }),
        h('td', { class: 'num', text: nf(r.chip_w, 1) + ' W' + delta(r.chip_w, base && base.chip_w) }),
        h('td', { class: 'num', text: nf(r.tok_per_joule_chip, 2) + delta(r.tok_per_joule_chip, base && base.tok_per_joule_chip) })));
    }
    const notes = $('#llm-notes');
    if (notes && Array.isArray(l.notes)) for (const n of l.notes) if (typeof n === 'string') notes.append(h('li', { text: n }));
  }

  function renderBenchTable(b, gpu, cpu) {
    const facts = $('#bench-facts');
    if (facts) $$('[data-f]', facts).forEach((dd) => { const v = b[dd.dataset.f]; if (typeof v === 'string' && v) dd.textContent = v; });
    const notes = $('#bench-notes');
    if (notes && Array.isArray(b.notes)) for (const n of b.notes) if (typeof n === 'string') notes.append(h('li', { text: n }));

    const tbody = $('#bench-table tbody');
    const cap = $('#bench-caption');
    if (!tbody) return;
    const gpuCell = (p) => p ? nf(p.power_w, 1) + ' W' + (p.power_range ? ' (range ' + p.power_range + ')' : '') + (Number.isFinite(p.cap_w) ? ' (cap ' + nf(p.cap_w) + ' W)' : '') : '—';
    const rows = [];
    const g100 = gpu.find((p) => p.level === 100), c100 = cpu.find((p) => p.level === 100);
    if (g100 || c100) rows.push(['No limit', g100, c100]);
    for (const p of [...gpu].reverse()) if (p.level !== 100) rows.push(['GPU ' + p.level + ' %', p, null]);
    for (const p of [...cpu].reverse()) if (p.level !== 100) rows.push(['CPU ' + p.level + ' %', null, p]);
    tbody.textContent = '';
    for (const [label, g, c] of rows) {
      tbody.append(h('tr', null,
        h('th', { scope: 'row', text: label }),
        h('td', { class: 'num', text: gpuCell(g) }),
        h('td', { class: 'num', text: g ? nf(g.gflops) + ' GFLOP/s' : '—' }),
        h('td', { class: 'num', text: c ? nf(c.busy_pct) + ' %' : '—' }),
        h('td', { class: 'num', text: c ? nf(c.mops) + ' Mops/s' : '—' })));
    }
    if (cap) cap.textContent = 'Stress-load results per setting' + (b.measured === true ? ', measured' : ' (not marked as measured)') + (b.app_version ? ' with PerfLimiter ' + b.app_version : '');
  }

  /* Linear interpolation between neighbouring measured levels. Returns null
     outside the measured range: no extrapolation. */
  function valueAt(points, level, keys) {
    const exact = points.find((p) => p.level === level);
    if (exact) return { v: exact, exact: true, pt: exact };
    let lo = null, hi = null;
    for (const p of points) {
      if (p.level < level && (!lo || p.level > lo.level)) lo = p;
      if (p.level > level && (!hi || p.level < hi.level)) hi = p;
    }
    if (!lo || !hi) return null;
    const t = (level - lo.level) / (hi.level - lo.level);
    const v = { level };
    for (const k of keys) v[k] = lo[k] + (hi[k] - lo[k]) * t;
    return { v, exact: false, pt: null };
  }

  const pct = (x) => nf(x) + ' %';
  const signedPct = (x) => (Math.round(x) > 0 ? '+' : Math.round(x) < 0 ? '−' : '') + nf(Math.abs(x)) + ' %';

  function gpuMetrics(v, exact, pt, base) {
    const approx = exact ? '' : '≈ ';
    const red = (1 - v.power_w / base.power_w) * 100;
    const kept = (v.gflops / base.gflops) * 100;
    const ppw = ((v.gflops / v.power_w) / (base.gflops / base.power_w) - 1) * 100;
    const t = 60 * base.gflops / v.gflops;
    let powerSub = approx + nf(v.power_w, 1) + ' W';
    if (pt && Number.isFinite(pt.cap_w)) powerSub += ' (cap ' + nf(pt.cap_w) + ' W)';
    if (v.level === 100) powerSub += base.power_range ? ' (range ' + base.power_range + ')' : '';
    else powerSub += ' vs ' + nf(base.power_w, 1) + ' W';
    return [
      ['GPU power reduction', approx + pct(Math.max(0, red)), powerSub],
      ['Throughput retained', approx + pct(kept), approx + nf(v.gflops) + ' of ' + nf(base.gflops) + ' GFLOP/s'],
      ['Performance per watt', approx + signedPct(ppw), approx + nf(v.gflops / v.power_w, 1) + ' vs ' + nf(base.gflops / base.power_w, 1) + ' GFLOP/s per W'],
      ['Time for the fixed workload', approx + fmtDuration(t), 'vs 60 s with no limit'],
    ];
  }

  function cpuMetrics(v, exact, base) {
    const approx = exact ? '' : '≈ ';
    const kept = (v.mops / base.mops) * 100;
    const t = 60 * base.mops / v.mops;
    return [
      ['CPU busy', approx + pct(v.busy_pct), 'share of all cores in use'],
      ['Throughput retained', approx + pct(kept), approx + nf(v.mops) + ' of ' + nf(base.mops) + ' Mops/s'],
      ['Time for the fixed workload', approx + fmtDuration(t), 'vs 60 s with no limit'],
      Number.isFinite(v.cpu_w) && Number.isFinite(base.cpu_w)
        ? ['CPU power', approx + nf(v.cpu_w, 1) + ' W', v.level === 100 ? 'powermetrics, all CPU cores' : 'vs ' + nf(base.cpu_w, 1) + ' W with no limit']
        : ['CPU power', null, 'Not recorded in this test'],
    ];
  }

  function setupPanel(panel, cfg) {
    if (!panel) return;
    const slider = $('input[type="range"]', panel);
    const out = $('[data-level-out]', panel);
    const badge = $('[data-badge]', panel);
    const dl = $('[data-metrics]', panel);
    const svg = $('[data-chart]', panel);
    const status = $('[data-status]', panel);
    const ticks = $('[data-ticks]', panel);
    const measuredLevels = new Set(cfg.points.map((p) => p.level));

    if (ticks) {
      ticks.textContent = '';
      for (let l = 0; l <= 100; l += 10) ticks.append(h('span', { class: measuredLevels.has(l) && cfg.measured ? 'm' : null, text: String(l) }));
    }

    const chart = buildChart(svg, cfg);
    let lastLevel = -1;

    function update(level) {
      if (level === lastLevel) return;
      lastLevel = level;
      out.textContent = level;
      slider.style.setProperty('--fill', level + '%');
      const r = valueAt(cfg.points, level, cfg.keys);
      dl.textContent = '';
      if (!r) {
        badge.textContent = 'Not measured'; badge.className = 'tag tag-none';
        for (const label of cfg.labels) dl.append(h('div', null, h('dt', { text: label }), h('dd', { class: 'na' }, 'Not measured', h('span', { class: 'sub', text: 'No data below 30 %' }))));
        status.textContent = cfg.name + ' ' + level + ' %: ' + cfg.outside(level);
        slider.setAttribute('aria-valuetext', level + ' percent, not measured');
        chart.cursor(level, null);
        return;
      }
      const exact = r.exact && cfg.measured;
      badge.textContent = exact ? 'Measured' : 'Illustrative estimate';
      badge.className = 'tag ' + (exact ? 'tag-measured' : 'tag-estimate');
      const rows = cfg.metrics(r.v, exact, r.pt);
      for (const [dt, dd, sub] of rows) {
        dl.append(h('div', null, h('dt', { text: dt }),
          dd == null ? h('dd', { class: 'na' }, 'Not measured', h('span', { class: 'sub', text: sub }))
                     : h('dd', null, dd, h('span', { class: 'sub', text: sub }))));
      }
      status.textContent = cfg.name + ' ' + level + ' %, ' + (exact ? 'measured' : 'illustrative estimate') + ': ' +
        rows.filter((x) => x[1]).slice(0, 3).map((x) => x[0] + ' ' + x[1]).join(', ') + '.';
      slider.setAttribute('aria-valuetext', level + ' percent, ' + (exact ? 'measured' : 'estimate'));
      chart.cursor(level, cfg.series.map((f) => f(r.v)));
    }

    slider.addEventListener('input', () => update(Number(slider.value)));
    chart.onPick = (lvl) => { slider.value = String(lvl); update(lvl); };
    update(Number(slider.value));
  }

  /* Small SVG line chart: x = limit level (0–100 %), y = % of no-limit.
     Dots are measured points; dashed lines are the straight-line estimate. */
  function buildChart(svg, cfg) {
    const NS = 'http://www.w3.org/2000/svg';
    const s = (tag, attrs) => { const n = document.createElementNS(NS, tag); for (const k in attrs) n.setAttribute(k, attrs[k]); return n; };
    const X0 = 36, X1 = 308, Y0 = 140, Y1 = 10;
    const x = (l) => X0 + (l / 100) * (X1 - X0);
    const y = (p) => Y0 - (Math.max(0, Math.min(p, 110)) / 100) * (Y0 - Y1);
    svg.textContent = '';

    const grid = s('g', { class: 'grid' });
    for (const p of [0, 25, 50, 75, 100]) {
      grid.append(s('line', { x1: X0, x2: X1, y1: y(p), y2: y(p) }));
      const t = s('text', { x: X0 - 6, y: y(p) + 3.5, 'text-anchor': 'end' }); t.textContent = p + '%'; grid.append(t);
    }
    for (const l of [0, 30, 50, 80, 100]) {
      const t = s('text', { x: x(l), y: Y0 + 16, 'text-anchor': 'middle' }); t.textContent = l + '%'; grid.append(t);
    }
    const axisLabel = s('text', { x: (X0 + X1) / 2, y: Y0 + 30, 'text-anchor': 'middle' });
    axisLabel.textContent = cfg.name + ' limit level';
    grid.append(axisLabel);
    svg.append(grid);

    cfg.series.forEach((f, i) => {
      const pts = cfg.points.map((p) => x(p.level).toFixed(1) + ',' + y(f(p)).toFixed(1));
      svg.append(s('polyline', { points: pts.join(' '), fill: 'none', class: 's' + (i + 1), 'stroke-width': 2, 'stroke-dasharray': '5 4', 'stroke-linecap': 'round' }));
    });
    cfg.series.forEach((f, i) => {
      for (const p of cfg.points) svg.append(s('circle', { cx: x(p.level), cy: y(f(p)), r: 4, class: 'f' + (i + 1) + ' ring' }));
    });

    const cursorLine = s('line', { y1: Y1 - 4, y2: Y0, class: 'cursor', 'stroke-width': 1 });
    const marks = cfg.series.map((_, i) => s('circle', { r: 6, class: 'f' + (i + 1) + ' ring' }));
    svg.append(cursorLine, ...marks);

    const api = {
      onPick: null,
      cursor(level, vals) {
        cursorLine.setAttribute('x1', x(level)); cursorLine.setAttribute('x2', x(level));
        marks.forEach((m, i) => {
          if (!vals) { m.setAttribute('visibility', 'hidden'); return; }
          m.setAttribute('visibility', 'visible');
          m.setAttribute('cx', x(level)); m.setAttribute('cy', y(vals[i]));
        });
      },
    };

    // Pointer: click or drag on the chart to pick a level (keyboard users have the slider).
    let dragging = false;
    const pick = (ev) => {
      const r = svg.getBoundingClientRect();
      const vx = ((ev.clientX - r.left) / r.width) * 320;
      const lvl = Math.max(0, Math.min(100, Math.round(((vx - X0) / (X1 - X0)) * 10) * 10));
      if (api.onPick) api.onPick(lvl);
    };
    svg.addEventListener('pointerdown', (e) => { dragging = true; try { svg.setPointerCapture(e.pointerId); } catch (_) {} pick(e); });
    svg.addEventListener('pointermove', (e) => { if (dragging) pick(e); });
    const stop = () => { dragging = false; };
    svg.addEventListener('pointerup', stop);
    svg.addEventListener('pointercancel', stop);
    svg.style.cursor = 'pointer';
    return api;
  }

  /* ===================== Buy me a beer ===================== */

  const validWallet = (w) => w && typeof w.id === 'string' && /^[a-z0-9-]+$/.test(w.id) &&
    typeof w.asset === 'string' && w.asset && typeof w.network === 'string' && w.network &&
    typeof w.address === 'string' && /^[A-Za-z0-9]{20,128}$/.test(w.address) &&
    typeof w.qr === 'string' && /^qr\/[a-z0-9-]+\.(jpe?g|png)$/.test(w.qr) &&
    typeof w.sha256 === 'string' && /^[0-9a-f]{64}$/.test(w.sha256);
  // A wallet with a "disabled" reason (string) is shown as unavailable: no QR, no address, no copy.
  const isDisabled = (w) => w.disabled != null && w.disabled !== false;
  const disabledReason = (w) => typeof w.disabled === 'string' && w.disabled.trim() ? w.disabled.trim() : 'This option is not available right now. Please use another one.';

  const qrCache = new Map();
  function loadQR(w) {
    const key = w.qr + '#' + w.sha256;
    if (qrCache.has(key)) return qrCache.get(key);
    const p = (async () => {
      if (w.qr_payload_verified !== true) return { ok: false, why: 'This QR code has not been checked yet. Use the address instead.' };
      if (!(window.crypto && crypto.subtle)) return { ok: false, why: 'This browser can’t check the QR code’s fingerprint. Use the address instead.' };
      const r = await fetch('./donate/' + w.qr, { credentials: 'omit' });
      if (!r.ok) throw new Error('HTTP ' + r.status);
      const buf = await r.arrayBuffer();
      const hex = Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256', buf)), (b) => b.toString(16).padStart(2, '0')).join('');
      if (hex !== w.sha256) return { ok: false, why: 'QR code hidden: its fingerprint does not match the wallet list. Use the address instead.' };
      const type = /\.png$/.test(w.qr) ? 'image/png' : 'image/jpeg';
      return { ok: true, url: URL.createObjectURL(new Blob([buf], { type })) };
    })().catch(() => ({ ok: false, why: 'The QR code could not be loaded. Use the address instead.' }));
    qrCache.set(key, p);
    return p;
  }

  /* Tip estimate: live CoinGecko USD prices, never a hard-coded rate. */
  const PRICE_ID = { BTC: 'bitcoin', ETH: 'ethereum', SOL: 'solana', BNB: 'binancecoin', USDT: 'tether', USDC: 'usd-coin' };
  const DECIMALS = { BTC: 8, ETH: 6, SOL: 4, BNB: 5, USDT: 2, USDC: 2 };
  let pricePromise = null;
  function getPrices() {
    if (!pricePromise) {
      const ids = [...new Set(Object.values(PRICE_ID))].join(',');
      pricePromise = getJSON('https://api.coingecko.com/api/v3/simple/price?vs_currencies=usd&include_last_updated_at=true&ids=' + ids, { cacheMins: 10 })
        .catch(() => { pricePromise = null; return null; });
    }
    return pricePromise;
  }
  function tipAmount() {
    const sel = $('input[name="amount"]:checked');
    if (!sel) return null;
    if (sel.value !== 'custom') return Number(sel.value);
    const v = Number(($('#custom-amount') || {}).value);
    return Number.isFinite(v) && v >= 1 && v <= 10000 ? v : null;
  }

  async function initSupport() {
    const card = $('#donate'), fb = $('#donate-fallback');
    if (!card) return;
    let data;
    const fail = () => { if (fb) { fb.hidden = false; fb.textContent = ''; fb.append('The wallet list couldn\u2019t be loaded here. The same verified addresses are in the app under Settings \u2192 Support, and in ', h('a', { href: 'https://github.com/OpenIteration/PerfLimiter/blob/main/Resources/donate/wallets.json', text: 'wallets.json' }), ' on GitHub.'); } };
    try { data = await getJSON('./donate/wallets.json'); } catch (_) { fail(); return; }
    const wallets = (data && Array.isArray(data.wallets) ? data.wallets : []).filter(validWallet);
    const usable = wallets.filter((w) => !isDisabled(w));
    if (!usable.length) { fail(); return; }

    const chips = $('#asset-chips'), select = $('#network-select'), addr = $('#address');
    const qrBox = $('#qr-box'), copyBtn = $('#copy-btn'), copyStatus = $('#copy-status'), warn = $('#network-warning');
    const area = $('#address-area'), unavailable = $('#wallet-unavailable');
    const assets = [...new Set(wallets.map((w) => w.asset))];
    // Never start on a disabled wallet, even if wallets.json names it as default.
    let current = usable.find((w) => w.id === data.default) || usable[0];
    let token = 0;

    chips.textContent = '';
    for (const a of assets) {
      const input = h('input', { type: 'radio', name: 'asset', value: a });
      input.addEventListener('change', () => {
        if (input.checked) choose(wallets.find((w) => w.asset === a && !isDisabled(w)) || wallets.find((w) => w.asset === a));
      });
      chips.append(h('label', { class: 'chip' }, input, h('span', { text: a })));
    }
    select.addEventListener('change', () => choose(wallets.find((w) => w.id === select.value)));

    function choose(w) {
      if (!w) return;
      current = w;
      $$('input[name="asset"]', chips).forEach((i) => { i.checked = i.value === w.asset; });
      const sameAsset = wallets.filter((x) => x.asset === w.asset);
      select.textContent = '';
      for (const o of sameAsset) {
        const off = isDisabled(o);
        select.append(h('option', { value: o.id, disabled: off && o !== w, text: o.network + (off ? ' (unavailable)' : '') }));
      }
      select.value = w.id;
      select.disabled = sameAsset.filter((o) => !isDisabled(o)).length < 2 && !isDisabled(w);

      // Explain every unavailable network for this asset, with its reason.
      unavailable.textContent = '';
      const off = sameAsset.filter(isDisabled);
      for (const o of off) unavailable.append(h('p', null, h('strong', { text: w.asset + ' on ' + o.network + ' is unavailable. ' }), disabledReason(o)));
      unavailable.hidden = off.length === 0;

      copyStatus.textContent = '';
      copyBtn.textContent = 'Copy';
      qrBox.textContent = '';
      const my = ++token;

      if (isDisabled(w)) {
        area.hidden = true;
        addr.textContent = '';
        qrBox.append(h('p', { text: 'Unavailable: ' + disabledReason(w) }));
        return;
      }
      area.hidden = false;
      addr.textContent = w.address;
      updateEstimate();
      $('[data-asset]', warn).textContent = w.asset;
      $('[data-network]', warn).textContent = w.network;
      copyBtn.setAttribute('aria-label', 'Copy ' + w.asset + ' address on ' + w.network);
      qrBox.append(h('p', { text: 'Loading QR code…' }));
      loadQR(w).then((res) => {
        if (my !== token) return;
        qrBox.textContent = '';
        if (res.ok) qrBox.append(h('img', { src: res.url, width: 260, height: 260, alt: 'QR code for the ' + w.asset + ' address on ' + w.network + '. It contains the same address shown as text.' }));
        else qrBox.append(h('p', { text: res.why }));
      });
    }

    async function updateEstimate() {
      const est = $('#estimate');
      if (!est) return;
      const w = current, usd = tipAmount();
      est.textContent = '';
      if (!w || isDisabled(w)) return;
      if (usd == null) { est.textContent = 'Enter an amount from $1 to $10,000 to see an estimate.'; return; }
      const id = PRICE_ID[w.asset];
      if (!id) { est.textContent = 'Send about $' + nf(usd) + ' worth of ' + w.asset + '.'; return; }
      est.textContent = 'Getting the current ' + w.asset + ' price…';
      const prices = await getPrices();
      if (w !== current || usd !== tipAmount()) return;
      const p = prices && prices[id];
      if (!p || !Number.isFinite(p.usd) || p.usd <= 0) {
        est.textContent = 'Price unavailable right now. Send about $' + nf(usd) + ' worth of ' + w.asset + '; your wallet shows the dollar value before you confirm.';
        return;
      }
      est.textContent = '';
      const qty = usd / p.usd, d = DECIMALS[w.asset] ?? 6;
      const age = Number.isFinite(p.last_updated_at) ? Math.max(0, Math.round((Date.now() / 1000 - p.last_updated_at) / 60)) : null;
      est.append('$' + nf(usd) + ' ≈ ', h('strong', { text: qty.toLocaleString('en-US', { minimumFractionDigits: Math.min(d, 2), maximumFractionDigits: d }) + ' ' + w.asset }),
        ' at $' + p.usd.toLocaleString('en-US', { maximumFractionDigits: p.usd < 10 ? 4 : 2 }) + ' per ' + w.asset + ' (CoinGecko' + (age != null ? ', ' + (age < 1 ? 'just now' : age + ' min ago') : '') + '). ');
      if (age != null && age > 60) est.append(h('span', { class: 'stale', text: 'This price may be out of date. ' }));
      est.append('Network fees are extra and set by your wallet.');
    }
    $$('input[name="amount"]').forEach((i) => i.addEventListener('change', () => {
      const row = $('#custom-amount-row'); if (row) row.hidden = i.value !== 'custom' || !i.checked;
      updateEstimate();
    }));
    const custom = $('#custom-amount'); if (custom) custom.addEventListener('input', updateEstimate);

    copyBtn.addEventListener('click', async () => {
      if (isDisabled(current)) return;
      const value = current.address;
      const result = await copyText(value, addr);
      const msgs = {
        verified: ['Copied and checked', 'Copied. The clipboard was read back and matches the address.'],
        copied: ['Copied', 'Copied. Check the first and last characters after you paste.'],
        mismatch: ['Copy', 'The clipboard doesn’t match the address. Select the address and copy it manually.'],
        failed: ['Copy', 'Couldn’t copy automatically. The address is selected: press ⌘C to copy it.'],
      };
      const [btn, msg] = msgs[result] || msgs.failed;
      copyBtn.textContent = btn;
      copyStatus.textContent = msg;
      if (result === 'failed' || result === 'mismatch') selectNode(addr);
    });

    card.hidden = false;
    if (fb) fb.hidden = true;
    choose(current);
    // The page grows as sections load; land on the tip section if the link pointed there.
    if (['#support', '#donate', '#tip-start'].includes(location.hash)) requestAnimationFrame(() => { const t = $(location.hash); if (t) t.scrollIntoView({ block: 'start' }); });
  }

  function selectNode(node) {
    const sel = window.getSelection();
    if (!sel) return;
    const r = document.createRange();
    r.selectNodeContents(node);
    sel.removeAllRanges();
    sel.addRange(r);
  }

  async function copyText(value, node) {
    if (navigator.clipboard && window.isSecureContext && navigator.clipboard.writeText) {
      try {
        await navigator.clipboard.writeText(value);
      } catch (_) { return legacyCopy(value, node); }
      // Read back only if permission is already granted, so we never trigger a prompt.
      try {
        if (navigator.permissions && navigator.clipboard.readText) {
          const st = await navigator.permissions.query({ name: 'clipboard-read' });
          if (st.state === 'granted') {
            const back = await navigator.clipboard.readText();
            return back === value ? 'verified' : 'mismatch';
          }
        }
      } catch (_) { /* read-back not available: fall through */ }
      return 'copied';
    }
    return legacyCopy(value, node);
  }

  function legacyCopy(value, node) {
    try {
      selectNode(node);
      const sel = window.getSelection();
      if (!sel || sel.toString() !== value) return 'failed';
      const ok = document.execCommand && document.execCommand('copy');
      return ok ? 'copied' : 'failed';
    } catch (_) { return 'failed'; }
  }

  /* ===================== Boot ===================== */


  initBench();
  initReleases();
  initSupport();   // small file; loaded at once so a link straight to #support always shows the crypto flow
  const sendBtn = $('#send-crypto-btn'), noCryptoBtn = $('#no-crypto-btn');
  if (sendBtn) sendBtn.addEventListener('click', (e) => {
    const card = $('#donate'); if (!card || card.hidden) return;
    e.preventDefault(); card.scrollIntoView({ behavior: 'smooth', block: 'start' });
    const first = $('input[name="asset"]:checked') || $('input[name="asset"]'); if (first) first.focus({ preventScroll: true });
  });
  if (noCryptoBtn) noCryptoBtn.addEventListener('click', (e) => {
    const d = $('#no-crypto'), card = $('#donate'); if (!d || !card || card.hidden) return;
    e.preventDefault(); d.open = true; d.scrollIntoView({ behavior: 'smooth', block: 'center' });
  });
})();
